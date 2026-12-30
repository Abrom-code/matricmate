import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:matricmate/features/authentication/screens/welcome/auth_welcome.dart';
import 'package:matricmate/routes/app_routes.dart';

void main() {
  setUp(() {
    Get.testMode = true;
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets(
    'AuthWelcomeScreen offers both Create Account and Login choices',
    (tester) async {
      await tester.pumpWidget(
        GetMaterialApp(
          initialRoute: Routes.authWelcome,
          getPages: [
            GetPage(
              name: Routes.authWelcome,
              page: () => const AuthWelcomeScreen(),
            ),
            GetPage(
              name: Routes.signIn,
              page: () => const Scaffold(body: Text('Login Route')),
            ),
            GetPage(
              name: Routes.signup,
              page: () => const Scaffold(body: Text('Signup Route')),
            ),
          ],
        ),
      );

      expect(find.text('Welcome to MatricET'), findsOneWidget);
      expect(find.text('Create Account'), findsOneWidget);
      expect(find.text('Login to Existing Account'), findsOneWidget);
      expect(find.text('Contact Us'), findsOneWidget);

      await tester.tap(find.text('Login to Existing Account'));
      await tester.pumpAndSettle();

      expect(find.text('Login Route'), findsOneWidget);
    },
  );

  testWidgets(
    'AuthWelcomeScreen Create Account button navigates to Signup route',
    (tester) async {
      await tester.pumpWidget(
        GetMaterialApp(
          initialRoute: Routes.authWelcome,
          getPages: [
            GetPage(
              name: Routes.authWelcome,
              page: () => const AuthWelcomeScreen(),
            ),
            GetPage(
              name: Routes.signup,
              page: () => const Scaffold(body: Text('Signup Route')),
            ),
          ],
        ),
      );

      await tester.tap(find.text('Create Account'));
      await tester.pumpAndSettle();

      expect(find.text('Signup Route'), findsOneWidget);
    },
  );
}
