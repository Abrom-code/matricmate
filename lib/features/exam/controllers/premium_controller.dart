import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:matricmate/common/widgets/loaders/full_screen_loader.dart';
import 'package:matricmate/data/repositories/payment/payment_repository.dart';
import 'package:matricmate/data/services/payment_config_service.dart';
import 'package:matricmate/features/authentication/controllers/authentication_controller.dart';
import 'package:matricmate/features/exam/models/subscription_plan.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/routes/app_routes.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/helpers/snackbar_helper.dart';
import 'package:matricmate/utils/helpers/test_access_helper.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';
import 'package:matricmate/utils/network_manager/network_manager.dart';
import 'package:flutter/material.dart';

class PremiumController extends GetxController {
  static PremiumController get instance => Get.find();

  final PaymentRepository _repo = PaymentRepository();
  final UserController _userController = Get.find<UserController>();
  final _cfg = PaymentConfigService.instance;

  /// Currently selected subscription plan (defaults to 1 Year).
  final selectedPlan = Rx<SubscriptionPlan>(SubscriptionPlan.featured);

  /// Current price in ETB for the selected plan.
  int get selectedPlanPrice => _cfg.getPriceForPlan(
    selectedPlan.value.key,
    selectedPlan.value.defaultPrice,
  );

  /// Currently selected payment method.
  final selectedPayment = Rxn<PaymentConfig>();

  final receipt = Rxn<XFile>();
  final showReceiptError = false.obs;
  final isUploading = false.obs;

  static const int maxUploads = 2;

  final receiptCount = 0.obs;
  final hasPendingReceipt = false.obs;
  bool get exceededUploadLimit =>
      _userController.user.value.exceededUploadLimit ||
      receiptCount.value >= maxUploads;

  late final TextEditingController urlFiledController;
  late GlobalKey<FormState> paymentFormKey;

  @override
  void onInit() {
    urlFiledController = TextEditingController();
    paymentFormKey = GlobalKey<FormState>();

    receiptCount.value = _userController.user.value.receiptUploadCount;

    // Load payment config if not yet loaded or empty
    if (!_cfg.isLoaded.value || _cfg.methods.isEmpty) {
      _cfg.load();
    }

    // Pick the first available method once methods are loaded.
    _selectDefault();

    _fetchReceiptCount();

    // Sync receiptCount and pending status whenever user model updates
    ever(_userController.user, (user) {
      receiptCount.value = user.receiptUploadCount;
      if (user.isActive || user.isInactive) {
        hasPendingReceipt.value = false;
      } else if (user.isPending) {
        hasPendingReceipt.value = true;
      }
    });

    // Keep selection valid when the methods list changes (Realtime update).
    ever(_cfg.methods, (_) {
      final current = selectedPayment.value;
      final list = _cfg.methods;

      if (list.isEmpty) {
        selectedPayment.value = null;
        return;
      }

      // If current selection is gone from the new list, reset to first.
      if (current == null || !list.contains(current)) {
        selectedPayment.value = list.first;
      }
    });

    super.onInit();
  }

  Future<void> reloadPaymentConfig() async {
    await _cfg.load(force: true);
  }

  void _selectDefault() {
    final list = _cfg.methods;
    if (list.isNotEmpty) {
      selectedPayment.value = list.first;
    }
    // If list is still empty (loading), the `ever` above will pick it up.
  }

  Future<void> _fetchReceiptCount() async {
    final userId = await _userController.ensureAuthenticatedUserId();
    receiptCount.value = _userController.user.value.receiptUploadCount;
    if (userId.isNotEmpty) {
      receiptCount.value = await _repo.getReceiptCount(userId);
      try {
        final pending = await _repo.hasPendingReceipt(userId);
        hasPendingReceipt.value = pending;
        if (pending &&
            !_userController.user.value.isActive &&
            !_userController.user.value.isPending) {
          await _repo.setUserPending(userId);
          await _userController.fetchUserRecord(force: true);
        }
      } catch (_) {}
    }
  }

  Future<void> pasteFromClipboard() async {
    final data = await Clipboard.getData('text/plain');
    if (data?.text != null) {
      urlFiledController.text = data!.text!;
    }
  }

  Future<void> pickReceipt() async {
    if (_userController.isAdmin.value || _userController.user.value.isActive) {
      TestAccessHelper.showSafeInfoToast('Your Premium account is already active!');
      return;
    }
    if (_userController.user.value.isPending || hasPendingReceipt.value) {
      Get.offNamed(Routes.paymentVerification);
      return;
    }
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1280,
        imageQuality: 60,
      );
      if (file != null) {
        receipt.value = file;
        showReceiptError.value = false;
      }
    } catch (_) {
      ToastHelper.error('Failed to pick image');
    }
  }

  Future<void> completePayment() async {
    if (isUploading.value) return;

    try {
      if (_userController.isAdmin.value || _userController.user.value.isActive) {
        TestAccessHelper.showSafeInfoToast('Your Premium account is already active!');
        Get.until((route) => route.isFirst);
        return;
      }

      if (_userController.user.value.isPending || hasPendingReceipt.value) {
        Get.offNamed(Routes.paymentVerification);
        ToastHelper.info(
          'Your previous receipt is still awaiting verification.',
        );
        return;
      }

      if (exceededUploadLimit) {
        Get.offNamed(Routes.contactAdmin);
        return;
      }

      if (receipt.value == null) {
        showReceiptError.value = true;
        return;
      }

      if (!paymentFormKey.currentState!.validate()) return;

      final payment = selectedPayment.value;
      if (payment == null) {
        ToastHelper.warning('Please select a payment method!');
        return;
      }

      // Show loading immediately so double-taps cannot slip through.
      isUploading.value = true;

      final isConnected = await NetworkManager.instance.isConnected();
      if (!isConnected) {
        ToastHelper.warning('No Internet!');
        return;
      }

      final userId = await _userController.ensureAuthenticatedUserId();
      if (userId.isEmpty) {
        if (Get.isRegistered<AuthenticationController>()) {
          AuthenticationController.instance.handleUnexpectedSignOut();
        } else {
          SnackbarHelper.error(
            'Session Expired',
            'Please log in again to upload your receipt.',
          );
        }
        return;
      }

      // Re-verify live server state before uploading to Cloudflare R2 so another
      // device, stale session, or unreviewed pending receipt can never produce
      // duplicate pending submissions.
      await _userController.fetchUserRecord(force: true);
      if (_userController.isAdmin.value || _userController.user.value.isActive) {
        TestAccessHelper.showSafeInfoToast('Your Premium account is already active!');
        Get.until((route) => route.isFirst);
        return;
      }

      final serverPending = await _repo.hasPendingReceipt(userId);
      if (_userController.user.value.isPending || serverPending) {
        hasPendingReceipt.value = true;
        if (!_userController.user.value.isPending) {
          await _repo.setUserPending(userId);
          await _userController.fetchUserRecord(force: true);
        }
        Get.offNamed(Routes.paymentVerification);
        ToastHelper.info(
          'Your previous receipt is still awaiting verification.',
        );
        return;
      }

      final result = await _repo.uploadReceipt(receipt.value!, userId);

      final plan = selectedPlan.value;
      final price = selectedPlanPrice;

      await _repo.savePaymentReceipt(
        userId: userId,
        receiptPath: result['filePath']!,
        receiptUrl: result['url']!,
        paymentMethod: payment.key,
        verificationUrl: urlFiledController.text.trim(),
        planKey: plan.key,
        planDurationMonths: plan.durationMonths,
        amount: price,
      );

      hasPendingReceipt.value = true;
      await _userController.fetchUserRecord(force: true);

      Get.offNamed(Routes.paymentVerification);
      ToastHelper.success('Payment submitted!');
    } catch (e) {
      final errLower = e.toString().toLowerCase();
      if (errLower.contains('pending_receipt_exists') ||
          errLower.contains('uq_payment_receipts_one_pending_per_user') ||
          errLower.contains('already exists')) {
        hasPendingReceipt.value = true;
        await _userController.fetchUserRecord(force: true).catchError((_) => false);
        Get.offNamed(Routes.paymentVerification);
        ToastHelper.info(
          'You already have a pending receipt waiting for verification.',
        );
        return;
      }
      if (errLower.contains('already_premium')) {
        await _userController.fetchUserRecord(force: true).catchError((_) => false);
        TestAccessHelper.showSafeInfoToast('Your Premium account is already active!');
        Get.until((route) => route.isFirst);
        return;
      }
      AppExceptionHandler.handleResponse(e);
    } finally {
      isUploading.value = false;
    }
  }

  Future<void> cancelPayment() async {
    try {
      final userId = await _userController.ensureAuthenticatedUserId();
      if (userId.isEmpty) {
        if (Get.isRegistered<AuthenticationController>()) {
          AuthenticationController.instance.handleUnexpectedSignOut();
        } else {
          ToastHelper.warning('Session expired. Please log in again.');
        }
        return;
      }

      final isConnected = await NetworkManager.instance.isConnected();
      if (!isConnected) {
        ToastHelper.warning('No Internet!');
        return;
      }

      // Show full-screen loading dialog with spinner & status
      isUploading.value = true;
      AppFullScreenLoader.openLoadingDialog('Cancelling payment...');

      await _repo.cancelPayment(userId);
      await _userController.fetchUserRecord();

      receipt.value = null;
      showReceiptError.value = false;
      urlFiledController.clear();
      receiptCount.value = 0;
      hasPendingReceipt.value = false;

      // Close loading dialog before navigation
      AppFullScreenLoader.stopLoading();

      // Pop back all the way to home (subjects screen)
      Get.until((route) => route.isFirst);
      ToastHelper.success('Payment cancelled');
    } catch (e) {
      AppFullScreenLoader.stopLoading();
      AppExceptionHandler.handleResponse(e);
    } finally {
      AppFullScreenLoader.stopLoading();
      isUploading.value = false;
    }
  }

  @override
  void onClose() {
    showReceiptError.value = false;
    urlFiledController.dispose();
    super.onClose();
  }
}
