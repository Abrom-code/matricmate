import 'dart:async';

import 'package:get/get.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';
import 'package:matricmate/common/widgets/loaders/circular_loading.dart';
import 'package:matricmate/data/repositories/authentication/authentication_repository.dart';
import 'package:matricmate/data/repositories/notifications/notification_repository.dart';
import 'package:matricmate/data/repositories/user/user_repository.dart';
import 'package:matricmate/data/services/device_service.dart';
import 'package:matricmate/data/services/fcm_service.dart';
import 'package:matricmate/data/services/session_service.dart';
import 'package:matricmate/features/authentication/controllers/authentication_controller.dart';
import 'package:matricmate/features/authentication/models/user_model.dart';
import 'package:matricmate/navigation_menu.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/helpers/app_clock.dart';
import 'package:matricmate/utils/helpers/snackbar_helper.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';
import 'package:matricmate/utils/network_manager/network_manager.dart';

class UserController extends GetxController {
  static UserController get instance => Get.find();

  final AuthenticationRepository _authRepo =
      Get.find<AuthenticationRepository>();

  final UserRepository _userRepository = Get.find<UserRepository>();

  /// Kept as a field so we can cancel the realtime watch on logout.
  final _sessionService = SessionService();

  StreamSubscription<User?>? _authSub;
  String? _checkedAdminUid;

  Rx<UserModel> user = UserModel.empty().obs;

  final RxBool isDeleting = false.obs;
  final userFetching = false.obs;
  final isPasswordHidden = true.obs;
  final RxBool isCheckingPayment = false.obs;

  /// Supabase email-verification state. Lives on the Supabase User object
  /// rather than UserModel, so it is mirrored here to make it reactive.
  final RxBool isEmailVerified = false.obs;
  final RxBool isSendingVerification = false.obs;

  /// True once a verification link has been sent this session, so the settings
  /// row can switch from "send" to "re-check".
  final RxBool verificationLinkSent = false.obs;

  /// True if the authenticated user has verified admin privileges in Supabase.
  final RxBool isAdmin = false.obs;

  @override
  void onInit() {
    super.onInit();

    ever<UserModel>(user, _syncBackgroundNotificationState);

    _authSub = _authRepo.userChanges.listen(
      (authUser) async {
        if (authUser != null) {
          syncEmailVerified();
          await loadLocalUser();
          await seedFromAuthUserIfEmpty(authUser);
          if (_checkedAdminUid != authUser.id) {
            _checkedAdminUid = authUser.id;
            await checkAdminStatus();
          }
        } else {
          _checkedAdminUid = null;
          user.value = UserModel.empty();
          isEmailVerified.value = false;
          verificationLinkSent.value = false;
          isAdmin.value = false;
          if (!isLoggingOut.value &&
              !isDeleting.value &&
              Get.isRegistered<AuthenticationController>()) {
            AuthenticationController.instance.handleUnexpectedSignOut();
          }
        }
      },
      onError: (e) {
        debugPrint('[UserController] authSub stream caught error: $e');
      },
    );
  }

  void _syncBackgroundNotificationState(UserModel u) {
    if (u.id.isEmpty) {
      unawaited(NotificationRepository.clearCachedAuthStatusForBackground());
    } else {
      unawaited(
        NotificationRepository.persistCachedAuthStatusForBackground(
          userId: u.id,
          rawStatus: u.status,
          isExpired: u.isExpired,
        ),
      );
    }
  }

  /// Verifies whether the authenticated user has admin role via Postgres is_admin RPC.
  Future<void> checkAdminStatus() async {
    final uid = _authRepo.currentUser?.id;
    if (uid == null) {
      isAdmin.value = false;
      return;
    }
    try {
      final res = await Supabase.instance.client.rpc('is_admin');
      isAdmin.value = res == true;
    } catch (_) {
      isAdmin.value = false;
    }
  }

  /// Mirrors the Supabase user's emailConfirmedAt flag into [isEmailVerified].
  void syncEmailVerified() {
    isEmailVerified.value = _authRepo.currentUser?.emailConfirmedAt != null;
  }

  /// Sends a verification link to the signed-in user's email address.
  Future<void> sendVerificationEmail() async {
    if (isSendingVerification.value) return;
    try {
      isSendingVerification.value = true;

      final isConnected = await NetworkManager.instance.isConnected();
      if (!isConnected) {
        ToastHelper.warning('No Internet!');
        return;
      }

      await _authRepo.sendEmailVerification();
      verificationLinkSent.value = true;
      ToastHelper.success('Verification link sent. Check your inbox.');
    } catch (e) {
      // Supabase rate-limits this (over_email_send_rate_limit) — surface it properly.
      AppExceptionHandler.handleResponse(e);
    } finally {
      isSendingVerification.value = false;
    }
  }

  /// Re-reads the Supabase user to pick up a verification completed in the
  /// browser, then reports the result.
  Future<void> refreshEmailVerified() async {
    if (isSendingVerification.value) return;
    try {
      isSendingVerification.value = true;

      final isConnected = await NetworkManager.instance.isConnected();
      if (!isConnected) {
        ToastHelper.warning('No Internet!');
        return;
      }

      await _authRepo.reloadUser();
      syncEmailVerified();

      if (isEmailVerified.value) {
        ToastHelper.success('Email verified');
      } else {
        ToastHelper.warning(
          'Still not verified. Open the link in your email first.',
        );
      }
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    } finally {
      isSendingVerification.value = false;
    }
  }

  Future<void> loadLocalUser() async {
    try {
      final local = await _userRepository.getLocalUser();

      if (local != null) {
        user.value = local;
      } else {
        final authUser = _authRepo.currentUser;
        if (authUser != null) {
          await seedFromAuthUserIfEmpty(authUser);
        }
      }
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    }
  }

  /// Hydrates [user] and local SQLite from Supabase Auth metadata when local
  /// cache is missing (for instance after a timeout on initial verify), without
  /// overwriting any existing remote/local row.
  Future<void> seedFromAuthUserIfEmpty(User? authUser) async {
    if (authUser == null || user.value.id.isNotEmpty) return;

    final existingLocal = await _userRepository.getLocalUser();
    if (existingLocal != null && existingLocal.id.isNotEmpty) {
      user.value = existingLocal;
      return;
    }

    final seeded = UserModel.fromAuthMetadata(
      id: authUser.id,
      email: authUser.email,
      metadata: authUser.userMetadata,
    );
    user.value = seeded;
    try {
      await _userRepository.updateLocalUser(seeded);
    } catch (_) {}
  }

  /// Ensures [user] is hydrated before upload/download operations, recovering
  /// from SQLite, Supabase, or Auth metadata if needed. Returns `''` only when
  /// no authenticated Supabase session exists.
  Future<String> ensureAuthenticatedUserId() async {
    if (user.value.id.isNotEmpty) return user.value.id;

    final authUser = _authRepo.currentUser;
    if (authUser == null) return '';

    await loadLocalUser();
    if (user.value.id.isNotEmpty) return user.value.id;

    try {
      await fetchUserRecord(force: true);
    } catch (_) {}
    if (user.value.id.isNotEmpty) return user.value.id;

    await seedFromAuthUserIfEmpty(authUser);
    return user.value.id.isNotEmpty ? user.value.id : authUser.id;
  }

  void cancelSessionWatch() => _sessionService.cancelWatch();

  final RxBool isLoggingOut = false.obs;

  /// Guard so the 'Device Blocked' toast is only shown once per session.
  bool _blockHandled = false;

  Future<void> logOut() async {
    if (isLoggingOut.value) return;
    try {
      isLoggingOut.value = true;
      _blockHandled = false; // reset so next login can show blocked message
      _checkedAdminUid = null;
      _lastSuccessfulFetchUser = null;
      _inFlightFetchUser = null;
      await AuthenticationController.instance.logout();
    } finally {
      isLoggingOut.value = false;
    }
  }

  Future<bool>? _inFlightFetchUser;
  DateTime? _lastSuccessfulFetchUser;
  static const Duration _fetchThrottleDuration = Duration(seconds: 15);

  /// Fetches the user record from Supabase and validates session.
  /// Deduplicates parallel calls (attaches to in-flight future) and
  /// throttles repeated calls within 15 seconds unless [force] is true.
  Future<bool> fetchUserRecord({bool force = false}) async {
    // 1. If a fetch is currently in progress, join that exact request
    if (_inFlightFetchUser != null) {
      return _inFlightFetchUser!;
    }

    // 2. If fetched recently and not forced, return cached status immediately
    if (!force && _lastSuccessfulFetchUser != null) {
      final elapsed = DateTime.now().difference(_lastSuccessfulFetchUser!);
      if (elapsed < _fetchThrottleDuration && user.value.id.isNotEmpty) {
        return true;
      }
    }

    _inFlightFetchUser = _executeFetchUserRecord();
    try {
      final ok = await _inFlightFetchUser!;
      if (ok) {
        _lastSuccessfulFetchUser = DateTime.now();
      }
      return ok;
    } finally {
      _inFlightFetchUser = null;
    }
  }

  Future<bool> _executeFetchUserRecord() async {
    try {
      userFetching.value = true;

      final authUser = _authRepo.currentUser;
      if (authUser == null) return false;
      final uid = authUser.id;

      UserModel? fetchedUser;
      try {
        fetchedUser = await _userRepository.fetchCurrentUserDetailsOrThrow();
      } catch (e) {
        debugPrint('[UserController] fetchCurrentUserDetails error: $e');
        return false;
      }

      late final UserModel freshUser;
      if (fetchedUser != null) {
        freshUser = fetchedUser;
      } else {
        // Profile row genuinely missing in public.users — auto-heal from Auth
        // metadata so uploads, downloads, and challenges never fail with user_not_found.
        freshUser = UserModel.fromAuthMetadata(
          id: uid,
          email: authUser.email,
          metadata: authUser.userMetadata,
        );
        try {
          await _userRepository.saveUserRecord(freshUser);
        } catch (e) {
          debugPrint('[UserController] Auto-heal profile save error: $e');
        }
      }

      // Apply immediately so timeouts during device validation do not strand
      // the user with an empty UserModel.
      user.value = freshUser;
      await _userRepository.updateLocalUser(freshUser);

      final deviceId = await DeviceService.getDeviceId();

      final sessionResult = await _sessionService.validateSessionDetailed(
        uid,
        deviceId,
        email: freshUser.email,
      );

      final isWhitelisted = SessionService.isWhitelistedTester(freshUser.email);

      // ONLY block and log out if the backend explicitly confirmed that
      // another device is bound to this account.
      // Under low internet speed, timeouts, or offline errors (SessionValidationResult.error),
      // we must NEVER terminate the user's session.
      if (sessionResult == SessionValidationResult.blocked && !isWhitelisted) {
        if (!_blockHandled) {
          _blockHandled = true;
          SnackbarHelper.warning(
            'Device Blocked!',
            'Another device is using this account!',
          );
          await logOut();
        }
        return false;
      }

      // ── Expiry enforcement ─────────────────────────────────────────
      // Only enforce expiry automatically when clock is server-calibrated so
      // a wrong phone date never deactivates an active subscription.
      if (AppClock.isCalibrated && freshUser.isExpired) {
        unawaited(_deactivateExpiredSubscription(freshUser));
      }

      // Save FCM token now that userId is confirmed
      unawaited(FcmService.instance.saveTokenForCurrentUser());

      // Watch session — logout on real-time device mismatch
      _sessionService.watchSession(
        uid: uid,
        currentDeviceId: deviceId,
        email: freshUser.email,
        onDeviceChanged: () {
          if (SessionService.isWhitelistedTester(freshUser.email)) return;
          SnackbarHelper.warning(
            'Session Ended',
            'Your account was signed in on another device.',
          );
          logOut();
        },
      );

      return sessionResult == SessionValidationResult.allowed;
    } finally {
      userFetching.value = false;
    }
  }

  Future<void> checkPaymentStatus() async {
    try {
      isCheckingPayment.value = true;
      await fetchUserRecord(force: true);
      final current = user.value;

      if (current.isActive) {
        Get.offAll(() => const NavigationMenu());
        ToastHelper.success('Your account is activated!');
        return;
      }

      if (current.isPending) {
        SnackbarHelper.warning('Progress', 'Your payment is still processing!');
        return;
      }

      // Inactive — pop to home so user sees premium banner
      Get.until((route) => route.isFirst);
      SnackbarHelper.warning(
        'Payment Not Approved',
        'Your payment was not approved. Please try again.',
      );
    } finally {
      isCheckingPayment.value = false;
    }
  }

  Future<void> saveUserRecord(User? authUser) async {
    try {
      if (authUser == null) return;

      final newUser = UserModel.fromAuthMetadata(
        id: authUser.id,
        email: authUser.email,
        metadata: authUser.userMetadata,
      );

      await _userRepository.saveUserRecord(newUser);
    } catch (e) {
      SnackbarHelper.warning('Data not saved', 'Something went wrong');
    }
  }

  /// Writes `inactive` back to Supabase when the local [isExpired] check
  /// detects that the subscription date has passed.  Runs in the background
  /// (fire-and-forget) so it never blocks the UI.
  Future<void> _deactivateExpiredSubscription(UserModel expired) async {
    try {
      final supabase = Supabase.instance.client;
      await supabase.from('users').update({
        'subscription_status': 'inactive',
      }).eq('id', expired.id);

      // Mirror the change locally so Obx watchers react immediately
      final updated = expired.copyWith(status: 'inactive');
      user.value = updated;
      await _userRepository.updateLocalUser(updated);

      debugPrint('[UserController] expired subscription → deactivated');
    } catch (e) {
      debugPrint('[UserController] failed to deactivate expired sub: $e');
    }
  }

  void showDeleteDialog() {
    Get.dialog(const _DeleteAccountDialog(), barrierDismissible: true);
  }

  @override
  void onClose() {
    _authSub?.cancel();
    cancelSessionWatch();
    super.onClose();
  }
}

// Delete account dialog (self-contained StatefulWidget)

class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _passwordController = TextEditingController();
  bool _obscure = true;
  bool _deleting = false;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_deleting) return;
    final password = _passwordController.text.trim();
    if (password.isEmpty) {
      ToastHelper.warning('Please enter your password');
      return;
    }

    setState(() => _deleting = true);
    try {
      if (mounted) Navigator.of(context).pop();
      await Get.find<AuthenticationController>().deleteAccount(password);
      SnackbarHelper.success(
        'Account Deleted',
        'Your account and all associated data have been permanently removed.',
      );
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Dialog(
      backgroundColor: dark ? AppColors.darkCard : AppColors.white,
      elevation: 12,
      shadowColor: Colors.black.withValues(alpha: dark ? 0.4 : 0.12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: dark ? AppColors.darkBorder : const Color(0xFFE2E8F0),
          width: 1.2,
        ),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
            // Warning icon container
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: const Color(0xFFEF4444)
                    .withValues(alpha: dark ? 0.22 : 0.12),
                shape: BoxShape.circle,
              ),
              child: const Center(
                child: Icon(
                  Icons.delete_forever_rounded,
                  color: Color(0xFFEF4444),
                  size: 26,
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Delete Account',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Enter your password to permanently delete your account and all data.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: dark ? AppColors.darkGrey : AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _passwordController,
              obscureText: _obscure,
              style: TextStyle(
                color: dark ? AppColors.white : const Color(0xFF0F172A),
                fontSize: 14.5,
                fontWeight: FontWeight.w500,
              ),
              decoration: InputDecoration(
                hintText: 'Enter your password',
                hintStyle: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w400,
                  color: dark
                      ? AppColors.darkInputHint
                      : AppColors.lightInputHint,
                ),
                prefixIcon: Icon(
                  Icons.lock_outline_rounded,
                  size: 18,
                  color: dark
                      ? AppColors.darkInputLabel
                      : AppColors.lightInputLabel,
                ),
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _obscure = !_obscure),
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 18,
                    color: dark
                        ? AppColors.darkInputLabel
                        : AppColors.lightInputLabel,
                  ),
                ),
                filled: true,
                fillColor: dark
                    ? AppColors.darkInputFill
                    : AppColors.lightInputFill,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: dark
                        ? AppColors.darkInputBorder
                        : AppColors.lightInputBorder,
                    width: 1.2,
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: dark
                        ? AppColors.darkInputBorder
                        : AppColors.lightInputBorder,
                    width: 1.2,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(
                    color: Color(0xFFEF4444),
                    width: 1.6,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        side: BorderSide(
                          color: dark
                              ? AppColors.darkBorder
                              : const Color(0xFFCBD5E1),
                        ),
                      ),
                      onPressed: _deleting ? null : () => Get.back(),
                      child: Text(
                        'Cancel',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          height: 1.0,
                          color: dark ? AppColors.white : const Color(0xFF334155),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor: const Color(0xFFEF4444),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _deleting ? null : _submit,
                      child: _deleting
                          ? const AppCircularButtonLoading(color: Colors.white)
                          : const Text(
                              'Delete',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                                height: 1.0,
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
}
