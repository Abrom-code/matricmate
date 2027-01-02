import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Color;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:get_storage/get_storage.dart';
import 'package:matricmate/firebase_options.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get/get.dart';
import 'package:matricmate/data/repositories/notifications/notification_repository.dart';
import 'package:matricmate/features/notifications/controllers/notifications_controller.dart';
import 'package:matricmate/features/notifications/models/notification_model.dart';
import 'package:matricmate/features/notifications/screens/notification_detail_screen.dart';
import 'package:matricmate/features/notifications/services/notification_link_parser.dart';
import 'package:matricmate/features/notifications/services/notification_navigator.dart';
import 'package:matricmate/features/authentication/models/user_model.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/routes/app_routes.dart';
import 'package:matricmate/utils/helpers/test_access_helper.dart';

/// Top-level FCM background handler for isolate message processing.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Guard against duplicate-app if isolate is reused
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  }

  // All FCM messages are data-only (no notification field), so we always
  // need to show a local notification manually.
  // Data-only message: show OS banner manually
  const channel = AndroidNotificationChannel(
    'matricmate_default',
    'General Notifications',
    description: 'Announcements, payment updates, and new exam alerts',
    importance: Importance.high,
  );

  final plugin = FlutterLocalNotificationsPlugin();

  await plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()
      ?.createNotificationChannel(channel);

  await plugin.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('@drawable/ic_notification'),
      iOS: DarwinInitializationSettings(),
    ),
  );

  // If FCM message already has a notification payload, Android system automatically
  // displays it using the default channel in AndroidManifest.xml. Showing it manually
  // would create a duplicate banner.
  if (message.notification != null) {
    return;
  }

  final allowed = await NotificationRepository.shouldDisplayBackgroundPush(
    data: message.data,
  );
  if (!allowed) {
    return;
  }

  final rawTitle = message.data['title']?.toString();
  final rawBody = message.data['body']?.toString();
  final title = rawTitle != null ? NotificationLinkParser.stripTags(rawTitle) : null;
  final body = rawBody != null ? NotificationLinkParser.stripTags(rawBody) : null;

  final notifIdStr = message.data['notification_id']?.toString();
  final int notifId = (notifIdStr != null && int.tryParse(notifIdStr) != null)
      ? int.parse(notifIdStr)
      : ('${title}_$body'.hashCode & 0x7FFFFFFF);

  if (title != null && body != null) {
    await plugin.show(
      id: notifId & 0x7FFFFFFF,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel.id,
          channel.name,
          channelDescription: channel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/ic_notification',
          color: const Color(0xFF009688),
          largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
        ),
        iOS: const DarwinNotificationDetails(),
      ),
      payload: jsonEncode(message.data),
    );
  }
}

/// Wraps FCM + flutter_local_notifications for token management, foreground banners, and tap routing.
class FcmService {
  FcmService._();
  static final FcmService instance = FcmService._();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  final NotificationRepository _repo = NotificationRepository();

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'matricmate_default',
    'General Notifications',
    description: 'Announcements, payment updates, and new exam alerts',
    importance: Importance.high,
  );

  bool _initialized = false;

  /// Pending notification tap payload stored when the app is still
  /// transitioning routes (cold launch / background resume). Consumed
  /// by [consumePendingNavigation] once the NavigationMenu is ready.
  static Map<String, dynamic>? _pendingTapPayload;

  /// Prevents stale launch notifications from re-navigating on hot restart.
  bool _shouldHandleLaunch(int hash) {
    final storage = GetStorage();
    final lastHash = storage.read<int>('_lastLaunchNotifHash');
    if (lastHash == hash) return false;
    storage.write('_lastLaunchNotifHash', hash);
    return true;
  }

  bool _isRequestingPermission = false;
  bool _hasPromptedThisSession = false;
  DateTime? _lastPermissionCheck;

  /// Requests notification permissions if not already granted.
  ///
  /// - If permission is already granted, returns settings without showing any prompt.
  /// - Prompts the user once when the app starts if notifications are not yet allowed.
  /// - Once prompted in the current session, it will NOT prompt again during this session
  ///   if the user clicks Back or dismisses the dialog (preventing annoying loops).
  /// - Each time the app starts afresh (cold start), it will ask the user again.
  /// - If [force] is true, prompts even if already requested this session.
  Future<NotificationSettings?> requestPermissionIfNeeded({
    bool force = false,
  }) async {
    if (_isRequestingPermission) return null;

    final now = DateTime.now();
    // Cooldown guard to avoid rapid duplicate checks within 3 seconds
    if (_lastPermissionCheck != null &&
        now.difference(_lastPermissionCheck!).inSeconds < 3) {
      return null;
    }

    _isRequestingPermission = true;
    _lastPermissionCheck = now;

    try {
      final settings = await _messaging.getNotificationSettings();
      if (settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional) {
        return settings;
      }

      // If already prompted during this app session, do not prompt again (prevents Back button loops)
      if (!force && _hasPromptedThisSession) {
        debugPrint(
          '[FcmService] Notification permission already requested this session; skipping',
        );
        return settings;
      }

      // Mark prompted for this session BEFORE showing the dialog
      _hasPromptedThisSession = true;

      final updated = await _messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      if (updated.authorizationStatus == AuthorizationStatus.authorized ||
          updated.authorizationStatus == AuthorizationStatus.provisional) {
        final token = await _messaging.getToken();
        await _saveTokenIfLoggedIn(token);
        await _subscribeToStreamTopics();
      }

      return updated;
    } catch (e) {
      debugPrint('[FcmService] requestPermissionIfNeeded error: $e');
      return null;
    } finally {
      _isRequestingPermission = false;
    }
  }

  /// Resets the session prompt flag so permission can be requested again in this session.
  void resetSessionPromptFlag() {
    _hasPromptedThisSession = false;
  }

  /// Checks whether notifications are currently authorized on this device.
  Future<bool> isPermissionGranted() async {
    try {
      final localEnabled = await _localNotifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.areNotificationsEnabled();
      if (localEnabled == false) return false;

      final settings = await _messaging.getNotificationSettings();
      return settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
    } catch (_) {
      return true;
    }
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    // DISABLE foreground notification presentation — we send data-only FCM
    // messages, so there's nothing for the SDK to auto-show. All display is
    // handled manually in _onForegroundMessage and the Realtime listener.
    await _messaging.setForegroundNotificationPresentationOptions(
      alert: false,
      badge: true,
      sound: false,
    );

    await _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(_channel);

    await _localNotifications.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_notification'),
        iOS: DarwinInitializationSettings(),
      ),
      onDidReceiveNotificationResponse: (response) {
        if (response.payload == null || response.payload!.isEmpty) return;
        try {
          _handleTap(Map<String, dynamic>.from(jsonDecode(response.payload!)));
        } catch (_) {}
      },
    );

    // Register/refresh token for personal and stream-based pushes (network-safe)
    String? token;
    try {
      token = await _messaging.getToken();
      await _saveTokenIfLoggedIn(token);
    } catch (e) {
      debugPrint('[FcmService] initial getToken notice: $e');
    }
    _messaging.onTokenRefresh.listen(_saveTokenIfLoggedIn);

    // Subscribe to FCM topics for broadcast delivery
    await _subscribeToStreamTopics();

    // Startup race guard: retry token save once userId loads
    if (UserController.instance.user.value.id.isEmpty) {
      Worker? startupSaveWorker;
      startupSaveWorker = ever(UserController.instance.user, (
        UserModel u,
      ) async {
        if (u.id.isNotEmpty) {
          startupSaveWorker?.dispose();
          startupSaveWorker = null;
          await _saveTokenIfLoggedIn(token);
          await _subscribeToStreamTopics();
        }
      });
    }

    FirebaseMessaging.onMessage.listen(_onForegroundMessage);
    FirebaseMessaging.onMessageOpenedApp.listen((m) => _handleTap(m.data));

    // App cold-launched by tapping a FCM notification
    final initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) {
      if (_shouldHandleLaunch(initialMessage.data.hashCode)) {
        _handleTap(initialMessage.data);
      }
    }

    // App cold-launched by tapping a local notification (Realtime banner)
    final launchDetails = await _localNotifications
        .getNotificationAppLaunchDetails();
    if (launchDetails?.didNotificationLaunchApp == true) {
      final payload = launchDetails!.notificationResponse?.payload;
      if (payload != null && payload.isNotEmpty) {
        final hash = payload.hashCode;
        if (_shouldHandleLaunch(hash)) {
          try {
            _handleTap(Map<String, dynamic>.from(jsonDecode(payload)));
          } catch (_) {}
        }
      }
    }
  }

  Future<void> _saveTokenIfLoggedIn(String? token) async {
    if (token == null) return;
    final userId = UserController.instance.user.value.id;
    if (userId.isEmpty) return;
    if (kDebugMode) {
      debugPrint('[FcmService] saving FCM token for user');
    }
    await _repo.saveFcmToken(userId, token);
  }

  /// Saves FCM token after login and re-subscribes stream topics.
  Future<void> saveTokenForCurrentUser() async {
    final token = await _messaging.getToken();
    await _saveTokenIfLoggedIn(token);
    await _subscribeToStreamTopics();
  }

  /// Cache of recently shown banner keys within a 15-second window to prevent duplicate popups
  final Map<String, DateTime> _recentlyShownBanners = {};

  bool _shouldShowBanner(String key) {
    final now = DateTime.now();
    _recentlyShownBanners.removeWhere(
      (_, time) => now.difference(time).inSeconds > 15,
    );
    if (_recentlyShownBanners.containsKey(key)) {
      return false;
    }
    _recentlyShownBanners[key] = now;
    return true;
  }

  /// Shows a local notification banner with full payload for deep-link routing.
  Future<void> showBanner({
    required int id,
    required String title,
    required String body,
    Map<String, dynamic>? payload,
  }) async {
    final dedupKey = 'id_$id';
    if (!_shouldShowBanner(dedupKey)) {
      debugPrint('[FcmService] Suppressing duplicate banner for id=$id');
      return;
    }

    try {
      // Encode full payload for tap routing
      final encoded = jsonEncode(payload ?? {'type': 'announcement'});
      await _localNotifications.show(
        id: id & 0x7FFFFFFF,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channel.id,
            _channel.name,
            channelDescription: _channel.description,
            importance: Importance.high,
            priority: Priority.high,
            icon: '@drawable/ic_notification',
            color: const Color(0xFF009688),
            largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
          ),
          iOS: const DarwinNotificationDetails(),
        ),
        payload: encoded,
      );
    } catch (e) {
      debugPrint('[FcmService] showBanner failed: $e');
    }
  }

  Future<void> _onForegroundMessage(RemoteMessage message) async {
    final type = message.data['type']?.toString() ?? '';
    final notification = message.notification;
    final title = notification?.title ?? message.data['title']?.toString();
    final body = notification?.body ?? message.data['body']?.toString();

    final notifIdStr = message.data['notification_id']?.toString();
    final challengeIdStr = message.data['challenge_id']?.toString();

    // Deduplicate by notification_id, challenge_id, or title+body
    final dedupKey = notifIdStr != null && notifIdStr.isNotEmpty
        ? 'id_$notifIdStr'
        : (challengeIdStr != null && challengeIdStr.isNotEmpty
            ? 'challenge_${type}_$challengeIdStr'
            : 'text_${title}_$body');

    final currentUser = UserController.instance.user.value;
    final effStatus = currentUser.id.isNotEmpty
        ? NotificationRepository.effectiveUserStatus(
            rawStatus: currentUser.status,
            isExpired: currentUser.isExpired,
          )
        : null;
    if (!NotificationRepository.matchesPushTarget(
      data: message.data,
      userId: currentUser.id.isNotEmpty ? currentUser.id : null,
      effectiveStatus: effStatus,
    )) {
      debugPrint(
        '[FcmService] Suppressing push notification for current user state (status=${effStatus ?? "unknown"})',
      );
      return;
    }

    if (!_shouldShowBanner(dedupKey)) {
      debugPrint('[FcmService] Suppressing duplicate foreground banner: key=$dedupKey');
      return;
    }

    // Skip snackbar for types already handled by Realtime
    if (type != 'announcement' && type != 'new_content' && type != 'challenge') {
      // Show in-app snackbar for payment/test notifications
      if (type == 'payment_status' || type == 'payment') {
        Get.snackbar(
          title ?? 'Payment Update',
          body ?? '',
          duration: const Duration(seconds: 5),
          snackPosition: SnackPosition.TOP,
        );
      } else if (type == 'new_test') {
        Get.snackbar(
          title ?? 'New Test Available',
          body ?? '',
          duration: const Duration(seconds: 4),
          snackPosition: SnackPosition.TOP,
        );
      }
    }

    // Show OS banner manually — using deterministic ID so Android merges identical notifications
    if (title != null && body != null) {
      final notifId = notifIdStr != null && int.tryParse(notifIdStr) != null
          ? int.parse(notifIdStr)
          : ('${title}_$body'.hashCode & 0x7FFFFFFF);

      await _localNotifications.show(
        id: notifId & 0x7FFFFFFF,
        title: NotificationLinkParser.stripTags(title),
        body: NotificationLinkParser.stripTags(body),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channel.id,
            _channel.name,
            channelDescription: _channel.description,
            importance: Importance.high,
            priority: Priority.high,
            icon: '@drawable/ic_notification',
            color: const Color(0xFF009688),
            largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
          ),
          iOS: const DarwinNotificationDetails(),
        ),
        payload: jsonEncode(message.data),
      );

      // Insert into local SQLite immediately so it appears offline & instantaneously
      final currentUserId = UserController.instance.user.value.id;
      if (currentUserId.isNotEmpty) {
        final newNotif = AppNotification.fromMap({
          'id': notifId,
          'user_id': currentUserId,
          'title': title,
          'body': body,
          'type': type.isNotEmpty ? type : 'announcement',
          'payload': message.data,
          'target_stream': message.data['target_stream']?.toString(),
          'target_status': message.data['target_status']?.toString(),
          'is_read': false,
          'created_at': DateTime.now().toIso8601String(),
        });
        try {
          await _repo.insertLocal(newNotif);
        } catch (e) {
          debugPrint('[FcmService] insertLocal failed: $e');
        }
      }
    }

    // Refresh NotificationsController so red dot badge and list update live
    if (Get.isRegistered<NotificationsController>()) {
      unawaited(
        NotificationsController.instance.loadNotifications(syncRemote: true),
      );
    }
  }

  void _handleTap(Map<String, dynamic> data) {
    // If the main NavigationMenu route hasn't settled yet (cold launch or
    // background resume), store the payload and let consumePendingNavigation
    // handle it once the shell is ready.
    final currentRoute = Get.currentRoute;
    if (currentRoute == Routes.loading ||
        currentRoute == '/' ||
        currentRoute.isEmpty) {
      debugPrint(
        '[FcmService] Route not ready ($currentRoute) — deferring tap navigation',
      );
      _pendingTapPayload = Map<String, dynamic>.from(data);
      return;
    }

    _executeTapNavigation(data);
  }

  /// Actually performs the navigation for a notification tap.
  void _executeTapNavigation(Map<String, dynamic> data) {
    // Ensure notifications list and unread badge are synced on tap
    if (Get.isRegistered<NotificationsController>()) {
      unawaited(
        NotificationsController.instance.loadNotifications(syncRemote: true),
      );
    }

    // Route tap to appropriate screen based on notification type
    final type = data['type']?.toString();
    if (data.containsKey('challenge_id') ||
        type == 'challenge' ||
        type == 'challenge_round' ||
        type == 'challenge_reward') {
      NotificationTestOpener.open(data);
      return;
    }

    switch (type) {
      case 'payment':
      case 'payment_status':
        if (TestAccessHelper.isCurrentUserPremium) {
          Get.until((route) => route.isFirst);
        } else {
          TestAccessHelper.openPremiumRoute(
            route: Routes.paymentVerification,
          );
        }
        break;
      case 'new_content':
      case 'new_test':
        NotificationTestOpener.open(data);
        break;
      default:
        if ((type == 'pilot' || type == 'pilot_exam') &&
            (data['title']?.toString().trim().isEmpty ?? true) &&
            (data['body']?.toString().trim().isEmpty ?? true)) {
          NotificationTestOpener.open(data);
          break;
        }
        // Sync so notification appears in list immediately
        if (Get.isRegistered<NotificationsController>()) {
          NotificationsController.instance.loadNotifications(syncRemote: true);
        }
        final title = data['title']?.toString().trim();
        final body = data['body']?.toString().trim();
        final hasDirectAction = data.containsKey('url') ||
            data.containsKey('button_text') ||
            data.containsKey('action') ||
            data.containsKey('action_pilot') ||
            data.containsKey('pilot_exam_id') ||
            data.containsKey('pilot_url') ||
            data.containsKey('target_status');
        if (title != null &&
            title.isNotEmpty &&
            body != null &&
            body.isNotEmpty &&
            hasDirectAction) {
          if (!Get.isRegistered<NotificationsController>()) {
            Get.put(NotificationsController());
          }
          final rawId = data['notification_id']?.toString();
          final parsedId = (rawId != null && int.tryParse(rawId) != null)
              ? int.parse(rawId)
              : ('${title}_$body'.hashCode & 0x7FFFFFFF);
          final uid = UserController.instance.user.value.id;
          final notif = AppNotification.fromMap({
            'id': parsedId,
            'user_id': uid,
            'title': title,
            'body': body,
            'type': (type != null && type.isNotEmpty) ? type : 'announcement',
            'payload': data,
            'target_stream': data['target_stream']?.toString(),
            'target_status': data['target_status']?.toString(),
            'is_read': true,
            'created_at': DateTime.now().toIso8601String(),
          });
          if (uid.isNotEmpty) {
            unawaited(_repo.insertLocal(notif));
          }
          Get.to(() => NotificationDetailScreen(notification: notif));
          break;
        }
        Get.toNamed(Routes.notifications);
    }
  }

  /// Called by [NavigationController] once the NavigationMenu is fully mounted.
  /// Drains any pending notification-tap payload that was stored during cold
  /// launch or background resume when the route stack wasn't ready.
  void consumePendingNavigation() {
    final data = _pendingTapPayload;
    if (data == null) return;
    _pendingTapPayload = null;

    // Give the route stack one more frame to settle, then navigate.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _executeTapNavigation(data);
    });
  }

  /// Unsubscribes from all topics and clears token from backend on logout.
  Future<void> unsubscribeAll() async {
    try {
      final userId = UserController.instance.user.value.id;
      if (userId.isNotEmpty) {
        await _repo.clearFcmToken(userId);
      }
      await Future.wait([
        _messaging.unsubscribeFromTopic('all_users').catchError((_) {}),
        _messaging.unsubscribeFromTopic('natural').catchError((_) {}),
        _messaging.unsubscribeFromTopic('social').catchError((_) {}),
      ]).timeout(const Duration(seconds: 2));
    } catch (e) {
      debugPrint('[FcmService] unsubscribeAll notice: $e');
    } finally {
      _initialized = false;
    }
  }

  /// Subscribes to 'all_users' and the user's stream topic.
  Future<void> _subscribeToStreamTopics() async {
    try {
      await _messaging.subscribeToTopic('all_users');
      final stream = UserController.instance.user.value.stream.toLowerCase();
      if (stream == 'natural') {
        await _messaging.subscribeToTopic('natural');
        await _messaging.unsubscribeFromTopic('social');
      } else if (stream == 'social') {
        await _messaging.subscribeToTopic('social');
        await _messaging.unsubscribeFromTopic('natural');
      }
    } catch (e) {
      debugPrint('[FcmService] topic subscription failed: $e');
    }
  }
}
