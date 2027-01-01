import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:matricmate/data/database/database_service.dart';
import 'package:matricmate/features/notifications/models/notification_model.dart';
import 'package:matricmate/utils/constants/app_timeouts.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/network_manager/network_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Handles notification sync between Supabase and local SQLite with per-user read tracking.
class NotificationRepository {
  NotificationRepository({DatabaseService? databaseService})
    : _db = databaseService ?? DatabaseService.instance;

  final DatabaseService _db;
  final SupabaseClient _supabase = Supabase.instance.client;

  String? get _currentUid => _supabase.auth.currentUser?.id;

  static const String _bgNotifUserIdKey = 'bg_notif_user_id';
  static const String _bgNotifEffStatusKey = 'bg_notif_eff_status';

  /// Normalizes a student's effective subscription status ('active' | 'pending' | 'inactive').
  /// Expired 'active' accounts are treated as 'inactive'.
  static String effectiveUserStatus({
    required String rawStatus,
    bool isExpired = false,
  }) {
    final norm = rawStatus.trim().toLowerCase();
    if (norm == 'active' && !isExpired) return 'active';
    if (norm == 'pending') return 'pending';
    return 'inactive';
  }

  static Map<String, dynamic>? _extractPayloadMap(Map<String, dynamic> row) {
    final rawPayload = row['payload'];
    if (rawPayload is Map) {
      return Map<String, dynamic>.from(rawPayload);
    }
    if (rawPayload is String && rawPayload.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPayload);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    return null;
  }

  /// Extracts a normalized `target_status` ('inactive' | 'pending' | 'active')
  /// from either the top-level column or the JSON `payload` map/string.
  static String? extractTargetStatus(Map<String, dynamic> row) {
    String? raw = row['target_status']?.toString();
    if (raw == null || raw.trim().isEmpty) {
      raw = _extractPayloadMap(row)?['target_status']?.toString();
    }
    final clean = raw?.trim().toLowerCase() ?? '';
    if (clean.isEmpty || clean == 'all' || clean == 'both') return null;
    return clean;
  }

  /// Extracts `scheduled_at` (UTC) from either top-level `scheduled_at` or `payload`.
  static DateTime? extractScheduledAt(Map<String, dynamic> row) {
    String? raw = row['scheduled_at']?.toString();
    if (raw == null || raw.trim().isEmpty) {
      raw = _extractPayloadMap(row)?['scheduled_at']?.toString();
    }
    if (raw == null || raw.trim().isEmpty) return null;
    return DateTime.tryParse(raw.trim())?.toUtc();
  }

  /// Persists the current user's ID and normalized subscription status so
  /// Android's headless background FCM isolate can filter notifications offline-safely.
  static Future<void> persistCachedAuthStatusForBackground({
    required String userId,
    required String rawStatus,
    bool isExpired = false,
    SharedPreferences? prefsOverride,
  }) async {
    try {
      final prefs = prefsOverride ?? await SharedPreferences.getInstance();
      final eff = effectiveUserStatus(rawStatus: rawStatus, isExpired: isExpired);
      await prefs.setString(_bgNotifUserIdKey, userId.trim());
      await prefs.setString(_bgNotifEffStatusKey, eff);
    } catch (_) {}
  }

  /// Marks the device as explicitly signed out for headless background FCM checks.
  static Future<void> clearCachedAuthStatusForBackground({
    SharedPreferences? prefsOverride,
  }) async {
    try {
      final prefs = prefsOverride ?? await SharedPreferences.getInstance();
      await prefs.setString(_bgNotifUserIdKey, '');
      await prefs.remove(_bgNotifEffStatusKey);
    } catch (_) {}
  }

  /// Shared foreground/background filter checking `type`, `user_id`, and `target_status`.
  ///
  /// When [userId] is `''` (explicitly signed out), user- and status-targeted pushes
  /// are suppressed. When [userId] is `null` (state not yet cached), only explicit
  /// `challenge_closed` pushes are suppressed so upgraded installs don't miss alerts.
  static bool matchesPushTarget({
    required Map<String, dynamic> data,
    required String? userId,
    required String? effectiveStatus,
  }) {
    final type = data['type']?.toString().trim().toLowerCase() ?? '';
    if (type == 'challenge_closed') return false;

    final rawTargetUid = data['user_id']?.toString().trim() ?? '';
    if (rawTargetUid.isNotEmpty && userId != null) {
      if (userId.isEmpty || rawTargetUid != userId) return false;
    }

    final rawTargetStatus =
        data['target_status']?.toString().trim().toLowerCase() ?? '';
    if (rawTargetStatus.isNotEmpty &&
        rawTargetStatus != 'all' &&
        rawTargetStatus != 'both') {
      if (userId != null && userId.isEmpty) return false;
      final eff = effectiveStatus?.trim().toLowerCase() ?? '';
      if (eff.isNotEmpty && eff != rawTargetStatus) return false;
    }

    return true;
  }

  /// Background isolate helper that reads cached auth status and delegates to [matchesPushTarget].
  static Future<bool> shouldDisplayBackgroundPush({
    required Map<String, dynamic> data,
    SharedPreferences? prefsOverride,
  }) async {
    String? cachedUid;
    String? cachedStatus;
    try {
      final prefs = prefsOverride ?? await SharedPreferences.getInstance();
      if (prefs.containsKey(_bgNotifUserIdKey)) {
        cachedUid = prefs.getString(_bgNotifUserIdKey) ?? '';
        cachedStatus = prefs.getString(_bgNotifEffStatusKey);
      }
    } catch (_) {}

    return matchesPushTarget(
      data: data,
      userId: cachedUid,
      effectiveStatus: cachedStatus,
    );
  }

  /// Returns true when a remote/push notification applies to [userId],
  /// [userStream], and [effectiveStatus] and is not scheduled for the future.
  static bool matchesAudience({
    required Map<String, dynamic> row,
    required String userId,
    required String userStream,
    required String effectiveStatus,
    DateTime? now,
  }) {
    final scheduledAt = extractScheduledAt(row);
    if (scheduledAt != null &&
        scheduledAt.isAfter((now ?? DateTime.now()).toUtc())) {
      return false;
    }

    final rowUserId = row['user_id']?.toString().trim() ?? '';
    if (rowUserId.isNotEmpty) {
      return rowUserId == userId;
    }

    final ts = row['target_stream']?.toString().trim().toLowerCase() ?? '';
    if (ts.isNotEmpty && ts != 'all' && ts != 'both' && ts != 'common') {
      final us = userStream.trim().toLowerCase();
      if (us.isEmpty || ts != us) return false;
    }

    final targetStatus = extractTargetStatus(row);
    if (targetStatus != null) {
      final eff = effectiveStatus.trim().toLowerCase();
      if (eff.isEmpty || targetStatus != eff) return false;
    }

    return true;
  }

  /// Syncs notifications from Supabase to local SQLite, filtering by stream,
  /// subscription status, and signup date.
  Future<void> syncFromRemote(
    String userId,
    String userStream, {
    String userStatus = 'inactive',
    bool isExpired = false,
    DateTime? signupAt,
  }) async {
    final effStatus = effectiveUserStatus(
      rawStatus: userStatus,
      isExpired: isExpired,
    );

    final isOnline = await NetworkManager.instance.isConnected();
    if (!isOnline) {
      debugPrint('[Notifications] Device offline — skipping remote sync');
      return;
    }

    try {
      debugPrint(
        '[Notifications] syncFromRemote userId=$userId stream=$userStream status=$effStatus signupAt=$signupAt',
      );

      // Delta sync: If we already have notifications locally, only fetch notifications created
      // after the newest local one (with a 2-second safety buffer). Otherwise fall back to signup date.
      final db = await _db.database;
      DateTime? effectiveSince = signupAt;
      final latestLocalRows = await db.rawQuery(
        'SELECT created_at FROM notifications WHERE user_id = ? OR user_id = \'\' ORDER BY created_at DESC LIMIT 1',
        [userId],
      );
      if (latestLocalRows.isNotEmpty && latestLocalRows.first['created_at'] != null) {
        final parsed = DateTime.tryParse(latestLocalRows.first['created_at'].toString());
        if (parsed != null) {
          effectiveSince = parsed.subtract(const Duration(seconds: 2));
        }
      }

      final String? sinceIso = effectiveSince?.toUtc().toIso8601String();

      // 1. Fetch personal and broadcast notifications in ONE single consolidated query
      List<Map<String, dynamic>> rawRows;
      try {
        var query = _supabase
            .from('notifications')
            .select()
            .or('user_id.eq.$userId,user_id.is.null');

        if (sinceIso != null) {
          query = query.gte('created_at', sinceIso);
        }

        final response = await query
            .order('created_at', ascending: false)
            .limit(100)
            .timeout(AppTimeouts.sync);
        rawRows = List<Map<String, dynamic>>.from(response as List);
      } catch (e) {
        debugPrint('[Notifications] Combined query failed, falling back to parallel: $e');
        final results = await Future.wait([
          sinceIso != null
              ? _supabase
                  .from('notifications')
                  .select()
                  .eq('user_id', userId)
                  .gte('created_at', sinceIso)
                  .order('created_at', ascending: false)
                  .limit(100)
              : _supabase
                  .from('notifications')
                  .select()
                  .eq('user_id', userId)
                  .order('created_at', ascending: false)
                  .limit(100),
          sinceIso != null
              ? _supabase
                  .from('notifications')
                  .select()
                  .isFilter('user_id', null)
                  .gte('created_at', sinceIso)
                  .order('created_at', ascending: false)
                  .limit(100)
              : _supabase
                  .from('notifications')
                  .select()
                  .isFilter('user_id', null)
                  .order('created_at', ascending: false)
                  .limit(100),
        ]).timeout(AppTimeouts.sync);
        rawRows = [
          ...List<Map<String, dynamic>>.from(results[0] as List),
          ...List<Map<String, dynamic>>.from(results[1] as List),
        ];
      }

      // Filter broadcasts: keep personal rows, stream-matching, and status-matching rows
      final broadcastRows = rawRows.where((r) {
        return matchesAudience(
          row: r,
          userId: userId,
          userStream: userStream,
          effectiveStatus: effStatus,
        );
      }).toList();

      // Merge + deduplicate by id, sort newest first
      final seen = <dynamic>{};
      final rows = <Map<String, dynamic>>[];
      for (final r in broadcastRows) {
        if (seen.add(r['id'])) rows.add(r);
      }
      rows.sort((a, b) {
        final ta =
            DateTime.tryParse(a['created_at']?.toString() ?? '') ?? DateTime(0);
        final tb =
            DateTime.tryParse(b['created_at']?.toString() ?? '') ?? DateTime(0);
        return tb.compareTo(ta);
      });

      debugPrint(
        '[Notifications] fetched ${rows.length} notifications via single consolidated request',
      );

      // Load dismissed IDs from local SQLite
      final localDismissedRows = await db.query(
        'notification_dismissals',
        columns: ['notification_id'],
        where: 'user_id = ? OR user_id = \'\'',
        whereArgs: [userId],
      );
      final dismissedIds = <int>{
        for (final r in localDismissedRows)
          if (r['notification_id'] != null)
            (r['notification_id'] is int
                ? r['notification_id'] as int
                : int.tryParse(r['notification_id'].toString()) ?? -1),
      }..remove(-1);

      // Clean up any stale dismissed notifications lingering in local DB
      if (dismissedIds.isNotEmpty) {
        final placeholders = List.filled(dismissedIds.length, '?').join(',');
        await db.delete(
          'notifications',
          where: 'id IN ($placeholders)',
          whereArgs: dismissedIds.toList(),
        );
      }

      // Query which notifications are already marked read in local SQLite
      final existingLocalRows = await db.query(
        'notifications',
        columns: ['id', 'is_read'],
        where: 'user_id = ? OR user_id = \'\'',
        whereArgs: [userId],
      );
      final localReadIds = <int>{
        for (final r in existingLocalRows)
          if ((r['is_read'] as num?)?.toInt() == 1)
            (r['id'] is int
                ? r['id'] as int
                : int.tryParse(r['id'].toString()) ?? -1),
      }..remove(-1);

      // Clean up any stale status-targeted notifications when user's status changes
      // (e.g. inactive user upgrades to active -> remove inactive-only promos)
      await db.delete(
        'notifications',
        where:
            'target_status IS NOT NULL AND trim(target_status) != \'\' AND lower(target_status) != ?',
        whereArgs: [effStatus],
      );

      // Upsert into local SQLite — preserve local is_read status; skip dismissed rows entirely.
      int skipped = 0;
      final batch = db.batch();
      for (final row in rows) {
        final id =
            (row['id'] is int
                ? row['id'] as int
                : int.tryParse(row['id'].toString())) ??
            0;
        if (dismissedIds.contains(id)) {
          skipped++;
          continue;
        }
        final map = AppNotification.fromMap(row).toMap();
        map['user_id'] = userId; // ensure local rows always have userId
        // Preserves read state locally on this device; newly arrived remote notifications are unread (0)
        map['is_read'] = localReadIds.contains(id) ? 1 : 0;
        batch.insert(
          'notifications',
          map,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
      debugPrint(
        '[Notifications] upserted ${rows.length - skipped} rows to local DB'
        '${skipped > 0 ? " ($skipped dismissed — skipped)" : ""}',
      );
    } catch (e) {
      debugPrint('[Notifications] syncFromRemote failed: $e');
      throw AppExceptionHandler.handle(e);
    }
  }

  Future<List<AppNotification>> getLocal(
    String userId, {
    String? effectiveStatus,
    int limit = 100,
  }) async {
    final db = await _db.database;
    final rows = await db.query(
      'notifications',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'created_at DESC',
      limit: limit,
    );
    final parsed = rows.map((r) => AppNotification.fromMap(r)).toList();
    if (effectiveStatus == null || effectiveStatus.trim().isEmpty) {
      return parsed;
    }
    final eff = effectiveStatus.trim().toLowerCase();
    return parsed
        .where((n) => n.targetStatus == null || n.targetStatus == eff)
        .toList();
  }

  Future<int> getUnreadCount(String userId) async {
    final db = await _db.database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM notifications WHERE user_id = ? AND is_read = 0',
      [userId],
    );
    return result.first['cnt'] as int? ?? 0;
  }

  /// Marks a notification as read locally in SQLite.
  /// Zero network overhead — UI updates immediately (0ms).
  Future<void> markRead(int notificationId) async {
    final db = await _db.database;
    await db.update(
      'notifications',
      {'is_read': 1},
      where: 'id = ?',
      whereArgs: [notificationId],
    );
  }

  /// Marks all notifications as read for this user locally in SQLite.
  /// Zero network overhead — UI updates immediately (0ms).
  Future<void> markAllRead(String userId) async {
    final db = await _db.database;
    await db.update(
      'notifications',
      {'is_read': 1},
      where: 'user_id = ? OR user_id = \'\'',
      whereArgs: [userId],
    );
  }

  /// Inserts a notification locally for immediate UI update.
  Future<void> insertLocal(AppNotification n) async {
    final db = await _db.database;
    await db.insert(
      'notifications',
      n.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Atomic bulk delete and dismissal recording for [items].
  ///
  /// Local SQLite deletes rows and records dismissals immediately (<5ms).
  /// Personal notifications are cleaned up from Supabase via a single best-effort call.
  Future<void> deleteNotifications(
    String userId,
    List<AppNotification> items,
  ) async {
    final effectiveUid = userId.isNotEmpty ? userId : (_currentUid ?? '');
    final db = await _db.database;
    if (items.isEmpty || effectiveUid.isEmpty) return;

    final ids = items.map((e) => e.id).toList();

    // 1. Immediate local SQLite update in a single atomic transaction
    await db.transaction((txn) async {
      final placeholders = List.filled(ids.length, '?').join(',');
      await txn.delete(
        'notifications',
        where: 'id IN ($placeholders)',
        whereArgs: ids,
      );
      final now = DateTime.now().toIso8601String();
      for (final id in ids) {
        await txn.insert(
          'notification_dismissals',
          {
            'notification_id': id,
            'user_id': effectiveUid,
            'dismissed_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });

    // 2. Best-effort server cleanup: delete personal notifications owned by this user
    try {
      await _supabase
          .from('notifications')
          .delete()
          .inFilter('id', ids)
          .eq('user_id', effectiveUid)
          .timeout(AppTimeouts.bestEffort);
    } catch (_) {}
  }

  /// Deletes a single notification for [userId].
  Future<void> deleteNotification(String userId, AppNotification n) async {
    await deleteNotifications(userId, [n]);
  }

  /// Deletes/dismisses all notifications for [userId] thoroughly.
  Future<void> deleteAllNotifications(
    String userId,
    List<AppNotification> notifications,
  ) async {
    final effectiveUid = userId.isNotEmpty ? userId : (_currentUid ?? '');
    final db = await _db.database;

    // 1. Find all notification IDs currently in local SQLite (not just in-memory list)
    final localRows = await db.query(
      'notifications',
      columns: ['id'],
    );
    final allIds = <int>{
      for (final r in localRows)
        if (r['id'] is int)
          r['id'] as int
        else
          int.tryParse(r['id'].toString()) ?? 0,
      for (final n in notifications) n.id,
    }..remove(0);

    // 2. Wipe notifications table locally in SQLite
    await db.transaction((txn) async {
      await txn.delete('notifications');

      final now = DateTime.now().toIso8601String();
      for (final id in allIds) {
        await txn.insert(
          'notification_dismissals',
          {
            'notification_id': id,
            'user_id': effectiveUid,
            'dismissed_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });

    // 3. Best-effort server cleanup: delete personal notifications owned by this user
    if (effectiveUid.isNotEmpty && allIds.isNotEmpty) {
      try {
        await _supabase
            .from('notifications')
            .delete()
            .inFilter('id', allIds.toList())
            .eq('user_id', effectiveUid)
            .timeout(AppTimeouts.bestEffort);
      } catch (_) {}
    }
  }

  /// Restores previously deleted notifications on undo.
  Future<void> restoreNotifications(
    String userId,
    List<AppNotification> items,
  ) async {
    final effectiveUid = userId.isNotEmpty ? userId : (_currentUid ?? '');
    final db = await _db.database;
    if (items.isEmpty || effectiveUid.isEmpty) return;

    final ids = items.map((e) => e.id).toList();

    // Restore rows and remove dismissals locally in a single atomic transaction
    await db.transaction((txn) async {
      final placeholders = List.filled(ids.length, '?').join(',');
      await txn.delete(
        'notification_dismissals',
        where: 'notification_id IN ($placeholders) AND user_id = ?',
        whereArgs: [...ids, effectiveUid],
      );
      for (final item in items) {
        final map = item.toMap();
        map['user_id'] = effectiveUid;
        await txn.insert(
          'notifications',
          map,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<void> saveFcmToken(String userId, String token) async {
    try {
      await _supabase
          .from('users')
          .update({'fcm_token': token})
          .eq('id', userId)
          .timeout(AppTimeouts.bestEffort);
    } catch (_) {
      // Non-fatal — token refresh will retry on next app open.
    }
  }

  /// Clears FCM token on logout to prevent personal pushes to this device.
  Future<void> clearFcmToken(String userId) async {
    try {
      await _supabase
          .from('users')
          .update({'fcm_token': null})
          .eq('id', userId)
          .timeout(AppTimeouts.bestEffort);
    } catch (_) {}
  }
}
