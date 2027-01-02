import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:matricmate/data/services/payment_config_service.dart';
import 'package:matricmate/features/authentication/models/user_model.dart';
import 'package:matricmate/features/exam/controllers/premium_controller.dart';
import 'package:matricmate/features/exam/screens/premium/contact_admin.dart';
import 'package:matricmate/features/exam/screens/premium/payment.dart';
import 'package:matricmate/features/exam/screens/premium/payment_verify.dart';
import 'package:matricmate/features/exam/screens/premium/premium.dart';
import 'package:matricmate/features/exam/screens/premium/widgets/already_premium_view.dart';
import 'package:matricmate/features/notifications/models/notification_model.dart';
import 'package:matricmate/features/notifications/screens/notification_detail_screen.dart';
import 'package:matricmate/features/notifications/services/notification_link_parser.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/routes/app_routes.dart';
import 'package:matricmate/routes/routes.dart';
import 'package:matricmate/utils/helpers/test_access_helper.dart';

class _FakeUserController extends GetxController implements UserController {
  @override
  final Rx<UserModel> user = UserModel.empty().obs;

  @override
  final RxBool isAdmin = false.obs;

  @override
  final RxBool isCheckingPayment = false.obs;

  @override
  final RxBool userFetching = false.obs;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePremiumController extends GetxController implements PremiumController {
  @override
  final RxBool hasPendingReceipt = false.obs;

  @override
  final RxBool isUploading = false.obs;

  final RxBool exceededUploadLimitObs = false.obs;

  @override
  bool get exceededUploadLimit => exceededUploadLimitObs.value;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

UserModel _userWithStatus(
  String status, {
  DateTime? expiresAt,
}) {
  return UserModel(
    id: 'user-guard-1',
    firstName: 'Hana',
    lastName: 'Bekele',
    email: 'hana@example.com',
    stream: 'natural',
    status: status,
    subscriptionExpiresAt: expiresAt,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeUserController fakeUserCtrl;

  setUp(() {
    Get.reset();
    Get.testMode = true;
    fakeUserCtrl =
        Get.put<UserController>(_FakeUserController()) as _FakeUserController;
  });

  tearDown(() {
    Get.reset();
  });

  group('TestAccessHelper premium & pending state resolution', () {
    test('identifies active, admin, pending, and expired users accurately', () {
      fakeUserCtrl.user.value = _userWithStatus(
        'active',
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );
      expect(TestAccessHelper.isCurrentUserPremium, isTrue);
      expect(TestAccessHelper.isCurrentUserPending, isFalse);

      // Expired active subscription should still allow renewal paths.
      fakeUserCtrl.user.value = _userWithStatus(
        'active',
        expiresAt: DateTime.now().subtract(const Duration(days: 1)),
      );
      expect(TestAccessHelper.isCurrentUserPremium, isFalse);
      expect(TestAccessHelper.isCurrentUserPending, isFalse);

      // Pending user is not premium and must route to verification.
      fakeUserCtrl.user.value = _userWithStatus('pending');
      expect(TestAccessHelper.isCurrentUserPremium, isFalse);
      expect(TestAccessHelper.isCurrentUserPending, isTrue);

      // Admin bypasses premium restrictions even with inactive user row.
      fakeUserCtrl.user.value = _userWithStatus('inactive');
      fakeUserCtrl.isAdmin.value = true;
      expect(TestAccessHelper.isCurrentUserPremium, isTrue);
    });
  });

  group('AppRoutes _PremiumRouteMiddleware guards', () {
    final guardedRoutes = [
      Routes.premium,
      Routes.payment,
      Routes.contactAdmin,
    ];

    test('redirects active and admin users away from payment routes', () {
      fakeUserCtrl.user.value = _userWithStatus(
        'active',
        expiresAt: DateTime.now().add(const Duration(days: 15)),
      );

      for (final routeName in [...guardedRoutes, Routes.paymentVerification]) {
        final page = AppRoutes.pages.firstWhere((p) => p.name == routeName);
        final redirect = page.middlewares!.first.redirect(routeName);
        expect(
          redirect?.name,
          Routes.navigationMenu,
          reason: '$routeName should redirect active user to navigationMenu',
        );
      }

      fakeUserCtrl.user.value = _userWithStatus('inactive');
      fakeUserCtrl.isAdmin.value = true;

      for (final routeName in [...guardedRoutes, Routes.paymentVerification]) {
        final page = AppRoutes.pages.firstWhere((p) => p.name == routeName);
        final redirect = page.middlewares!.first.redirect(routeName);
        expect(redirect?.name, Routes.navigationMenu);
      }
    });

    test('redirects pending users from upload routes to verification, but allows verification itself', () {
      fakeUserCtrl.user.value = _userWithStatus('pending');

      for (final routeName in guardedRoutes) {
        final page = AppRoutes.pages.firstWhere((p) => p.name == routeName);
        final redirect = page.middlewares!.first.redirect(routeName);
        expect(
          redirect?.name,
          Routes.paymentVerification,
          reason: '$routeName should redirect pending user to verification',
        );
      }

      final verifyPage = AppRoutes.pages
          .firstWhere((p) => p.name == Routes.paymentVerification);
      expect(
        verifyPage.middlewares!.first.redirect(Routes.paymentVerification),
        isNull,
      );
    });

    test('allows inactive and expired users onto payment routes for upgrade/renewal', () {
      for (final user in [
        _userWithStatus('inactive'),
        _userWithStatus(
          'active',
          expiresAt: DateTime.now().subtract(const Duration(days: 2)),
        ),
      ]) {
        fakeUserCtrl.user.value = user;
        for (final routeName in guardedRoutes) {
          final page = AppRoutes.pages.firstWhere((p) => p.name == routeName);
          expect(page.middlewares!.first.redirect(routeName), isNull);
        }
      }
    });
  });

  group('NotificationLinkParser & TestAccessHelper navigation guards', () {
    Widget buildTestApp() {
      return GetMaterialApp(
        initialRoute: '/',
        getPages: [
          GetPage(name: '/', page: () => const Scaffold(body: Text('Home'))),
          GetPage(
            name: Routes.navigationMenu,
            page: () => const Scaffold(body: Text('NavMenu')),
          ),
          GetPage(
            name: Routes.premium,
            page: () => const Scaffold(body: Text('BuyPremiumScreen')),
          ),
          GetPage(
            name: Routes.payment,
            page: () => const Scaffold(body: Text('PaymentUploadScreen')),
          ),
          GetPage(
            name: Routes.paymentVerification,
            page: () => const Scaffold(body: Text('VerifyScreen')),
          ),
          GetPage(
            name: Routes.contactAdmin,
            page: () => const Scaffold(body: Text('ContactAdminRoute')),
          ),
        ],
      );
    }

    testWidgets('blocks /activate-now and all premium routes when user is active',
        (tester) async {
      fakeUserCtrl.user.value = _userWithStatus(
        'active',
        expiresAt: DateTime.now().add(const Duration(days: 60)),
      );

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      for (final link in [
        '/activate-now',
        '/premium',
        '/payment',
        '/payment-verification',
        '/contact-admin',
      ]) {
        await NotificationLinkParser.launchLink(link);
        await tester.pumpAndSettle();
        expect(Get.currentRoute, '/', reason: '$link must stay blocked');
        expect(find.text('BuyPremiumScreen'), findsNothing);
        expect(find.text('VerifyScreen'), findsNothing);
      }

      expect(TestAccessHelper.openPremiumRoute(), isFalse);
      await tester.pumpAndSettle();
      expect(Get.currentRoute, '/');
    });

    testWidgets('redirects /activate-now to payment verification when user is pending',
        (tester) async {
      fakeUserCtrl.user.value = _userWithStatus('pending');

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      await NotificationLinkParser.launchLink('/activate-now');
      await tester.pumpAndSettle();

      expect(Get.currentRoute, Routes.paymentVerification);
      expect(find.text('VerifyScreen'), findsOneWidget);
    });

    testWidgets('allows /activate-now when subscription is expired',
        (tester) async {
      fakeUserCtrl.user.value = _userWithStatus(
        'active',
        expiresAt: DateTime.now().subtract(const Duration(days: 3)),
      );

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      await NotificationLinkParser.launchLink('/activate-now');
      await tester.pumpAndSettle();

      expect(Get.currentRoute, Routes.premium);
      expect(find.text('BuyPremiumScreen'), findsOneWidget);
    });

    testWidgets('blocks TestAccessHelper.openPremiumRoute with custom route for active user',
        (tester) async {
      fakeUserCtrl.user.value = _userWithStatus(
        'active',
        expiresAt: DateTime.now().add(const Duration(days: 10)),
      );

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      final opened = TestAccessHelper.openPremiumRoute(
        user: fakeUserCtrl.user.value,
        route: Routes.payment,
        arguments: const PaymentConfig(
          key: 'telebirr',
          label: 'Telebirr',
          account: '0960586811',
          holder: 'Test',
          icon: Icons.phone_android,
        ),
      );
      await tester.pumpAndSettle();

      expect(opened, isFalse);
      expect(Get.currentRoute, '/');
      expect(find.text('PaymentUploadScreen'), findsNothing);
    });
  });

  group('Screen & Widget premium guards', () {
    testWidgets('NotificationDetailScreen hides Activate Now CTA once user becomes active',
        (tester) async {
      fakeUserCtrl.user.value = _userWithStatus('inactive');

      final notification = AppNotification(
        id: 1,
        userId: 'user-guard-1',
        title: 'Special Offer',
        body: 'Unlock full access [a href="/activate-now"]Activate Now[/a]',
        type: 'announcement',
        payload: {'action_url': '/activate-now', 'action_label': 'Activate Now'},
        isRead: false,
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        GetMaterialApp(
          home: NotificationDetailScreen(notification: notification),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Activate Now'), findsOneWidget);

      // Simulate student becoming active while notification is still cached/open.
      fakeUserCtrl.user.value = _userWithStatus(
        'active',
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Activate Now'), findsNothing);

      // Expired user keeps renewal button visible.
      fakeUserCtrl.user.value = _userWithStatus(
        'active',
        expiresAt: DateTime.now().subtract(const Duration(days: 1)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Activate Now'), findsOneWidget);
    });

    testWidgets('ContactAdminScreen renders AlreadyPremiumView for active user',
        (tester) async {
      fakeUserCtrl.user.value = _userWithStatus(
        'active',
        expiresAt: DateTime.now().add(const Duration(days: 20)),
      );

      await tester.pumpWidget(
        const GetMaterialApp(home: ContactAdminScreen()),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AlreadyPremiumView), findsOneWidget);
      expect(find.text('You Already Have Premium'), findsOneWidget);
      expect(find.text('Back to App'), findsOneWidget);
    });

    testWidgets('PremiumScreen, PaymentScreen, and PaymentVerificationScreen show AlreadyPremiumView for active user',
        (tester) async {
      Get.put<PremiumController>(_FakePremiumController());
      fakeUserCtrl.user.value = _userWithStatus(
        'active',
        expiresAt: DateTime.now().add(const Duration(days: 20)),
      );

      const samplePayment = PaymentConfig(
        key: 'telebirr',
        label: 'Telebirr',
        account: '0960586811',
        holder: 'Abrham Teramed',
        icon: Icons.phone_android,
      );

      for (final screen in <Widget>[
        const PremiumScreen(),
        const PaymentScreen(payment: samplePayment),
        const PaymentVerificationScreen(),
      ]) {
        await tester.pumpWidget(GetMaterialApp(home: screen));
        await tester.pumpAndSettle();
        expect(find.byType(AlreadyPremiumView), findsOneWidget);
        expect(find.text('You Already Have Premium'), findsOneWidget);
      }
    });

    testWidgets('PremiumScreen and PaymentScreen force PaymentVerificationScreen when hasPendingReceipt is true',
        (tester) async {
      final fakePremCtrl =
          Get.put<PremiumController>(_FakePremiumController())
              as _FakePremiumController;
      // Even if local user record temporarily reads inactive, hasPendingReceipt blocks re-upload.
      fakeUserCtrl.user.value = _userWithStatus('inactive');
      fakePremCtrl.hasPendingReceipt.value = true;

      const samplePayment = PaymentConfig(
        key: 'telebirr',
        label: 'Telebirr',
        account: '0960586811',
        holder: 'Abrham Teramed',
        icon: Icons.phone_android,
      );

      await tester.pumpWidget(const GetMaterialApp(home: PremiumScreen()));
      await tester.pumpAndSettle();
      expect(find.byType(PaymentVerificationScreen), findsOneWidget);

      await tester.pumpWidget(
        const GetMaterialApp(home: PaymentScreen(payment: samplePayment)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PaymentVerificationScreen), findsOneWidget);
    });
  });
}
