import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:matricmate/data/database/database_service.dart';
import 'package:matricmate/data/repositories/challenge/challenge_repository.dart';
import 'package:matricmate/features/authentication/models/user_model.dart';
import 'package:matricmate/features/challenges/controllers/challenge_archive_controller.dart';
import 'package:matricmate/features/challenges/controllers/challenge_card_controller.dart';
import 'package:matricmate/features/challenges/controllers/challenge_home_controller.dart';
import 'package:matricmate/features/challenges/models/challenge_model.dart';
import 'package:matricmate/features/challenges/screens/challenge_archive_screen.dart';
import 'package:matricmate/features/challenges/screens/challenge_home_screen.dart';
import 'package:matricmate/features/challenges/screens/widgets/challenge_subject_filter_bar.dart';
import 'package:matricmate/features/challenges/screens/widgets/unified_challenge_card.dart';
import 'package:matricmate/features/exam/models/subject_model.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/themes/custom_themes/elevated_button_theme.dart';
import 'package:matricmate/utils/themes/custom_themes/outlined_button_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TaggedTestableArchiveController extends ChallengeArchiveController {
  _TaggedTestableArchiveController(
    List<LeaderboardChallengeModel> initial,
    Set<String> initialDownloaded,
  ) : super(autoInitialize: false) {
    challenges.assignAll(initial);
    downloadedIds.addAll(initialDownloaded);
  }
}

class _TestableHomeController extends ChallengeHomeController {
  _TestableHomeController(
    List<LeaderboardChallengeModel> initialAvailable,
  ) : super(autoInitialize: false) {
    availableChallenges.assignAll(initialAvailable);
    isLoading.value = false;
  }
}

class _FakeAttemptDb implements DatabaseService {
  Set<String> deleted = {};
  Set<String> completed = {};
  Map<String, Map<String, int>> scores = {};
  Map<String, int> downloadedCounts = {};

  @override
  Future<Set<String>> getDeletedChallengeIds() async => deleted;

  @override
  Future<Set<String>> getCompletedPracticeChallengeIds() async => completed;

  @override
  Future<Map<String, Map<String, int>>> getChallengePracticeScores() async =>
      scores;

  @override
  Future<Map<String, int>> getDownloadedChallengeQuestionCounts() async =>
      downloadedCounts;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAttemptRepo implements ChallengeRepository {
  Map<String, Set<String>> remoteResult = {};
  bool shouldThrow = false;

  @override
  Future<Map<String, Set<String>>> fetchUserChallengeAttemptIds(
    String userId,
  ) async {
    if (shouldThrow) throw Exception('network error');
    return remoteResult;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUserController extends GetxController implements UserController {
  @override
  final Rx<UserModel> user = UserModel(
    id: 'u-1',
    firstName: 'Hanna',
    lastName: 'Tesfaye',
    email: 'hanna@example.com',
    stream: 'natural',
    status: 'active',
  ).obs;

  @override
  final RxBool isAdmin = false.obs;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<SubjectModel> _defaultSubjects() => [
      SubjectModel(id: 1, name: 'English', isNatural: true, isCommon: true),
      SubjectModel(id: 2, name: 'SAT', isNatural: true, isCommon: true),
      SubjectModel(id: 4, name: 'Physics', isNatural: true, isCommon: false),
      SubjectModel(id: 5, name: 'Chemistry', isNatural: true, isCommon: false),
      SubjectModel(id: 3, name: 'Mathematics', isNatural: true, isCommon: true),
      SubjectModel(id: 6, name: 'Biology', isNatural: true, isCommon: false),
    ];

class _FakeUnifiedChallengeHomeController extends GetxController
    implements ChallengeHomeController {
  _FakeUnifiedChallengeHomeController(
    List<LeaderboardChallengeModel> initialItems, {
    List<SubjectModel>? subjects,
  }) : _subjects = subjects ?? _defaultSubjects() {
    for (final c in initialItems) {
      if (c.isClosed || c.isArchived) {
        completedChallenges.add(c);
      } else {
        availableChallenges.add(c);
      }
    }
  }

  final List<SubjectModel> _subjects;

  @override
  final RxBool isLoading = false.obs;

  @override
  final RxBool isRefreshing = false.obs;

  @override
  final RxBool isOffline = false.obs;

  @override
  final RxList<LeaderboardChallengeModel> availableChallenges =
      <LeaderboardChallengeModel>[].obs;

  @override
  final RxList<LeaderboardChallengeModel> completedChallenges =
      <LeaderboardChallengeModel>[].obs;

  @override
  final RxnInt selectedSubjectId = RxnInt();

  @override
  final Rx<DateTime> now = DateTime.now().obs;

  @override
  final RxSet<String> attemptedIds = <String>{}.obs;

  @override
  final RxSet<String> inProgressIds = <String>{}.obs;

  @override
  final RxSet<String> downloadedIds = <String>{}.obs;

  @override
  final RxSet<String> deletedChallengeIds = <String>{}.obs;

  @override
  final RxMap<String, bool> isDownloading = <String, bool>{}.obs;

  @override
  final RxMap<String, bool> isOpeningReview = <String, bool>{}.obs;

  @override
  final RxMap<String, int> participantCounts = <String, int>{}.obs;

  @override
  List<SubjectModel> get studentSubjects => _subjects;

  @override
  List<SubjectModel> get filterSubjects => _subjects;

  @override
  bool get hasLiveChallenges => availableChallenges.any((c) => c.isLive);

  @override
  List<LeaderboardChallengeModel> get allChallenges =>
      [...availableChallenges, ...completedChallenges];

  @override
  int countForSubject(int? subjectId) {
    if (subjectId == null) return allChallenges.length;
    return allChallenges.where((c) => c.subjectId == subjectId).length;
  }

  @override
  bool canAccess(LeaderboardChallengeModel challenge) {
    if (!challenge.isPremium) return true;
    return UserController.instance.user.value.isActive;
  }

  @override
  bool isAttemptedOrPracticed(String challengeId, {String? setId}) {
    if (attemptedIds.contains(challengeId)) return true;
    if (setId != null && setId.isNotEmpty && attemptedIds.contains(setId)) {
      return true;
    }
    return false;
  }

  @override
  bool isChallengeCompleted(LeaderboardChallengeModel challenge) =>
      isAttemptedOrPracticed(challenge.id, setId: challenge.setId);

  @override
  bool isInProgress(String challengeId) => inProgressIds.contains(challengeId);

  @override
  bool isDownloaded(String challengeId, {String? setId}) =>
      downloadedIds.contains(challengeId) ||
      (setId != null && setId.isNotEmpty && downloadedIds.contains(setId));

  @override
  int getParticipantCount(String challengeId) {
    if (participantCounts.containsKey(challengeId)) {
      return participantCounts[challengeId]!;
    }
    return allChallenges
            .firstWhereOrNull((c) => c.id == challengeId)
            ?.attemptCount ??
        0;
  }

  @override
  Future<void> refreshDownloadStates() async {}

  @override
  Future<void> refreshAttemptStates({bool checkOnline = true}) async {}

  @override
  Future<void> loadAllChallenges({
    bool showLoading = true,
    bool isManual = false,
  }) async {}

  @override
  Future<void> downloadChallenge(LeaderboardChallengeModel challenge) async {
    downloadedIds.add(challenge.id);
  }

  @override
  Future<void> openCompletedChallenge(
      LeaderboardChallengeModel challenge) async {}

  @override
  void onChallengeTapped(LeaderboardChallengeModel challenge) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeChallengeArchiveController extends GetxController
    implements ChallengeArchiveController {
  _FakeChallengeArchiveController(
    List<LeaderboardChallengeModel> initialItems, {
    int? initialSubjectId,
    List<SubjectModel>? subjects,
  }) : _subjects = subjects ?? _defaultSubjects() {
    challenges.assignAll(initialItems);
    selectedSubjectId.value = initialSubjectId;
  }

  final List<SubjectModel> _subjects;

  @override
  final RxBool isLoading = false.obs;

  @override
  final RxBool isManualRefreshing = false.obs;

  @override
  final RxBool isOffline = false.obs;

  @override
  final RxList<LeaderboardChallengeModel> challenges =
      <LeaderboardChallengeModel>[].obs;

  @override
  late final RxnInt selectedSubjectId = RxnInt();

  @override
  final Rx<DateTime> now = DateTime.now().obs;

  @override
  final RxSet<String> attemptedIds = <String>{}.obs;

  @override
  final RxSet<String> inProgressIds = <String>{}.obs;

  @override
  final RxSet<String> downloadedIds = <String>{}.obs;

  @override
  final RxSet<String> deletedChallengeIds = <String>{}.obs;

  @override
  final RxMap<String, bool> isDownloading = <String, bool>{}.obs;

  @override
  final RxMap<String, bool> isOpeningReview = <String, bool>{}.obs;

  @override
  final RxMap<String, int> participantCounts = <String, int>{}.obs;

  @override
  List<SubjectModel> get studentSubjects => _subjects;

  @override
  String get selectedSubjectTitle {
    if (selectedSubjectId.value == null) return 'All Challenges';
    final subj =
        _subjects.firstWhereOrNull((s) => s.id == selectedSubjectId.value);
    return subj != null ? '${subj.name} Challenges' : 'Challenges';
  }

  @override
  List<LeaderboardChallengeModel> get displayedChallenges {
    if (selectedSubjectId.value == null) return challenges;
    return challenges
        .where((c) => c.subjectId == selectedSubjectId.value)
        .toList();
  }

  @override
  void selectSubject(int? id) => selectedSubjectId.value = id;

  @override
  int countForSubject(int? subjId) {
    if (subjId == null) return challenges.length;
    return challenges.where((c) => c.subjectId == subjId).length;
  }

  @override
  bool canAccess(LeaderboardChallengeModel challenge) {
    if (!challenge.isPremium) return true;
    return UserController.instance.user.value.isActive;
  }

  @override
  bool isAttemptedOrPracticed(String challengeId, {String? setId}) {
    if (attemptedIds.contains(challengeId)) return true;
    if (setId != null && setId.isNotEmpty && attemptedIds.contains(setId)) {
      return true;
    }
    return false;
  }

  @override
  bool isInProgress(String challengeId) => inProgressIds.contains(challengeId);

  @override
  bool isDownloaded(String challengeId, {String? setId}) =>
      downloadedIds.contains(challengeId) ||
      (setId != null && setId.isNotEmpty && downloadedIds.contains(setId));

  @override
  int getParticipantCount(String challengeId) =>
      challenges.firstWhereOrNull((c) => c.id == challengeId)?.attemptCount ??
      0;

  @override
  Future<void> manualRefresh() async {}

  @override
  Future<void> downloadChallenge(LeaderboardChallengeModel challenge) async {
    downloadedIds.add(challenge.id);
  }

  @override
  Future<void> openCompletedChallenge(
      LeaderboardChallengeModel challenge) async {}

  @override
  void onChallengeTapped(LeaderboardChallengeModel challenge) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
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

  List<LeaderboardChallengeModel> sampleChallenges(DateTime now) => [
        LeaderboardChallengeModel(
          id: 'ch-live',
          setId: 's-live',
          subjectId: 5,
          subjectName: 'Chemistry',
          title: 'Chemistry Grade 10 Unit 5',
          audience: 'natural',
          startsAt: now.subtract(const Duration(hours: 1)),
          endsAt: now.add(const Duration(hours: 22, minutes: 56, seconds: 16)),
          durationSeconds: 2400,
          attemptCount: 6,
          status: 'live',
          createdAt: now.subtract(const Duration(hours: 2)),
        ),
        LeaderboardChallengeModel(
          id: 'ch-upcoming',
          setId: 's-upcoming',
          subjectId: 4,
          subjectName: 'Physics',
          title: 'Physics Grade 10 Unit 5',
          audience: 'natural',
          startsAt: now.add(const Duration(hours: 1, minutes: 39, seconds: 24)),
          endsAt: now.add(const Duration(hours: 5)),
          durationSeconds: 2400,
          attemptCount: 0,
          status: 'scheduled',
          createdAt: now.subtract(const Duration(days: 1)),
        ),
        LeaderboardChallengeModel(
          id: 'ch-submitted',
          setId: 's-submitted',
          subjectId: 3,
          subjectName: 'Mathematics',
          title: 'Math Grade 10 Unit 3',
          audience: 'both',
          startsAt: now.subtract(const Duration(hours: 3)),
          endsAt: now.add(const Duration(hours: 5)),
          durationSeconds: 2400,
          questionCount: 25,
          attemptCount: 12,
          status: 'live',
          createdAt: now.subtract(const Duration(hours: 4)),
        ),
        LeaderboardChallengeModel(
          id: 'ch-ended',
          setId: 's-ended',
          subjectId: 6,
          subjectName: 'Biology',
          title: 'Biology Grade 10 Unit 2',
          audience: 'natural',
          startsAt: now.subtract(const Duration(days: 5)),
          endsAt: now.subtract(const Duration(days: 1)),
          durationSeconds: 2400,
          questionCount: 30,
          attemptCount: 48,
          status: 'closed',
          createdAt: now.subtract(const Duration(days: 6)),
        ),
      ];

  testWidgets(
      'main screen removes top filter bar and tabs, showing live & scheduled challenges plus All and subject list cards',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.now();
    final ctrl = _FakeUnifiedChallengeHomeController(sampleChallenges(now))
      ..attemptedIds.add('ch-submitted');
    Get.put<ChallengeHomeController>(ctrl);

    await tester.pumpWidget(
      GetMaterialApp(
        theme: ThemeData.light().copyWith(
          elevatedButtonTheme: AppElevatedButtonTheme.lightElevatedButtonTheme,
          outlinedButtonTheme: AppOutlinedButtonTheme.lightOutlinedButtonTheme,
        ),
        home: ChallengeHomeScreen(controllerOverride: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    // No TabBar and NO top horizontal filter bar on the main screen
    expect(find.byType(TabBar), findsNothing);
    expect(find.text('Available'), findsNothing);
    expect(find.text('Completed'), findsNothing);
    expect(find.byType(ChallengeSubjectFilterBar), findsNothing);

    // Live & Scheduled challenges show on main screen with UnifiedChallengeCard
    expect(find.text('Chemistry Grade 10 Unit 5'), findsOneWidget);
    expect(find.text('Physics Grade 10 Unit 5'), findsOneWidget);
    expect(find.text('Math Grade 10 Unit 3'), findsOneWidget);
    expect(find.byTooltip('Live'), findsOneWidget);
    expect(find.byTooltip('Upcoming'), findsOneWidget);
    expect(find.byTooltip('Submitted'), findsOneWidget);
    expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
    expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
    expect(find.byIcon(Icons.task_alt_rounded), findsOneWidget);
    expect(find.byIcon(Icons.flag_rounded), findsNothing);
    // Submitted challenge shows question count instead of joined count or date
    expect(find.text('25 questions'), findsOneWidget);
    expect(find.text('12 joined'), findsNothing);
    expect(find.byIcon(Icons.calendar_today_outlined), findsNothing);
    expect(
      tester.getTopLeft(find.byTooltip('Live')).dx,
      lessThan(tester.getTopLeft(find.text('Chemistry Grade 10 Unit 5')).dx),
    );
    expect(
      tester.getTopLeft(find.byTooltip('Upcoming')).dx,
      lessThan(tester.getTopLeft(find.text('Physics Grade 10 Unit 5')).dx),
    );
    expect(
      tester.getSize(find.text('Join Challenge')).height,
      greaterThanOrEqualTo(11.0),
    );
    expect(find.text('Participants'), findsNothing);
    expect(find.text('Closes in  '), findsOneWidget);
    final rankingsFinder = find.text('View rankings →').first;
    final closesFinder = find.text('Closes in  ');
    expect(
      tester.getTopLeft(closesFinder).dx,
      lessThan(tester.getTopLeft(rankingsFinder).dx),
    );
    expect(
      (tester.getCenter(closesFinder).dy - tester.getCenter(rankingsFinder).dy)
          .abs(),
      lessThanOrEqualTo(4.0),
    );

    // Ended archive challenge is NOT listed directly under Live & Scheduled
    expect(find.text('Biology Grade 10 Unit 2'), findsNothing);

    // All + Each Subject list appear below on the same screen
    final allNav = find.byKey(const Key('subject_nav_all'));
    await tester.scrollUntilVisible(
      allNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(allNav, findsOneWidget);
    expect(find.text('All'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(const Key('subject_nav_6')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('subject_nav_2')), findsOneWidget); // SAT -> Aptitude
    expect(find.text('Aptitude'), findsOneWidget);
    expect(find.text('SAT'), findsNothing);
    expect(find.byKey(const Key('subject_nav_4')), findsOneWidget); // Physics
    expect(find.byKey(const Key('subject_nav_3')), findsOneWidget); // Mathematics
    expect(find.byKey(const Key('subject_nav_6')), findsOneWidget); // Biology
  });

  testWidgets(
      'main screen shows All and subject list even when no live or scheduled challenges exist',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.now();
    final endedOnly = [
      sampleChallenges(now).last,
    ];
    final ctrl = _FakeUnifiedChallengeHomeController(endedOnly);
    Get.put<ChallengeHomeController>(ctrl);

    await tester.pumpWidget(
      GetMaterialApp(
        home: ChallengeHomeScreen(controllerOverride: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No live or scheduled rounds right now'), findsOneWidget);
    expect(find.byKey(const Key('subject_nav_all')), findsOneWidget);
    expect(find.byKey(const Key('subject_nav_6')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'archive screen renders All and per-subject challenges using UnifiedChallengeCard with full button text and inline 3-dot',
      (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.now();
    final items = sampleChallenges(now);
    final archiveCtrl = _FakeChallengeArchiveController(
      items,
      initialSubjectId: null,
    )
      ..attemptedIds.add('ch-submitted')
      ..downloadedIds.add('ch-submitted');

    await tester.pumpWidget(
      GetMaterialApp(
        theme: ThemeData.light().copyWith(
          elevatedButtonTheme: AppElevatedButtonTheme.lightElevatedButtonTheme,
          outlinedButtonTheme: AppOutlinedButtonTheme.lightOutlinedButtonTheme,
        ),
        home: ChallengeArchiveScreen(
          subjectId: null,
          subjectTitle: 'All Challenges',
          controllerOverride: archiveCtrl,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Archive screen removes top ChallengeSubjectFilterBar and renders UnifiedChallengeCards directly
    expect(find.byType(ChallengeSubjectFilterBar), findsNothing);
    expect(find.byType(UnifiedChallengeCard), findsNWidgets(4));

    // Selecting a subject opens that subject's archive view without top filter tabs
    final biologyArchiveCtrl = _FakeChallengeArchiveController(
      items,
      initialSubjectId: 6,
    );
    await tester.pumpWidget(
      GetMaterialApp(
        theme: ThemeData.light().copyWith(
          elevatedButtonTheme: AppElevatedButtonTheme.lightElevatedButtonTheme,
          outlinedButtonTheme: AppOutlinedButtonTheme.lightOutlinedButtonTheme,
        ),
        home: ChallengeArchiveScreen(
          key: const ValueKey('biology_archive'),
          subjectId: 6,
          subjectTitle: 'Biology',
          controllerOverride: biologyArchiveCtrl,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ChallengeSubjectFilterBar), findsNothing);
    expect(find.text('Biology Grade 10 Unit 2'), findsOneWidget);
    expect(find.text('Chemistry Grade 10 Unit 5'), findsNothing);
    expect(find.byIcon(Icons.history_rounded), findsOneWidget);
    expect(find.byIcon(Icons.flag_rounded), findsNothing);
    // Ended challenge removes date and shows question count instead of joined
    expect(find.text('30 questions'), findsOneWidget);
    expect(find.text('48 joined'), findsNothing);
    expect(find.byIcon(Icons.calendar_today_outlined), findsNothing);

    // Real ChallengeArchiveController maps 'SAT' subjectTitle to 'Aptitude Challenges'
    final aptArchiveCtrl = ChallengeArchiveController(
      subjectId: 2,
      subjectTitle: 'SAT',
      autoInitialize: false,
    );
    expect(aptArchiveCtrl.selectedSubjectTitle, 'Aptitude Challenges');

    // Expand Ended Biology card -> Download and 3-dot share the same row & full text height
    await tester.tap(find.text('Biology Grade 10 Unit 2'));
    await tester.pumpAndSettle();

    final downloadFinder = find.text('Download');
    final moreFinder = find.byIcon(Icons.more_vert_rounded);
    expect(downloadFinder, findsOneWidget);
    expect(moreFinder, findsOneWidget);
    expect(tester.getSize(downloadFinder).height, greaterThanOrEqualTo(11.0));
    expect(
      (tester.getCenter(downloadFinder).dy - tester.getCenter(moreFinder).dy)
          .abs(),
      lessThanOrEqualTo(4.0),
    );
  });

  testWidgets(
      'preserves current MatricET dark colors, Pro lock state, and Admin draft controls with zero overflow on 320px screen',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.now();
    final draft = LeaderboardChallengeModel(
      id: 'ch-draft',
      setId: 's-draft',
      subjectId: 3,
      subjectName: 'Mathematics',
      title: 'Draft Algebra Quiz',
      audience: 'both',
      durationSeconds: 1800,
      status: 'draft',
      createdAt: now,
    );

    fakeUserCtrl.user.value = UserModel(
      id: 'u-free',
      firstName: 'Dawit',
      lastName: 'Bekele',
      email: 'dawit@example.com',
      stream: 'natural',
      status: 'inactive',
    );
    final homeCtrl =
        _FakeUnifiedChallengeHomeController(sampleChallenges(now));
    Get.put<ChallengeHomeController>(homeCtrl);

    await tester.pumpWidget(
      GetMaterialApp(
        theme: ThemeData.dark().copyWith(
          elevatedButtonTheme: AppElevatedButtonTheme.darkElevatedButtonTheme,
          outlinedButtonTheme: AppOutlinedButtonTheme.darkOutlinedButtonTheme,
        ),
        home: ChallengeHomeScreen(controllerOverride: homeCtrl),
      ),
    );
    await tester.pumpAndSettle();

    final upcomingCard = tester.widget<AnimatedContainer>(
      find
          .descendant(
            of: find.byKey(const ValueKey('challenge_card_ch-upcoming')),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );
    final upcomingDec = upcomingCard.decoration as BoxDecoration;
    expect(upcomingDec.color, equals(AppColors.darkCard));
    expect(
      tester.getSize(find.text('Unlock (Pro)').first).height,
      greaterThanOrEqualTo(11.0),
    );
    expect(tester.takeException(), isNull);

    // Admin Draft controls inside UnifiedChallengeCard
    fakeUserCtrl.user.value = UserModel(
      id: 'u-admin',
      firstName: 'Admin',
      lastName: 'User',
      email: 'admin@example.com',
      stream: 'natural',
      status: 'active',
    );
    fakeUserCtrl.isAdmin.value = true;

    await tester.pumpWidget(
      GetMaterialApp(
        theme: ThemeData.light().copyWith(
          elevatedButtonTheme: AppElevatedButtonTheme.lightElevatedButtonTheme,
          outlinedButtonTheme: AppOutlinedButtonTheme.lightOutlinedButtonTheme,
        ),
        home: Scaffold(
          body: UnifiedChallengeCard(
            challenge: draft,
            ctrl: homeCtrl,
            dark: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Draft'), findsOneWidget);
    expect(find.byIcon(Icons.edit_note_rounded), findsOneWidget);
    expect(tester.getSize(find.text('Preview')).height, greaterThanOrEqualTo(11.0));
    expect(tester.getSize(find.text('Publish Now')).height, greaterThanOrEqualTo(11.0));
  });

  test(
      'ChallengeCardController.loadAttemptStates preserves and caches submitted IDs so closed completed challenges never flash unattempted',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = _FakeAttemptDb();
    final repo = _FakeAttemptRepo()
      ..remoteResult = {
        'submitted': {'ch-server-1'},
        'inProgress': <String>{},
      };

    // 1. Online fetch caches remote submitted ID
    final onlineSnap = await ChallengeCardController.loadAttemptStates(
      db: db,
      repo: repo,
      checkOnline: true,
      userId: 'user-1',
      prefsOverride: prefs,
    );
    expect(onlineSnap.attempted, contains('ch-server-1'));

    // 2. Subsequent offline / preload read immediately knows ch-server-1 without network
    final offlineSnap = await ChallengeCardController.loadAttemptStates(
      db: db,
      repo: repo,
      checkOnline: false,
      userId: 'user-1',
      prefsOverride: prefs,
    );
    expect(offlineSnap.attempted, contains('ch-server-1'));

    // 3. Even if network throws, existing/cached submitted IDs are preserved
    repo.shouldThrow = true;
    final errorFallbackSnap = await ChallengeCardController.loadAttemptStates(
      db: db,
      repo: repo,
      checkOnline: true,
      userId: 'user-1',
      existingAttempted: const {'ch-server-1'},
      prefsOverride: prefs,
    );
    expect(errorFallbackSnap.attempted, contains('ch-server-1'));
  });

  test('LeaderboardChallengeModel.fromJson extracts question counts from embedded queries', () {
    final directCount = LeaderboardChallengeModel.fromJson({
      'id': 'c1',
      'title': 'Direct Count',
      'audience': 'both',
      'status': 'closed',
      'challenge_questions': [
        {'count': 25},
      ],
    });
    expect(directCount.questionCount, 25);

    final directList = LeaderboardChallengeModel.fromJson({
      'id': 'c2',
      'title': 'Direct List',
      'audience': 'both',
      'status': 'closed',
      'challenge_questions': [
        {'id': 'q1'},
        {'id': 'q2'},
        {'id': 'q3'},
      ],
    });
    expect(directList.questionCount, 3);

    final viaSet = LeaderboardChallengeModel.fromJson({
      'id': 'c3',
      'title': 'Via Set',
      'audience': 'both',
      'status': 'closed',
      'challenge_questions': [],
      'challenge_question_sets': {
        'title': 'Set A',
        'challenge_questions': [
          {'count': 30},
        ],
      },
    });
    expect(viaSet.questionCount, 30);
  });

  test(
      'ChallengeCardController enriches zero question counts from local SQLite and fallback caches immediately',
      () async {
    final db = _FakeAttemptDb()
      ..downloadedCounts = {'c-sql': 35, 'set-2': 20}
      ..scores = {
        'c-prac': {'score': 18, 'total_questions': 25},
        'c-sql': {'score': 10, 'total_questions': 10},
      };

    final localCounts = await ChallengeCardController.loadLocalQuestionCounts(
      db: db,
    );
    expect(localCounts['c-sql'], 35);
    expect(localCounts['set-2'], 20);
    expect(localCounts['c-prac'], 25);

    final initial = [
      LeaderboardChallengeModel(
        id: 'c-sql',
        setId: 's1',
        subjectId: 1,
        audience: 'both',
        title: 'Downloaded SQLite',
        status: 'closed',
        questionCount: 0,
        createdAt: DateTime(2026),
      ),
      LeaderboardChallengeModel(
        id: 'c-set-match',
        setId: 'set-2',
        subjectId: 1,
        audience: 'both',
        title: 'Set ID Match',
        status: 'closed',
        questionCount: 0,
        createdAt: DateTime(2026),
      ),
      LeaderboardChallengeModel(
        id: 'c-prac',
        setId: 's3',
        subjectId: 1,
        audience: 'both',
        title: 'Practiced',
        status: 'closed',
        questionCount: 0,
        createdAt: DateTime(2026),
      ),
      LeaderboardChallengeModel(
        id: 'c-cache',
        setId: 's4',
        subjectId: 1,
        audience: 'both',
        title: 'From Fallback Cache',
        status: 'closed',
        questionCount: 0,
        createdAt: DateTime(2026),
      ),
      LeaderboardChallengeModel(
        id: 'c-keep',
        setId: 's5',
        subjectId: 1,
        audience: 'both',
        title: 'Keep Existing',
        status: 'closed',
        questionCount: 40,
        createdAt: DateTime(2026),
      ),
    ];

    final enriched = ChallengeCardController.enrichQuestionCounts(
      initial,
      localCounts: localCounts,
      fallbackChallenges: [
        LeaderboardChallengeModel(
          id: 'c-cache',
          setId: 's4',
          subjectId: 1,
          audience: 'both',
          title: 'From Fallback Cache',
          status: 'closed',
          questionCount: 50,
          createdAt: DateTime(2026),
        ),
        LeaderboardChallengeModel(
          id: 'c-keep',
          setId: 's5',
          subjectId: 1,
          audience: 'both',
          title: 'Keep Existing',
          status: 'closed',
          questionCount: 12,
          createdAt: DateTime(2026),
        ),
      ],
    );

    expect(enriched[0].questionCount, 35);
    expect(enriched[1].questionCount, 20);
    expect(enriched[2].questionCount, 25);
    expect(enriched[3].questionCount, 50);
    expect(enriched[4].questionCount, 40);
    expect(
      ChallengeCardController.questionCountsChanged(initial, enriched),
      isTrue,
    );

    final patched = ChallengeCardController.patchQuestionCount(
      [
        LeaderboardChallengeModel(
          id: 'c-missing',
          setId: 'set-m',
          subjectId: 1,
          audience: 'both',
          title: 'Patched',
          status: 'closed',
          questionCount: 0,
          createdAt: DateTime(2026),
        ),
      ],
      challengeId: 'c-missing',
      questionCount: 45,
    );
    expect(patched.single.questionCount, 45);
  });

  testWidgets(
      'completing a challenge immediately updates tagged ChallengeArchiveScreen and ChallengeHomeController without reloading',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime.now();

    final closedChallenge = LeaderboardChallengeModel(
      id: 'ch-closed-1',
      setId: 'set-closed-1',
      subjectId: 4,
      subjectName: 'Physics',
      title: 'Physics Archive Practice',
      audience: 'natural',
      startsAt: now.subtract(const Duration(days: 4)),
      endsAt: now.subtract(const Duration(days: 2)),
      durationSeconds: 1800,
      questionCount: 0,
      status: 'closed',
      createdAt: now.subtract(const Duration(days: 5)),
    );

    final liveChallenge = LeaderboardChallengeModel(
      id: 'ch-live-1',
      setId: 'set-live-1',
      subjectId: 5,
      subjectName: 'Chemistry',
      title: 'Chemistry Live Round',
      audience: 'natural',
      startsAt: now.subtract(const Duration(minutes: 20)),
      endsAt: now.add(const Duration(hours: 2)),
      durationSeconds: 2400,
      questionCount: 0,
      attemptCount: 9,
      status: 'live',
      createdAt: now.subtract(const Duration(hours: 1)),
    );

    final homeCtrl = Get.put<ChallengeHomeController>(
      _TestableHomeController([liveChallenge]),
    );

    // Mirror ChallengeArchiveScreen's UniqueKey().toString() tagged registration.
    final archiveCtrl = Get.put<ChallengeArchiveController>(
      _TaggedTestableArchiveController(
        [closedChallenge, liveChallenge],
        {'ch-closed-1'},
      ),
      tag: 'unique_archive_screen_tag',
    );

    await tester.pumpWidget(
      GetMaterialApp(
        theme: ThemeData.light().copyWith(
          elevatedButtonTheme: AppElevatedButtonTheme.lightElevatedButtonTheme,
          outlinedButtonTheme: AppOutlinedButtonTheme.lightOutlinedButtonTheme,
        ),
        home: ChallengeArchiveScreen(controllerOverride: archiveCtrl),
      ),
    );
    await tester.pumpAndSettle();

    // Expand closed challenge: initially Ended with Practice button.
    await tester.tap(find.text('Physics Archive Practice'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Ended'), findsOneWidget);
    expect(find.text('Practice'), findsOneWidget);

    // Complete the closed practice challenge via ChallengePracticeController's path.
    ChallengeCardController.notifyChallengeCompleted(
      challengeId: 'ch-closed-1',
      setId: 'set-closed-1',
      questionCount: 35,
      score: 30,
      totalQuestions: 35,
      markDownloaded: true,
    );
    await tester.pumpAndSettle();

    // Tagged ArchiveScreen updates immediately without reload.
    expect(find.byTooltip('Ended'), findsNothing);
    expect(find.byTooltip('Submitted'), findsOneWidget);
    expect(find.text('35 questions'), findsOneWidget);
    expect(find.text('Review'), findsOneWidget);
    expect(find.text('Redo'), findsOneWidget);
    expect(find.text('Practice'), findsNothing);

    // Complete live attempt, and simulate ChallengeAttemptScreen.dispose() calling
    // pauseTimer()->markInProgress afterwards; submitted state must hold.
    ChallengeCardController.notifyChallengeCompleted(
      challengeId: 'ch-live-1',
      setId: 'set-live-1',
      questionCount: 40,
      score: 34,
      totalQuestions: 40,
      markDownloaded: true,
    );
    homeCtrl.markInProgress('ch-live-1');
    archiveCtrl.markInProgress('ch-live-1');
    await tester.pumpAndSettle();

    expect(homeCtrl.isAttemptedOrPracticed('ch-live-1'), isTrue);
    expect(homeCtrl.isInProgress('ch-live-1'), isFalse);
    expect(archiveCtrl.isAttemptedOrPracticed('ch-live-1'), isTrue);
    expect(archiveCtrl.isInProgress('ch-live-1'), isFalse);
    expect(
      homeCtrl.availableChallenges
          .firstWhere((c) => c.id == 'ch-live-1')
          .questionCount,
      40,
    );
    expect(find.byTooltip('Submitted'), findsNWidgets(2));
    expect(find.byTooltip('Live'), findsNothing);
    expect(find.text('40 questions'), findsOneWidget);

    Get.delete<ChallengeArchiveController>(
      tag: 'unique_archive_screen_tag',
      force: true,
    );
  });

  testWidgets(
      'when offline with cached challenges, ChallengeHomeScreen and ChallengeArchiveScreen show top-right offline icon only without offline banner box',
      (tester) async {
    final now = DateTime.now();
    final challenge = LeaderboardChallengeModel(
      id: 'ch-offline-1',
      setId: 'set-offline-1',
      subjectId: 4,
      subjectName: 'Physics',
      title: 'Offline Cached Challenge',
      audience: 'natural',
      startsAt: now.subtract(const Duration(days: 2)),
      endsAt: now.subtract(const Duration(days: 1)),
      durationSeconds: 1800,
      questionCount: 25,
      status: 'closed',
      createdAt: now.subtract(const Duration(days: 3)),
    );

    final fakeHomeCtrl = _FakeUnifiedChallengeHomeController([challenge]);
    fakeHomeCtrl.isOffline.value = true;

    await tester.pumpWidget(
      GetMaterialApp(
        home: ChallengeHomeScreen(controllerOverride: fakeHomeCtrl),
      ),
    );
    await tester.pump();

    expect(find.textContaining('Offline mode:'), findsNothing);
    expect(find.byTooltip('Offline mode'), findsOneWidget);
    expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);

    fakeHomeCtrl.isOffline.value = false;
    await tester.pump();
    expect(find.byTooltip('Offline mode'), findsNothing);

    final fakeArchiveCtrl = _FakeChallengeArchiveController([challenge]);
    fakeArchiveCtrl.isOffline.value = true;

    await tester.pumpWidget(
      GetMaterialApp(
        home: ChallengeArchiveScreen(controllerOverride: fakeArchiveCtrl),
      ),
    );
    await tester.pump();

    expect(find.textContaining('Offline mode:'), findsNothing);
    expect(find.byTooltip('Offline mode'), findsOneWidget);
    expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
  });

  testWidgets(
      'offline appbar does not overflow on compact 320px and 360px phones',
      (tester) async {
    final now = DateTime.now();
    final challenge = LeaderboardChallengeModel(
      id: 'ch-offline-compact',
      setId: 'set-offline-compact',
      subjectId: 3,
      subjectName: 'Mathematics',
      title: 'Offline Compact Challenge',
      audience: 'natural',
      startsAt: now.subtract(const Duration(days: 2)),
      endsAt: now.subtract(const Duration(days: 1)),
      durationSeconds: 1800,
      questionCount: 25,
      status: 'closed',
      createdAt: now.subtract(const Duration(days: 3)),
    );

    final errors = <FlutterErrorDetails>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };

    try {
      for (final width in [320.0, 360.0]) {
        for (final scale in [1.0, 1.25]) {
          tester.view.physicalSize = Size(width, 640);
          tester.view.devicePixelRatio = 1.0;

          final fakeHomeCtrl = _FakeUnifiedChallengeHomeController([challenge]);
          fakeHomeCtrl.isOffline.value = true;

          await tester.pumpWidget(
            GetMaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                ),
                child: child!,
              ),
              home: ChallengeHomeScreen(controllerOverride: fakeHomeCtrl),
            ),
          );
          await tester.pump();
          final titleSize = tester.getSize(find.text('Challenges'));
          final subtitleSize = tester.getSize(
            find.text('Natural Stream Competitions'),
          );
          expect(
            titleSize.width,
            greaterThanOrEqualTo(80),
            reason:
                'Challenges title should stay readable at width=$width scale=$scale',
          );
          expect(subtitleSize.height, lessThanOrEqualTo(20));

          final fakeArchiveCtrl = _FakeChallengeArchiveController([challenge]);
          fakeArchiveCtrl.selectSubject(3);
          fakeArchiveCtrl.isOffline.value = true;

          await tester.pumpWidget(
            GetMaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                ),
                child: child!,
              ),
              home: ChallengeArchiveScreen(controllerOverride: fakeArchiveCtrl),
            ),
          );
          await tester.pump();
          final archiveTitleSize = tester.getSize(
            find.text('Mathematics Challenges'),
          );
          expect(
            archiveTitleSize.width,
            greaterThanOrEqualTo(120),
            reason:
                'Archive title should stay readable at width=$width scale=$scale',
          );
        }
      }
    } finally {
      FlutterError.onError = prevOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    expect(
      errors.where((e) => e.exceptionAsString().contains('overflowed')),
      isEmpty,
      reason: errors.map((e) => e.exceptionAsString()).join('\n'),
    );
  });
}
