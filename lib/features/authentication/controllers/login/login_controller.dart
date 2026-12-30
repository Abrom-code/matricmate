import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get/get.dart';
import 'package:matricmate/common/widgets/dialogs/confirm_dialog_box.dart';
import 'package:matricmate/data/repositories/authentication/authentication_repository.dart';
import 'package:matricmate/data/repositories/user/user_repository.dart';
import 'package:matricmate/data/services/device_service.dart';
import 'package:matricmate/data/services/session_service.dart';
import 'package:matricmate/features/authentication/controllers/authentication_controller.dart';
import 'package:matricmate/features/authentication/models/user_model.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/helpers/snackbar_helper.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';
import 'package:matricmate/utils/network_manager/network_manager.dart';

class LoginController extends GetxController {
  static LoginController get instance => Get.find();
  final authRepo = Get.find<AuthenticationRepository>();
  final authController = Get.find<AuthenticationController>();

  final _secureStorage = const FlutterSecureStorage();

  final rememberMe = false.obs;
  final hidePassword = true.obs;

  TextEditingController email = TextEditingController();
  TextEditingController password = TextEditingController();
  final RxBool isLogging = false.obs;

  GlobalKey<FormState> loginFormkey = GlobalKey<FormState>();

  @override
  void onInit() {
    email = TextEditingController();
    password = TextEditingController();
    loginFormkey = GlobalKey<FormState>();
    loadCredentials();
    super.onInit();
  }

  Future<void> emailAndPasswordLogin() async {
    try {
      if (!loginFormkey.currentState!.validate()) return;

      // Show loading immediately so the button feels responsive.
      isLogging.value = true;

      final emailText = email.text.trim();
      final passwordText = password.text.trim();

      if (rememberMe.value) {
        await _secureStorage.write(key: 'saved_email', value: emailText);
      } else {
        await _secureStorage.delete(key: 'saved_email');
      }
      await _secureStorage.delete(key: 'saved_password');

      // Network check
      final isConnected = await NetworkManager.instance.isConnected();
      if (!isConnected) {
        ToastHelper.warning('No Internet!');
        return;
      }

      await authRepo.loginUsingEmailAndPassword(emailText, passwordText);

      final user = authRepo.currentUser;
      if (user == null) {
        throw 'Authentication failed. Please try again.';
      }
      final uid = user.id;

      // Fetch or auto-create user profile in public.users without ever
      // overwriting an existing active profile on a transient network error.
      final userRepo = Get.isRegistered<UserRepository>()
          ? Get.find<UserRepository>()
          : UserRepository();
      late UserModel resolvedUser;
      try {
        final existingProfile = await userRepo.fetchCurrentUserDetailsOrThrow();
        if (existingProfile != null) {
          resolvedUser = existingProfile;
          await userRepo.updateLocalUser(existingProfile);
        } else {
          final fallbackUser = UserModel.fromAuthMetadata(
            id: uid,
            email: user.email ?? emailText,
            metadata: user.userMetadata,
          );
          await userRepo.saveUserRecord(fallbackUser);
          resolvedUser = fallbackUser;
        }
      } catch (profileErr) {
        resolvedUser = (await userRepo.getLocalUser()) ??
            UserModel.fromAuthMetadata(
              id: uid,
              email: user.email ?? emailText,
              metadata: user.userMetadata,
            );
        await userRepo.updateLocalUser(resolvedUser);
        if (kDebugMode) {
          debugPrint('[LoginController] Profile sync notice: $profileErr');
        }
      }

      if (Get.isRegistered<UserController>()) {
        UserController.instance.user.value = resolvedUser;
      }

      final deviceId = await DeviceService.getDeviceId();
      final sessionResult = await SessionService().validateSessionDetailed(
        uid,
        deviceId,
        email: emailText,
      );

      if (SessionService.isWhitelistedTester(emailText)) {
        authController.screenRedirect();
        return;
      }

      if (sessionResult == SessionValidationResult.error) {
        await authRepo.logout();
        SnackbarHelper.error(
          'Session Error',
          'Could not verify your device session. Please check your internet connection and try again.',
        );
        return;
      }

      if (sessionResult == SessionValidationResult.blocked) {
        await authRepo.logout();
        await AppDialogBoxes.deviceLocked(emailText);
        return;
      }

      authController.screenRedirect();
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('[LoginController] Login error: $e\n$st');
      }
      AppExceptionHandler.handleResponse(e);
    } finally {
      isLogging.value = false;
    }
  }

  Future<void> loadCredentials() async {
    final savedEmail = await _secureStorage.read(key: 'saved_email');
    if (savedEmail != null && savedEmail.isNotEmpty) {
      if (email.text.isEmpty) {
        email.text = savedEmail;
      }
      rememberMe.value = true;
    }
  }

  @override
  void onClose() {
    email.dispose();
    password.dispose();
    super.onClose();
  }
}
