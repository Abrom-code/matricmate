import 'package:flutter_test/flutter_test.dart';
import 'package:matricmate/features/authentication/models/user_model.dart';
import 'package:matricmate/utils/helpers/app_clock.dart';

void main() {
  tearDown(AppClock.reset);

  group('UserModel', () {
    final user = UserModel(
      id: 'user-1',
      firstName: 'Abel',
      lastName: 'Tesfaye',
      email: 'abel@example.com',
      stream: 'Natural',
      password: 'secret',
      status: 'active',
    );

    test('serializes the fields persisted locally and remotely', () {
      expect(user.toJson(), {
        'id': 'user-1',
        'first_name': 'Abel',
        'last_name': 'Tesfaye',
        'email': 'abel@example.com',
        'stream': 'Natural',
        'subscription_status': 'active',
      });
      expect(user.toMap()['id'], 'user-1');
      expect(user.toMap()['first_name'], 'Abel');
      expect(user.toMap()['subscription_status'], 'active');
    });

    test('uses safe defaults for missing remote fields', () {
      final restored = UserModel.fromJson({'id': 'user-1'});

      expect(restored.fullName, '');
      expect(restored.status, 'inactive');
      expect(restored.isInactive, isTrue);
    });

    test('copies only the supplied fields and exposes status helpers', () {
      final pending = user.copyWith(firstName: 'Sara', status: 'pending');

      expect(pending.fullName, 'Sara Tesfaye');
      expect(pending.email, 'abel@example.com');
      expect(pending.isPending, isTrue);
      expect(pending.isActive, isFalse);
    });

    test('correctly evaluates exceededUploadLimit threshold', () {
      final userZero = UserModel(
        id: 'u1',
        firstName: 'A',
        lastName: 'B',
        email: 'a@b.com',
        stream: 'natural',
        receiptUploadCount: 0,
      );
      expect(userZero.exceededUploadLimit, isFalse);

      final userOne = userZero.copyWith(receiptUploadCount: 1);
      expect(userOne.exceededUploadLimit, isFalse);

      final userTwo = userZero.copyWith(receiptUploadCount: 2);
      expect(userTwo.exceededUploadLimit, isTrue);

      final userThree = userZero.copyWith(receiptUploadCount: 3);
      expect(userThree.exceededUploadLimit, isTrue);

      final userFour = userZero.copyWith(receiptUploadCount: 4);
      expect(userFour.exceededUploadLimit, isTrue);
    });

    test('toJson excludes server-managed fields to prevent client overrides', () {
      final premiumUser = UserModel(
        id: 'u-prem',
        firstName: 'First',
        lastName: 'Last',
        email: 'prem@example.com',
        stream: 'social',
        status: 'active',
        receiptUploadCount: 2,
        subscriptionPlan: '1_year',
        subscriptionExpiresAt: DateTime.utc(2026, 12, 31),
      );

      final json = premiumUser.toJson();
      expect(json.containsKey('receipt_upload_count'), isFalse);
      expect(json.containsKey('subscription_plan'), isFalse);
      expect(json.containsKey('subscription_expires_at'), isFalse);
      expect(json['first_name'], 'First');
      expect(json['stream'], 'social');
    });

    test('parses subscription dates and plan from Supabase payload', () {
      final expiryDate = DateTime.now().add(const Duration(days: 30));
      final raw = {
        'id': 'u-sub',
        'first_name': 'Hana',
        'last_name': 'Bekele',
        'email': 'hana@example.com',
        'stream': 'natural',
        'subscription_status': 'active',
        'receipt_upload_count': 1,
        'subscription_plan': '1_month',
        'subscription_expires_at': expiryDate.toIso8601String(),
      };

      final parsed = UserModel.fromJson(raw);
      expect(parsed.subscriptionPlan, '1_month');
      expect(parsed.receiptUploadCount, 1);
      expect(parsed.subscriptionExpiresAt, isNotNull);
      expect(parsed.subscriptionExpiresAt!.year, expiryDate.year);
      expect(parsed.subscriptionExpiresAt!.month, expiryDate.month);
      expect(parsed.isActive, isTrue);
    });

    test('hydrates from Auth metadata consistently with split full_name fallback', () {
      final hydrated = UserModel.fromAuthMetadata(
        id: 'uid-123',
        email: 'khalid@example.com',
        metadata: {
          'full_name': 'Khalid Yimam Ali',
          'stream': 'Social',
        },
      );

      expect(hydrated.id, 'uid-123');
      expect(hydrated.firstName, 'Khalid');
      expect(hydrated.lastName, 'Yimam Ali');
      expect(hydrated.email, 'khalid@example.com');
      expect(hydrated.stream, 'social');
      expect(hydrated.status, 'inactive');
    });

    test('evaluates isActive and isExpired against calibrated AppClock', () {
      final realUtc = DateTime.now().toUtc();
      // Expiry is 2 hours ahead of real UTC
      final subUser = UserModel(
        id: 'u-clock',
        firstName: 'Test',
        lastName: 'User',
        email: 'test@example.com',
        stream: 'natural',
        status: 'active',
        subscriptionExpiresAt: realUtc.add(const Duration(hours: 2)),
      );

      // Simulate device clock 5 hours ahead of real UTC
      AppClock.calibrateFromServerUtc(
        realUtc,
        deviceUtcNow: realUtc.add(const Duration(hours: 5)),
      );
      expect(subUser.isActive, isTrue);
      expect(subUser.isExpired, isFalse);

      // Simulate server time having passed expiry
      AppClock.calibrateFromServerUtc(realUtc.add(const Duration(hours: 3)));
      expect(subUser.isActive, isFalse);
      expect(subUser.isExpired, isTrue);
    });
  });
}
