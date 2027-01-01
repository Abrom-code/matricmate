import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matricmate/common/widgets/loaders/full_screen_loader.dart';
import 'package:matricmate/controllers/navigation_controller.dart';
import 'package:matricmate/data/database/database_service.dart';
import 'package:matricmate/data/repositories/authentication/authentication_repository.dart';
import 'package:matricmate/data/repositories/notifications/notification_repository.dart';
import 'package:matricmate/data/repositories/user/user_repository.dart';
import 'package:matricmate/data/services/fcm_service.dart';
import 'package:matricmate/data/services/payment_config_service.dart';
import 'package:matricmate/data/services/realtime_service.dart';
import 'package:matricmate/features/authentication/models/user_model.dart';
import 'package:matricmate/features/exam/controllers/subjects_controller.dart';
import 'package:matricmate/features/exam/controllers/syncing_controller.dart';
import 'package:matricmate/features/notifications/controllers/notifications_controller.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/features/tips_and_news/controllers/tips_and_news_controller.dart';
import 'package:matricmate/routes/app_routes.dart';
import 'package:matricmate/utils/local_storage/sync_prefs.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:matricmate/features/authentication/controllers/login/login_controller.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/constants/app_timeouts.dart';
import 'package:matricmate/utils/helpers/snackbar_helper.dart';
import 'package:matricmate/utils/network_manager/network_manager.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// GetStorage key that records the last time session validation ran.
const _kLastSessionCheckKey = 'last_session_check_ms';

/// Minimum gap between periodic session checks (12 hours).
const _kSessionCheckInterval = Duration(hours: 12);

/// Persisted flag so returning users see Login instead of Signup.
const _kHasLoggedInKey = 'has_logged_in';

class AuthenticationController extends GetxController
    with WidgetsBindingObserver {
  static AuthenticationController get instance => Get.find();

  final authRepo = Get.find<AuthenticationRepository>();
  final userRepo = Get.find<UserRepository>();
  final deviceStorage = GetStorage();

  late Rx<User?> authUser;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  /// True while the loading screen is doing initial data fetch.
  final RxBool isInitializing = false.obs;
  final RxString initStatus = 'Getting things ready…'.obs;

  @override
  void onReady() {
    WidgetsBinding.instance.addObserver(this);
    authUser = Rx<User?>(authRepo.currentUser);
    authUser.bindStream(
      authRepo.userChanges.handleError((e) {
        debugPrint('[AuthController] auth stream caught error: $e');
      }),
    );

    // Validate session and refresh when connectivity is restored
    _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
      final isOnline = !results.contains(ConnectivityResult.none);
      if (isOnline && authRepo.currentUser != null) {
        unawaited(
          UserController.instance.fetchUserRecord().catchError((e) {
            debugPrint('[AuthController] fetchUserRecord on reconnect error: $e');
            return false;
          }),
        );
        if (Get.isRegistered<TipsAndNewsController>()) {
          unawaited(TipsAndNewsController.instance.syncRemote());
        }
      }
    });

    _init();
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectivitySub?.cancel();
    super.onClose();
  }

  /// Runs session check and background delta sync on app resume.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_periodicSessionCheck());
      unawaited(_onResumeSync());
    }
  }

  /// Unauthenticated auth flow routes where session-drop redirects are skipped.
  static const _unauthenticatedRoutes = <String>{
    '',
    Routes.loading,
    Routes.signup,
    Routes.signIn,
    Routes.forgotPassword,
    Routes.verifyResetOtp,
    Routes.resetPassword,
  };

  bool _handlingUnexpectedSignOut = false;

  /// Pre-loads local data then navigates to the appropriate screen.
  Future<void> _init() async {
    try {
      final user = authRepo.currentUser;
      if (user != null) {
        // Load user record before screenRedirect decides navigation
        await UserController.instance.loadLocalUser();
        await UserController.instance.seedFromAuthUserIfEmpty(user);
      }
    } catch (_) {}
    screenRedirect();
  }

  /// Redirects to Login if an active Supabase session was dropped mid-use
  /// (e.g. token revocation), preventing the user from remaining stranded on an
  /// authenticated screen with an empty [UserController.user].
  void handleUnexpectedSignOut() {
    if (_handlingUnexpectedSignOut) return;
    if (authRepo.currentUser != null) return;
    final currentRoute = Get.currentRoute;
    if (_unauthenticatedRoutes.contains(currentRoute)) return;

    _handlingUnexpectedSignOut = true;
    unawaited(() async {
      try {
        _initStarted = false;
        await RealtimeService.instance.stop().catchError((_) {});
        await userRepo.clearLocalUser().catchError((_) {});
        Get.offAllNamed(Routes.signIn);
        SnackbarHelper.warning(
          'Session Expired',
          'Please log in again to continue.',
        );
      } finally {
        _handlingUnexpectedSignOut = false;
      }
    }());
  }

  Future<void> screenRedirect() async {
    final user = authRepo.currentUser;

    if (user == null) {
      // New users see Signup; returning users (who logged in before) see Login.
      final hasLoggedIn = deviceStorage.read<bool>(_kHasLoggedInKey) ?? false;
      Get.offAllNamed(hasLoggedIn ? Routes.signIn : Routes.signup);
      return;
    }

    // Email verification is optional and handled from Profile → Account
    // Settings. It deliberately does not gate access to the app.

    // Reset so _runInitThenNavigate always runs fresh on each login.
    _initStarted = false;

    // Navigate to loading screen for init splash
    final currentRoute = Get.currentRoute;
    if (currentRoute != Routes.loading) {
      Get.offAllNamed(Routes.loading);
    }

    await _runInitThenNavigate();
  }

  bool _initStarted = false;

  /// Runs on the loading screen — fetches minimum data then goes to home.

  Future<void> _runInitThenNavigate() async {
    if (_initStarted) return;
    _initStarted = true;

    try {
      isInitializing.value = true;

      final isConnected = await NetworkManager.instance.isConnected();

      // Step 1 — fetch user record (validates session and premium status)
      if (isConnected) {
        try {
          initStatus.value = 'Verifying account…';
          await UserController.instance
              .fetchUserRecord()
              .timeout(AppTimeouts.verify);
        } catch (_) {
          // Connection dropped mid-verify — fall through to the local cache.
        }
        // Whether the fetch succeeded, returned false, or threw, the local
        // record is the source of truth for the UI.
        await UserController.instance.loadLocalUser();
      }

      // Step 2 — load subjects: local cache first, then remote when online.
      // Deliberately NOT gated on the user-record fetch — subjects are public
      // content and must load even if account verification was slow or failed.
      initStatus.value = 'Loading subjects…';
      try {
        await SubjectsController.instance.ensureSubjectsLoaded().timeout(
          AppTimeouts.initFromRemote,
        );
      } catch (_) {
        // Timed out or failed — navigate with whatever is cached. The
        // connectivity listener in SubjectsController retries when online.
      }

      if (isConnected) {
        // Refresh entrance counts from remote
        try {
          initStatus.value = 'Loading exam info…';
          await SubjectsController.instance
              .refreshEntranceCountsFromRemote()
              .timeout(AppTimeouts.entranceCounts);
        } catch (_) {
          // Timed out or failed — cached counts still shown.
        }
      }

      initStatus.value = 'Almost done…';
    } catch (_) {
      // Safety net: ensure subjects are loaded before navigating
      try {
        await SubjectsController.instance.loadLocalSubjects();
      } catch (_) {}
    } finally {
      isInitializing.value = false;
    }

    final currentAuthUser = authRepo.currentUser;
    if (currentAuthUser == null) {
      await screenRedirect();
      return;
    }

    // Never allow NavigationMenu to open with an empty UserModel id.
    await UserController.instance.seedFromAuthUserIfEmpty(currentAuthUser);

    // Mark that this device has completed at least one successful login.
    deviceStorage.write(_kHasLoggedInKey, true);

    // Navigate to home — all subject/user data is ready at this point.
    Get.offAllNamed(Routes.navigationMenu);

    // Background: entrance counts, delta sync, realtime (non-blocking)
    unawaited(_backgroundRefresh());
  }

  /// Runs after navigation — never blocks the UI.
  Future<void> _backgroundRefresh() async {
    try {
      // Always initialize FCM so message listeners and cold-launch handlers are active
      unawaited(FcmService.instance.init());

      final isConnected = await NetworkManager.instance.isConnected();
      if (!isConnected) return;

      // Delta sync — picks up any new tests/questions since last sync
      unawaited(SyncingController.instance.syncAll(showUiLoading: false));

      // Start Realtime
      final uid = authRepo.currentUser?.id ?? '';
      final downloadedIds = SubjectsController.instance.subjects
          .where((s) => s.isDownloaded || s.isEntranceDownloaded)
          .map((s) => s.id)
          .toList();
      unawaited(RealtimeService.instance.start(downloadedIds, userId: uid));

      // Load payment config with auth (RLS-protected)
      unawaited(PaymentConfigService.instance.load());

      // Load notifications in background
      unawaited(
        NotificationsController.instance.loadNotifications(syncRemote: true),
      );

      // Sync tips & news now that user is authenticated (enables Others badge immediately)
      unawaited(TipsAndNewsController.instance.syncRemote());

      // Periodic session check (12h gap)
      await _periodicSessionCheck();
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    }
  }

  /// Validates session at most once every 12 hours. Triggers logout if device unauthorized.
  Future<void> _periodicSessionCheck() async {
    try {
      // Must be logged in
      if (authRepo.currentUser == null) return;

      // Check interval
      final lastMs = deviceStorage.read<int>(_kLastSessionCheckKey);
      final now = DateTime.now().millisecondsSinceEpoch;
      if (lastMs != null &&
          now - lastMs < _kSessionCheckInterval.inMilliseconds) {
        return; // Too soon — skip
      }

      // Need internet
      final isConnected = await NetworkManager.instance.isConnected();
      if (!isConnected) return;

      // Run the check — fetchUserRecord handles device-mismatch logout
      final ok = await UserController.instance.fetchUserRecord();

      // Only update timestamp on success
      if (ok) {
        deviceStorage.write(_kLastSessionCheckKey, now);
      }
    } catch (_) {
      // Non-fatal — never interrupt user for background check failure
    }
  }

  static const Duration _kResumeSyncInterval = Duration(minutes: 30);

  /// Silently delta-syncs content when the app is resumed from background,
  /// provided that at least 30 minutes have elapsed since the last delta sync.
  Future<void> _onResumeSync() async {
    try {
      if (authRepo.currentUser == null) return;

      if (Get.isRegistered<TipsAndNewsController>()) {
        unawaited(TipsAndNewsController.instance.syncRemote());
      }

      if (!Get.isRegistered<SyncingController>()) return;

      final lastSync = await SyncPrefs.lastSubjectsSync();
      if (lastSync != null) {
        final elapsed = DateTime.now().toUtc().difference(lastSync);
        if (elapsed < _kResumeSyncInterval) return;
      }

      final isConnected = await NetworkManager.instance.isConnected();
      if (!isConnected) return;

      unawaited(SyncingController.instance.syncAll(showUiLoading: false));
    } catch (_) {
      // Non-fatal background refresh
    }
  }

  Future<void> logout() async {
    try {
      AppFullScreenLoader.openLoadingDialog('Logging out...');
      _initStarted = false;
      deviceStorage.remove(_kLastSessionCheckKey);

      if (Get.isRegistered<UserController>()) {
        UserController.instance.cancelSessionWatch();
        UserController.instance.user.value = UserModel.empty();
      }

      // Do not delete user_sessions on logout: deleting the row resets
      // remaining device switch trials and destroys device binding.
      // Sessions are permanently removed only on account deletion.

      try {
        await userRepo.clearLocalUser();
      } catch (_) {}
      try {
        await DatabaseService.instance.clearTipsAndNewsData();
      } catch (_) {}

      // Clean up remote subscriptions and session with strict timeouts
      await Future.wait([
        authRepo
            .logout()
            .timeout(const Duration(seconds: 3))
            .catchError((_) {}),
        SyncingController.instance.clearSyncTimestamps().catchError((_) {}),
        RealtimeService.instance
            .stop()
            .timeout(const Duration(seconds: 2))
            .catchError((_) {}),
        FcmService.instance
            .unsubscribeAll()
            .timeout(const Duration(seconds: 2))
            .catchError((_) {}),
        NotificationRepository.clearCachedAuthStatusForBackground()
            .catchError((_) {}),
      ]).timeout(const Duration(seconds: 4)).catchError((_) => <dynamic>[]);

      try {
        await Supabase.instance.client.auth
            .signOut()
            .timeout(const Duration(seconds: 2));
      } catch (_) {}

      if (Get.isRegistered<NavigationController>()) {
        Get.find<NavigationController>().selectedIdx.value = 0;
        Get.find<NavigationController>().resetNotificationPermissionFlag();
      }
      if (Get.isRegistered<TipsAndNewsController>()) {
        TipsAndNewsController.instance.resetForAuthChange();
      }
    } catch (e) {
      debugPrint('[AuthenticationController] Logout cleanup notice: $e');
    } finally {
      AppFullScreenLoader.stopLoading();
      if (Get.isRegistered<LoginController>()) {
        Get.delete<LoginController>(force: true);
      }
      Get.offAllNamed(Routes.signIn);
    }
  }

  Future<void> deleteAccount(String password) async {
    try {
      if (Get.isRegistered<UserController>()) {
        UserController.instance.isDeleting.value = true;
      }
      AppFullScreenLoader.openLoadingDialog('Deleting account...');
      final user = authRepo.currentUser;
      if (user == null || user.email == null) {
        throw 'No authenticated user found';
      }
      final uid = user.id;

      // 1. Re-authenticate to verify user credentials before destructive action
      await authRepo.reAuthenticate(user.email!, password);

      // 2. Stop listeners & clear user state
      _initStarted = false;
      deviceStorage.remove(_kLastSessionCheckKey);

      if (Get.isRegistered<UserController>()) {
        UserController.instance.cancelSessionWatch();
        UserController.instance.user.value = UserModel.empty();
      }

      await Future.wait([
        RealtimeService.instance.stop(),
        FcmService.instance.unsubscribeAll(),
        NotificationRepository.clearCachedAuthStatusForBackground(),
      ]);

      // 3. Delete backend data (storage receipts, sessions, local user table)
      await userRepo.deleteUserRecord(uid);

      // 4. Clear all SQLite databases and sync timestamps
      await Future.wait([
        DatabaseService.instance.clearAllData(),
        SyncingController.instance.clearSyncTimestamps(),
      ]);

      // 5. Erase device storage & secure storage credentials
      await deviceStorage.erase();
      try {
        const secureStorage = FlutterSecureStorage();
        await secureStorage.deleteAll();
      } catch (_) {}

      // 6. Delete account from Supabase Auth via delete_own_account() RPC
      await authRepo.deleteAccount();

      if (Get.isRegistered<NavigationController>()) {
        Get.find<NavigationController>().selectedIdx.value = 0;
        Get.find<NavigationController>().resetNotificationPermissionFlag();
      }
      if (Get.isRegistered<TipsAndNewsController>()) {
        TipsAndNewsController.instance.resetForAuthChange();
      }

      AppFullScreenLoader.stopLoading();
      Get.offAllNamed(Routes.signIn);
    } catch (e) {
      AppFullScreenLoader.stopLoading();
      throw AppExceptionHandler.handle(e);
    } finally {
      if (Get.isRegistered<UserController>()) {
        UserController.instance.isDeleting.value = false;
      }
    }
  }
}
