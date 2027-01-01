import 'package:flutter_test/flutter_test.dart';
import 'package:matricmate/data/repositories/notifications/notification_repository.dart';
import 'package:matricmate/features/notifications/models/notification_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Status-Targeted Notification Filtering (Student App)', () {
    test('effectiveUserStatus treats active+unexpired as active, expired active as inactive, and pending as pending', () {
      expect(
        NotificationRepository.effectiveUserStatus(rawStatus: 'active', isExpired: false),
        equals('active'),
      );
      expect(
        NotificationRepository.effectiveUserStatus(rawStatus: 'active', isExpired: true),
        equals('inactive'),
      );
      expect(
        NotificationRepository.effectiveUserStatus(rawStatus: 'inactive', isExpired: false),
        equals('inactive'),
      );
      expect(
        NotificationRepository.effectiveUserStatus(rawStatus: 'pending', isExpired: false),
        equals('pending'),
      );
    });

    test('matchesAudience blocks inactive-only notifications from active and pending users', () {
      final inactiveColRow = {
        'id': 1,
        'user_id': null,
        'target_stream': null,
        'target_status': 'inactive',
        'title': 'Subscribe now',
        'body': 'Unlock premium access',
        'type': 'announcement',
        'payload': <String, dynamic>{},
      };

      expect(
        NotificationRepository.matchesAudience(
          row: inactiveColRow,
          userId: 'u-inactive',
          userStream: 'natural',
          effectiveStatus: 'inactive',
        ),
        isTrue,
      );
      expect(
        NotificationRepository.matchesAudience(
          row: inactiveColRow,
          userId: 'u-active',
          userStream: 'natural',
          effectiveStatus: 'active',
        ),
        isFalse,
      );
      expect(
        NotificationRepository.matchesAudience(
          row: inactiveColRow,
          userId: 'u-pending',
          userStream: 'natural',
          effectiveStatus: 'pending',
        ),
        isFalse,
      );

      // Also verifies payload['target_status'] fallback when target_status column isn't populated
      final inactivePayloadRow = {
        'id': 2,
        'user_id': null,
        'target_stream': null,
        'title': 'Subscribe now',
        'body': 'Unlock premium access',
        'type': 'announcement',
        'payload': {'target_status': 'inactive'},
      };

      expect(
        NotificationRepository.matchesAudience(
          row: inactivePayloadRow,
          userId: 'u-active',
          userStream: 'social',
          effectiveStatus: 'active',
        ),
        isFalse,
      );
      expect(
        NotificationRepository.matchesAudience(
          row: inactivePayloadRow,
          userId: 'u-inactive',
          userStream: 'social',
          effectiveStatus: 'inactive',
        ),
        isTrue,
      );
    });

    test('matchesAudience allows global broadcasts for all statuses and respects stream + personal user_id', () {
      final globalRow = {
        'id': 3,
        'user_id': null,
        'target_stream': null,
        'target_status': null,
        'payload': <String, dynamic>{},
      };
      expect(
        NotificationRepository.matchesAudience(
          row: globalRow,
          userId: 'u1',
          userStream: 'natural',
          effectiveStatus: 'active',
        ),
        isTrue,
      );
      expect(
        NotificationRepository.matchesAudience(
          row: globalRow,
          userId: 'u2',
          userStream: 'social',
          effectiveStatus: 'inactive',
        ),
        isTrue,
      );

      final personalRow = {
        'id': 4,
        'user_id': 'u1',
        'target_stream': null,
        'target_status': null,
      };
      expect(
        NotificationRepository.matchesAudience(
          row: personalRow,
          userId: 'u1',
          userStream: 'natural',
          effectiveStatus: 'active',
        ),
        isTrue,
      );
      expect(
        NotificationRepository.matchesAudience(
          row: personalRow,
          userId: 'u2',
          userStream: 'natural',
          effectiveStatus: 'active',
        ),
        isFalse,
      );
    });

    test('AppNotification preserves targetStatus across fromMap and toMap', () {
      final notif = AppNotification.fromMap({
        'id': 55,
        'user_id': 'u-1',
        'title': 'Offer',
        'body': 'Inactive offer',
        'type': 'announcement',
        'payload': {'target_status': 'INACTIVE'},
        'is_read': 0,
        'created_at': '2026-12-08T09:00:00.000Z',
      });

      expect(notif.targetStatus, equals('inactive'));
      expect(notif.toMap()['target_status'], equals('inactive'));
      expect(notif.copyWith(isRead: true).targetStatus, equals('inactive'));
    });

    test('matchesAudience blocks future scheduled_at notifications and allows due ones', () {
      final now = DateTime.utc(2027, 1, 2, 10, 0);

      final futureScheduled = {
        'id': 60,
        'user_id': null,
        'target_stream': null,
        'target_status': null,
        'scheduled_at': '2027-01-02T12:00:00Z',
        'payload': <String, dynamic>{},
      };
      expect(
        NotificationRepository.matchesAudience(
          row: futureScheduled,
          userId: 'u1',
          userStream: 'natural',
          effectiveStatus: 'active',
          now: now,
        ),
        isFalse,
      );

      final futurePayloadOnly = {
        'id': 61,
        'user_id': null,
        'target_stream': null,
        'target_status': null,
        'payload': {'scheduled_at': '2027-01-02T10:30:00Z'},
      };
      expect(
        NotificationRepository.matchesAudience(
          row: futurePayloadOnly,
          userId: 'u1',
          userStream: 'natural',
          effectiveStatus: 'inactive',
          now: now,
        ),
        isFalse,
      );

      final dueScheduled = {
        'id': 62,
        'user_id': null,
        'target_stream': null,
        'target_status': null,
        'scheduled_at': '2027-01-02T09:59:00Z',
        'payload': <String, dynamic>{},
      };
      expect(
        NotificationRepository.matchesAudience(
          row: dueScheduled,
          userId: 'u1',
          userStream: 'natural',
          effectiveStatus: 'active',
          now: now,
        ),
        isTrue,
      );
    });

    test(
        'background isolate shouldDisplayBackgroundPush honors cached status and offline logout state',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      // 1. Fresh install before auth hydration -> non-closed pushes allowed
      expect(
        await NotificationRepository.shouldDisplayBackgroundPush(
          data: {'type': 'announcement', 'target_status': 'inactive'},
          prefsOverride: prefs,
        ),
        isTrue,
      );
      expect(
        await NotificationRepository.shouldDisplayBackgroundPush(
          data: {'type': 'challenge_closed'},
          prefsOverride: prefs,
        ),
        isFalse,
      );

      // 2. Signed in as active user -> suppresses inactive-only pushes & other user's personal pushes
      await NotificationRepository.persistCachedAuthStatusForBackground(
        userId: 'u-active',
        rawStatus: 'active',
        prefsOverride: prefs,
      );
      expect(
        await NotificationRepository.shouldDisplayBackgroundPush(
          data: {'type': 'announcement', 'target_status': 'inactive'},
          prefsOverride: prefs,
        ),
        isFalse,
      );
      expect(
        await NotificationRepository.shouldDisplayBackgroundPush(
          data: {'type': 'announcement', 'target_status': 'active'},
          prefsOverride: prefs,
        ),
        isTrue,
      );
      expect(
        await NotificationRepository.shouldDisplayBackgroundPush(
          data: {'type': 'payment', 'user_id': 'u-other'},
          prefsOverride: prefs,
        ),
        isFalse,
      );

      // 3. Expired active user -> effective status becomes inactive
      await NotificationRepository.persistCachedAuthStatusForBackground(
        userId: 'u-expired',
        rawStatus: 'active',
        isExpired: true,
        prefsOverride: prefs,
      );
      expect(
        await NotificationRepository.shouldDisplayBackgroundPush(
          data: {'type': 'announcement', 'target_status': 'inactive'},
          prefsOverride: prefs,
        ),
        isTrue,
      );
      expect(
        await NotificationRepository.shouldDisplayBackgroundPush(
          data: {'type': 'announcement', 'target_status': 'active'},
          prefsOverride: prefs,
        ),
        isFalse,
      );

      // 4. Signed out offline -> suppresses status & user-targeted pushes while allowing global broadcasts
      await NotificationRepository.clearCachedAuthStatusForBackground(
        prefsOverride: prefs,
      );
      expect(
        await NotificationRepository.shouldDisplayBackgroundPush(
          data: {'type': 'announcement', 'target_status': 'inactive'},
          prefsOverride: prefs,
        ),
        isFalse,
      );
      expect(
        await NotificationRepository.shouldDisplayBackgroundPush(
          data: {'type': 'payment', 'user_id': 'u-expired'},
          prefsOverride: prefs,
        ),
        isFalse,
      );
      expect(
        await NotificationRepository.shouldDisplayBackgroundPush(
          data: {'type': 'announcement'},
          prefsOverride: prefs,
        ),
        isTrue,
      );
    });
  });
}
