import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:matricmate/data/repositories/notifications/notification_repository.dart';
import 'package:matricmate/data/services/fcm_service.dart';
import 'package:matricmate/features/notifications/models/notification_model.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

class NotificationsController extends GetxController
    with WidgetsBindingObserver {
  static NotificationsController get instance => Get.find();

  final NotificationRepository _repo = NotificationRepository();

  final RxList<AppNotification> notifications = <AppNotification>[].obs;
  final RxInt unreadCount = 0.obs;
  final RxBool isLoading = false.obs;
  final RxBool isNotificationPermissionGranted = true.obs;
  bool _isSyncing = false;
  int _syncEpoch = 0;
  DateTime _lastResumeSyncAt = DateTime(2000);
  static const _resumeSyncCooldown = Duration(seconds: 60);

  // ── Filter state ────────────────────────────────────────────────────
  final Rx<NotificationFilter> selectedFilter = NotificationFilter.all.obs;

  void setFilter(NotificationFilter filter) {
    if (selectedFilter.value != filter) {
      clearSelection();
      selectedFilter.value = filter;
    }
  }

  /// Notifications filtered by the currently active filter.
  List<AppNotification> get filteredNotifications {
    switch (selectedFilter.value) {
      case NotificationFilter.all:
        return notifications.toList();
      case NotificationFilter.unread:
        return notifications.where((n) => !n.isRead).toList();
      case NotificationFilter.newContent:
        return notifications.where((n) => n.isNewContent).toList();
      case NotificationFilter.announcements:
        return notifications.where((n) => n.isAnnouncement).toList();
      case NotificationFilter.challenges:
        return notifications.where((n) => n.isChallenge).toList();
      case NotificationFilter.payments:
        return notifications.where((n) => n.isPayment).toList();
    }
  }

  /// Returns count of notifications matching a specific filter.
  int countForFilter(NotificationFilter filter) {
    switch (filter) {
      case NotificationFilter.all:
        return notifications.length;
      case NotificationFilter.unread:
        return unreadCount.value;
      case NotificationFilter.newContent:
        return notifications.where((n) => n.isNewContent).length;
      case NotificationFilter.announcements:
        return notifications.where((n) => n.isAnnouncement).length;
      case NotificationFilter.challenges:
        return notifications.where((n) => n.isChallenge).length;
      case NotificationFilter.payments:
        return notifications.where((n) => n.isPayment).length;
    }
  }

  /// Available filter categories for the filter bar.
  List<NotificationFilter> get availableFilters {
    final list = <NotificationFilter>[
      NotificationFilter.all,
      NotificationFilter.unread,
      NotificationFilter.newContent,
      NotificationFilter.announcements,
      NotificationFilter.challenges,
    ];

    // Show payments only if user has payments or if payments is currently selected
    if (countForFilter(NotificationFilter.payments) > 0 ||
        selectedFilter.value == NotificationFilter.payments) {
      list.add(NotificationFilter.payments);
    }

    return list;
  }

  // ── Multi-selection state ───────────────────────────────────────────
  final RxSet<int> selectedIds = <int>{}.obs;
  bool get isSelectionMode => selectedIds.isNotEmpty;

  // ── Undo snapshots ──────────────────────────────────────────────────
  AppNotification? _lastDeletedOne;
  int? _lastDeletedOneIndex;
  List<AppNotification>? _lastDeletedAll;
  List<AppNotification>? _lastDeletedSelected;
  Map<int, int>? _lastDeletedSelectedIndexes;

  String get _userId => UserController.instance.user.value.id;
  String get _userStream => UserController.instance.user.value.stream;
  String get _effectiveUserStatus {
    final u = UserController.instance.user.value;
    return NotificationRepository.effectiveUserStatus(
      rawStatus: u.status,
      isExpired: u.isExpired,
    );
  }

  @override
  void onInit() {
    super.onInit();
    WidgetsBinding.instance.addObserver(this);
    checkNotificationPermission();

    // Initial load: sync remote right away if user is already populated
    if (_userId.isNotEmpty) {
      loadNotifications(syncRemote: true);
    }

    String lastUserId = UserController.instance.user.value.id;
    String lastUserStream = UserController.instance.user.value.stream;
    String lastUserStatus = _effectiveUserStatus;

    // Load local notifications and sync remote when user ID, stream, or status changes
    ever(UserController.instance.user, (u) {
      final nextStatus = NotificationRepository.effectiveUserStatus(
        rawStatus: u.status,
        isExpired: u.isExpired,
      );
      if (u.id.isNotEmpty &&
          (u.id != lastUserId ||
              u.stream != lastUserStream ||
              nextStatus != lastUserStatus)) {
        lastUserId = u.id;
        lastUserStream = u.stream;
        lastUserStatus = nextStatus;
        loadNotifications(syncRemote: true);
      }
    });
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    super.onClose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      checkNotificationPermission();
      if (_userId.isNotEmpty) {
        final now = DateTime.now();
        if (now.difference(_lastResumeSyncAt) > _resumeSyncCooldown) {
          _lastResumeSyncAt = now;
          loadNotifications(syncRemote: true);
        }
      }
    }
  }

  /// Checks whether notifications are allowed on this device.
  Future<void> checkNotificationPermission() async {
    final granted = await FcmService.instance.isPermissionGranted();
    isNotificationPermissionGranted.value = granted;
  }

  static const MethodChannel _settingsChannel =
      MethodChannel('com.abopia.matricmate/settings');

  /// Directly opens the device notification settings page for MatricMate.
  Future<void> openNotificationSettings() async {
    try {
      if (Platform.isAndroid) {
        await _settingsChannel.invokeMethod('openNotificationSettings');
        return;
      }
      if (Platform.isIOS) {
        await launchUrl(Uri.parse('app-settings:'));
        return;
      }
    } catch (_) {}
  }

  /// Prompts user to activate notifications, redirecting directly to device settings if blocked.
  Future<void> promptEnableNotifications(BuildContext context) async {
    await FcmService.instance.requestPermissionIfNeeded(force: true);
    await checkNotificationPermission();
    if (isNotificationPermissionGranted.value) {
      ToastHelper.success('Notifications enabled successfully');
      return;
    }
    // Redirect directly to the device notification settings screen instead of showing a dialog box
    await openNotificationSettings();
  }

  /// Loads notifications from local SQLite and optionally syncs from remote.
  Future<void> loadNotifications({bool syncRemote = false}) async {
    // Wait up to 3 s for userId to be populated if called too early.
    if (_userId.isEmpty) {
      debugPrint('[Notifications] userId empty — waiting for user to load...');
      for (int i = 0; i < 30; i++) {
        await Future.delayed(const Duration(milliseconds: 100));
        if (_userId.isNotEmpty) break;
      }
    }

    if (_userId.isEmpty) {
      debugPrint(
        '[Notifications] userId still empty after wait — aborting load',
      );
      return;
    }

    final epoch = ++_syncEpoch;

    try {
      isLoading.value = true;
      debugPrint(
        '[Notifications] loadNotifications userId=$_userId syncRemote=$syncRemote',
      );

      if (syncRemote && !_isSyncing) {
        _isSyncing = true;
        try {
          final currentUser = UserController.instance.user.value;
          await _repo.syncFromRemote(
            _userId,
            _userStream,
            userStatus: currentUser.status,
            isExpired: currentUser.isExpired,
            signupAt: currentUser.createdAt,
          );
        } catch (e) {
          debugPrint('[Notifications] syncFromRemote failed: $e');
        } finally {
          _isSyncing = false;
        }
      }

      // Check if deleteAll() or another action invalidated this load
      if (epoch != _syncEpoch) return;

      final localList = await _repo.getLocal(
        _userId,
        effectiveStatus: _effectiveUserStatus,
      );
      if (epoch != _syncEpoch) return;

      notifications.assignAll(localList);
      _recalcUnread();
      debugPrint(
        '[Notifications] loaded ${notifications.length} notifications, ${unreadCount.value} unread',
      );
    } catch (e) {
      if (epoch == _syncEpoch) {
        AppExceptionHandler.handleResponse(e);
      }
    } finally {
      if (epoch == _syncEpoch) {
        isLoading.value = false;
      }
    }
  }

  Future<void> markRead(int id) async {
    // Optimistic: update in-memory list immediately.
    final idx = notifications.indexWhere((n) => n.id == id);
    if (idx != -1 && !notifications[idx].isRead) {
      notifications[idx] = notifications[idx].copyWith(isRead: true);
      notifications.refresh();
      _recalcUnread();
    }
    await _repo.markRead(id);
  }

  Future<void> markAllRead() async {
    if (_userId.isEmpty) return;
    // Optimistic: mark everything read in memory.
    for (int i = 0; i < notifications.length; i++) {
      if (!notifications[i].isRead) {
        notifications[i] = notifications[i].copyWith(isRead: true);
      }
    }
    notifications.refresh();
    _recalcUnread();
    await _repo.markAllRead(_userId);
  }

  /// Pull-to-refresh: Syncs from remote and automatically marks all as read.
  Future<void> refreshAndMarkAllRead() async {
    await loadNotifications(syncRemote: true);
    await markAllRead();
  }

  Future<void> insertFromPush(AppNotification n) async {
    await _repo.insertLocal(n);
    await loadNotifications();
  }

  // ── Optimistic single-delete with undo ──────────────────────────────

  /// Optimistically deletes a single notification with undo capability.
  Future<void> deleteOne(int id) async {
    final index = notifications.indexWhere((n) => n.id == id);
    if (index == -1) return;

    // Snapshot for undo.
    _lastDeletedOne = notifications[index];
    _lastDeletedOneIndex = index;

    // Remove from in-memory list immediately.
    notifications.removeAt(index);
    _recalcUnread();

    // Persist deletion and dismissal atomically.
    await _repo.deleteNotification(_userId, _lastDeletedOne!);
  }

  /// Restores the last single-deleted notification (called from "Undo" SnackBar).
  Future<void> undoDeleteOne() async {
    final item = _lastDeletedOne;
    final index = _lastDeletedOneIndex;
    if (item == null || index == null) return;

    // Re-insert locally and remove from notification_dismissals.
    await _repo.restoreNotifications(_userId, [item]);

    // Restore to in-memory list at the original position.
    final clampedIndex = index.clamp(0, notifications.length);
    notifications.insert(clampedIndex, item);
    _recalcUnread();

    _lastDeletedOne = null;
    _lastDeletedOneIndex = null;
  }

  // ── Optimistic bulk-delete with undo ────────────────────────────────

  /// Optimistically deletes all notifications with undo capability.
  Future<void> deleteAll() async {
    if (_userId.isEmpty) return;

    // Immediately cancel any in-flight background sync or load from repopulating
    _syncEpoch++;

    // Snapshot for undo.
    _lastDeletedAll = notifications.toList();

    // Clear in-memory list and reset badge immediately.
    notifications.clear();
    unreadCount.value = 0;
    selectedIds.clear();

    // Persist deletion and dismissals in local SQLite atomically + server sync.
    await _repo.deleteAllNotifications(_userId, _lastDeletedAll!);
  }

  /// Restores all deleted notifications (called from "Undo" SnackBar).
  Future<void> undoDeleteAll() async {
    final items = _lastDeletedAll;
    if (items == null || items.isEmpty) return;

    await _repo.restoreNotifications(_userId, items);

    notifications.assignAll(items);
    _recalcUnread();

    _lastDeletedAll = null;
  }

  // ── Multi-selection actions ─────────────────────────────────────────

  void toggleSelection(int id) {
    if (selectedIds.contains(id)) {
      selectedIds.remove(id);
    } else {
      selectedIds.add(id);
    }
  }

  void selectAll() {
    selectedIds.assignAll(filteredNotifications.map((n) => n.id));
  }

  void clearSelection() {
    selectedIds.clear();
  }

  Future<void> markSelectedAsRead() async {
    if (selectedIds.isEmpty) return;

    final targetIds = selectedIds.toSet();
    for (int i = 0; i < notifications.length; i++) {
      if (targetIds.contains(notifications[i].id) && !notifications[i].isRead) {
        notifications[i] = notifications[i].copyWith(isRead: true);
      }
    }
    notifications.refresh();
    _recalcUnread();
    clearSelection();

    // Persist to server & local DB
    for (final id in targetIds) {
      await _repo.markRead(id);
    }
  }

  /// Optimistically deletes all currently selected notifications with undo.
  Future<void> deleteSelected() async {
    if (selectedIds.isEmpty) return;

    _syncEpoch++;
    final targetIds = selectedIds.toSet();
    _lastDeletedSelected = notifications.where((n) => targetIds.contains(n.id)).toList();
    _lastDeletedSelectedIndexes = {
      for (int i = 0; i < notifications.length; i++)
        if (targetIds.contains(notifications[i].id)) notifications[i].id: i,
    };

    // Remove from in-memory list immediately
    notifications.removeWhere((n) => targetIds.contains(n.id));
    _recalcUnread();
    clearSelection();

    // Persist deletion and dismissals atomically in local SQLite + server sync
    await _repo.deleteNotifications(_userId, _lastDeletedSelected!);
  }

  /// Restores multi-selected deleted notifications (called from "Undo" SnackBar).
  Future<void> undoDeleteSelected() async {
    final items = _lastDeletedSelected;
    final indexes = _lastDeletedSelectedIndexes;
    if (items == null || items.isEmpty) return;

    await _repo.restoreNotifications(_userId, items);

    for (final item in items) {
      final originalIndex = indexes?[item.id] ?? notifications.length;
      final clampedIndex = originalIndex.clamp(0, notifications.length);
      notifications.insert(clampedIndex, item);
    }

    _recalcUnread();
    _lastDeletedSelected = null;
    _lastDeletedSelectedIndexes = null;
  }

  /// Recalculates unread count from the in-memory list.
  void _recalcUnread() {
    unreadCount.value = notifications.where((n) => !n.isRead).length;
  }

  /// Diagnostic query directly from Supabase for debugging.
  Future<void> diagnose() async {
    debugPrint('══════════════ [Notifications Diagnose] ══════════════');
    debugPrint('userId  = $_userId');
    debugPrint('stream  = $_userStream');

    if (_userId.isEmpty) {
      debugPrint('ERROR: userId is empty — user not loaded yet');
      debugPrint('══════════════════════════════════════════════════════');
      return;
    }

    try {
      final client = Supabase.instance.client;

      // 1. All rows in notifications table (no filter — see everything)
      final all = await client
          .from('notifications')
          .select('id, user_id, title, type, created_at')
          .order('created_at', ascending: false)
          .limit(20);

      debugPrint('Total rows in notifications (limit 20): ${all.length}');
      for (final r in all) {
        debugPrint(
          '  id=${r['id']} user_id=${r['user_id']} '
          'title=${r['title']} type=${r['type']}',
        );
      }

      // 2. Rows for this user specifically
      final personal = await client
          .from('notifications')
          .select('id, title, type')
          .eq('user_id', _userId);
      debugPrint('Personal rows (user_id=$_userId): ${personal.length}');

      // 3. Broadcast rows
      final broadcast = await client
          .from('notifications')
          .select('id, title, type, target_stream, target_status')
          .isFilter('user_id', null);
      debugPrint('Broadcast rows (user_id IS NULL): ${broadcast.length}');

      // 4. Local SQLite count
      final local = await _repo.getLocal(
        _userId,
        effectiveStatus: _effectiveUserStatus,
      );
      debugPrint('Local SQLite rows for this user: ${local.length}');
    } catch (e, st) {
      debugPrint('ERROR during diagnose: $e\n$st');
    }

    debugPrint('══════════════════════════════════════════════════════');
  }
}
