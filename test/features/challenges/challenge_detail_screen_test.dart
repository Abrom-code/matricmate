import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:matricmate/features/authentication/models/user_model.dart';
import 'package:matricmate/features/challenges/controllers/challenge_home_controller.dart';
import 'package:matricmate/features/challenges/models/challenge_model.dart';
import 'package:matricmate/features/challenges/screens/challenge_detail_screen.dart';
import 'package:matricmate/features/notifications/models/notification_model.dart';
import 'package:matricmate/features/notifications/screens/notification_detail_screen.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/routes/app_routes.dart';

class FakeUserController extends GetxController implements UserController {
  @override
  final Rx<UserModel> user = UserModel(
    id: 'u1',
    firstName: 'Abebe',
    lastName: 'Bikila',
    email: 'abebe@example.com',
    stream: 'natural',
    status: 'active',
  ).obs;

  @override
  final RxBool isAdmin = false.obs;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeChallengeHomeController extends GetxController
    implements ChallengeHomeController {
  @override
  final Rx<DateTime> now = DateTime.now().obs;

  @override
  final RxBool isOffline = false.obs;

  @override
  final RxMap<String, bool> isDownloading = <String, bool>{}.obs;

  @override
  final RxMap<String, bool> isOpeningReview = <String, bool>{}.obs;

  bool downloaded = false;
  bool attempted = false;

  @override
  LeaderboardChallengeModel? findChallengeById(String id) => null;

  @override
  bool canAccess(LeaderboardChallengeModel challenge) => true;

  @override
  bool isChallengeCompleted(LeaderboardChallengeModel challenge) => attempted;

  @override
  bool isAttemptedOrPracticed(String id, {String? setId}) => attempted;

  @override
  bool isDownloaded(String id, {String? setId}) => downloaded;

  @override
  bool isInProgress(String id) => false;

  @override
  int getParticipantCount(String challengeId) => 42;

  @override
  String getScoreText(String challengeId) => '18 / 20 correct';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() {
    Get.reset();
    Get.testMode = true;
    Get.put<UserController>(FakeUserController());
    Get.put<ChallengeHomeController>(FakeChallengeHomeController());
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets('ChallengeDetailScreen shows live challenge card and details',
      (tester) async {
    final now = DateTime.now();
    final live = LeaderboardChallengeModel(
      id: 'ch-live',
      setId: 'set-live',
      subjectId: 1,
      subjectName: 'Physics',
      audience: 'both',
      title: 'Live Mechanics Round',
      startsAt: now.subtract(const Duration(minutes: 30)),
      endsAt: now.add(const Duration(hours: 2)),
      durationSeconds: 2700,
      status: 'live',
      createdAt: now.subtract(const Duration(days: 1)),
      questionCount: 25,
    );

    await tester.pumpWidget(
      GetMaterialApp(
        home: ChallengeDetailScreen(
          challengeId: live.id,
          controllerOverride: ChallengeHomeController.instance,
          fetchChallengeOverride: (_) async => live,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Live'), findsOneWidget);
    expect(find.text('Live Mechanics Round'), findsOneWidget);
    expect(find.text('45 mins'), findsOneWidget);
    expect(find.text('Start challenge'), findsOneWidget);
    expect(find.text('Live Now'), findsNothing);
    expect(find.text('All Streams'), findsNothing);
  });

  testWidgets('ChallengeDetailScreen shows scheduled challenge clearly',
      (tester) async {
    final now = DateTime.now();
    final scheduled = LeaderboardChallengeModel(
      id: 'ch-sched',
      setId: 'set-sched',
      subjectId: 2,
      subjectName: 'Chemistry',
      audience: 'natural',
      title: 'Upcoming Organic Quiz',
      startsAt: now.add(const Duration(hours: 5)),
      endsAt: now.add(const Duration(hours: 12)),
      durationSeconds: 1800,
      status: 'scheduled',
      createdAt: now,
      questionCount: 20,
    );

    await tester.pumpWidget(
      GetMaterialApp(
        home: ChallengeDetailScreen(
          challengeId: scheduled.id,
          controllerOverride: ChallengeHomeController.instance,
          fetchChallengeOverride: (_) async => scheduled,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Scheduled'), findsOneWidget);
    expect(find.text('Upcoming Organic Quiz'), findsOneWidget);
    expect(find.text('Starts in '), findsOneWidget);
    expect(find.text('Natural Stream'), findsNothing);
  });

  testWidgets(
      'ChallengeDetailScreen displays closed challenge instead of jumping to leaderboard',
      (tester) async {
    final now = DateTime.now();
    final closed = LeaderboardChallengeModel(
      id: 'ch-closed',
      setId: 'set-closed',
      subjectId: 3,
      subjectName: 'Biology',
      audience: 'both',
      title: 'Closed Genetics Challenge',
      startsAt: now.subtract(const Duration(days: 2)),
      endsAt: now.subtract(const Duration(days: 1)),
      durationSeconds: 1800,
      status: 'closed',
      createdAt: now.subtract(const Duration(days: 3)),
      questionCount: 30,
    );

    final ctrl = ChallengeHomeController.instance as FakeChallengeHomeController
      ..downloaded = true
      ..attempted = true;

    await tester.pumpWidget(
      GetMaterialApp(
        home: ChallengeDetailScreen(
          challengeId: closed.id,
          controllerOverride: ctrl,
          fetchChallengeOverride: (_) async => closed,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Closed Genetics Challenge'), findsOneWidget);
    expect(find.text('30 mins'), findsOneWidget);
    expect(find.text('Review'), findsOneWidget);
    expect(find.text('Redo'), findsOneWidget);
    expect(find.text('All Streams'), findsNothing);
    expect(find.text('Browse All Challenges'), findsNothing);
  });

  testWidgets(
      'NotificationDetailScreen Open Challenge button opens ChallengeDetailScreen even when closed/reward',
      (tester) async {
    final now = DateTime.now();
    final closed = LeaderboardChallengeModel(
      id: 'ch-123',
      setId: 'set-123',
      subjectId: 1,
      subjectName: 'Mathematics',
      audience: 'both',
      title: 'National Math Challenge',
      startsAt: now.subtract(const Duration(days: 2)),
      endsAt: now.subtract(const Duration(hours: 4)),
      durationSeconds: 3600,
      status: 'closed',
      createdAt: now.subtract(const Duration(days: 3)),
      questionCount: 40,
    );

    final notif = AppNotification(
      id: 1,
      userId: 'u1',
      title: 'Challenge Results Ready',
      body: 'Open to view the challenge.',
      type: 'challenge_reward',
      payload: {'challenge_id': 'ch-123', 'status': 'closed'},
      isRead: false,
      createdAt: now,
    );

    String? navigatedId;
    await tester.pumpWidget(
      GetMaterialApp(
        initialRoute: '/detail',
        getPages: [
          GetPage(
            name: '/detail',
            page: () => NotificationDetailScreen(
              notification: notif,
              initialChallenge: closed,
            ),
          ),
          GetPage(
            name: Routes.challengeDetail,
            page: () {
              final args = Get.arguments as Map<String, dynamic>? ?? {};
              navigatedId = args['challenge_id']?.toString();
              return ChallengeDetailScreen(
                challengeId: navigatedId ?? '',
                initialChallenge: args['challenge'] as LeaderboardChallengeModel?,
                controllerOverride: ChallengeHomeController.instance,
                fetchChallengeOverride: (_) async => closed,
              );
            },
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Open Challenge'), findsOneWidget);
    expect(find.text('See Leaderboard'), findsNothing);

    await tester.tap(find.text('Open Challenge'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(navigatedId, equals('ch-123'));
    expect(find.text('National Math Challenge'), findsOneWidget);
    expect(find.text('60 mins'), findsOneWidget);
    expect(find.text('All Streams'), findsNothing);
  });

  testWidgets(
      'NotificationDetailScreen announcement with challenge:<id> button opens ChallengeDetailScreen',
      (tester) async {
    final now = DateTime.now();
    final notif = AppNotification(
      id: 2,
      userId: 'u1',
      title: 'New Announcement',
      body: 'Try it here [a href="challenge:ch-ann-9"]Open Challenge[/a]',
      type: 'announcement',
      payload: {},
      isRead: false,
      createdAt: now,
    );

    String? openedChallengeId;
    await tester.pumpWidget(
      GetMaterialApp(
        initialRoute: '/detail',
        getPages: [
          GetPage(
            name: '/detail',
            page: () => NotificationDetailScreen(notification: notif),
          ),
          GetPage(
            name: Routes.challengeDetail,
            page: () {
              final args = Get.arguments as Map<String, dynamic>? ?? {};
              openedChallengeId = args['challenge_id']?.toString();
              return Scaffold(body: Text('Opened $openedChallengeId'));
            },
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ElevatedButton, 'Open Challenge'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(openedChallengeId, equals('ch-ann-9'));
    expect(find.text('Opened ch-ann-9'), findsOneWidget);
  });
}
