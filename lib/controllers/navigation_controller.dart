import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:matricmate/data/services/fcm_service.dart';
import 'package:matricmate/features/challenges/screens/challenge_home_screen.dart';
import 'package:matricmate/features/exam/controllers/bookmark_controller.dart';
import 'package:matricmate/features/exam/screens/subject/subjects.dart';
import 'package:matricmate/features/notifications/controllers/notifications_controller.dart';
import 'package:matricmate/features/personalization/controllers/analytics_controller.dart';
import 'package:matricmate/features/personalization/screens/others/others_screen.dart';
import 'package:matricmate/features/personalization/screens/profile/profile.dart';
import 'package:matricmate/features/tips_and_news/controllers/tips_and_news_controller.dart';
import 'package:matricmate/routes/app_routes.dart';

class NavigationController extends GetxController {
  static NavigationController get instance => Get.find();

  final Rx<int> selectedIdx = 0.obs;

  /// Cooldown tracking to prevent spamming Supabase on rapid tab switches
  DateTime _lastNotifSync = DateTime(2000);
  DateTime _lastAnalyticsLoad = DateTime(2000);
  static const _notifCooldown = Duration(seconds: 30);
  static const _analyticsCooldown = Duration(seconds: 60);

  late final PageController pageController;

  /// Screens are instantiated once and kept alive via AutomaticKeepAlive.
  late final List<Widget> pages;

  @override
  void onInit() {
    super.onInit();
    pageController = PageController(initialPage: selectedIdx.value);

    // Ensure BookmarkController is registered before BookmarkScreen builds.
    if (!Get.isRegistered<BookmarkController>()) {
      Get.lazyPut<BookmarkController>(() => BookmarkController(), fenix: true);
    }
    if (!Get.isRegistered<AnalyticsController>()) {
      Get.lazyPut<AnalyticsController>(() => AnalyticsController(), fenix: true);
    }
    // Eagerly initialize TipsAndNewsController so unread badge state is available immediately.
    TipsAndNewsController.instance;

    pages = [
      const _KeepAlivePage(child: SubjectsScreen()),
      const _KeepAlivePage(child: ChallengeHomeScreen()),
      const _KeepAlivePage(child: OthersScreen()),
      const _KeepAlivePage(child: ProfileScreen()),
    ];

    // If the app cold-launched from a notification tap, the FCM handler
    // deferred navigation because the route stack wasn't ready yet.
    // Now that NavigationMenu is mounted, drain the pending payload.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FcmService.instance.consumePendingNavigation();
    });
  }

  @override
  void onClose() {
    pageController.dispose();
    super.onClose();
  }

  bool _notificationPermissionRequested = false;

  /// Prompts for notification permission once when the main navigation screen is opened.
  void requestNotificationPermissionIfNeeded() {
    if (_notificationPermissionRequested) return;
    _notificationPermissionRequested = true;
    unawaited(FcmService.instance.requestPermissionIfNeeded());
  }

  /// Resets the flag on logout so subsequent logins can prompt if still needed.
  void resetNotificationPermissionFlag() {
    _notificationPermissionRequested = false;
  }

  /// Called by the nav bar tap — animates the PageView.
  void changePage(int index) {
    selectedIdx.value = index;
    if (pageController.hasClients) {
      pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
    _triggerTabSideEffects(index);
  }

  /// Called when the user swipes — syncs the nav bar indicator.
  void onPageChanged(int index) {
    selectedIdx.value = index;
    _triggerTabSideEffects(index);
  }

  /// Shared logic for tab switch side-effects with cooldown guards.
  void _triggerTabSideEffects(int index) {
    if (index == 0 && Get.isRegistered<NotificationsController>()) {
      final now = DateTime.now();
      if (now.difference(_lastNotifSync) > _notifCooldown) {
        _lastNotifSync = now;
        unawaited(
          NotificationsController.instance.loadNotifications(syncRemote: true),
        );
      }
    }
    if (index == 2) {
      if (Get.isRegistered<AnalyticsController>()) {
        final now = DateTime.now();
        if (now.difference(_lastAnalyticsLoad) > _analyticsCooldown) {
          _lastAnalyticsLoad = now;
          unawaited(AnalyticsController.instance.loadAll());
        }
      }
      unawaited(TipsAndNewsController.instance.loadLocalData());
      unawaited(TipsAndNewsController.instance.syncRemote());
    }
  }

  /// Navigates to a top-level tab in NavigationMenu, popping any pushed routes
  /// so that the bottom navigation bar is always visible.
  static void navigateToTab(int index) {
    if (Get.isRegistered<NavigationController>()) {
      final ctrl = Get.find<NavigationController>();
      Get.until((route) => route.isFirst);
      ctrl.changePage(index);
    } else {
      Get.offAllNamed(Routes.navigationMenu);
      Future.delayed(const Duration(milliseconds: 50), () {
        if (Get.isRegistered<NavigationController>()) {
          Get.find<NavigationController>().changePage(index);
        }
      });
    }
  }
}

// Keep-alive wrapper: prevents PageView from disposing screens on swipe

class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});
  final Widget child;

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
