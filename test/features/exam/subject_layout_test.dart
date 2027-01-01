import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:matricmate/features/authentication/models/user_model.dart';
import 'package:matricmate/features/exam/controllers/entrance_exams_controller.dart';
import 'package:matricmate/features/exam/controllers/exam_selection_controller.dart';
import 'package:matricmate/features/exam/controllers/subjects_controller.dart';
import 'package:matricmate/features/exam/controllers/syncing_controller.dart';
import 'package:matricmate/features/exam/models/result_model.dart';
import 'package:matricmate/features/exam/models/subject_model.dart';
import 'package:matricmate/features/exam/models/test_model.dart';
import 'package:matricmate/features/exam/screens/entrance/entrance_exams.dart';
import 'package:matricmate/features/exam/screens/subject/widgets/subject_mode_modal.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/utils/constants/app_images.dart';
import 'package:matricmate/utils/helpers/helper_functions.dart';

class _FakeUserController extends GetxController implements UserController {
  @override
  final Rx<UserModel> user = UserModel(
    id: 'u1',
    firstName: 'Abebe',
    lastName: 'Kebede',
    email: 'abebe@example.com',
    stream: 'social',
    status: 'active',
  ).obs;

  @override
  final RxBool isAdmin = false.obs;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSubjectsController extends GetxController
    implements SubjectsController {
  @override
  final RxMap<int, int> entranceTestNumbers = <int, int>{3: 13, 2: 11}.obs;

  @override
  final RxMap<int, int> modelTestNumbers = <int, int>{3: 5, 2: 6}.obs;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSyncingController extends GetxController
    implements SyncingController {
  @override
  bool isSyncingSubject(int subjectId) => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeEntranceExamsController extends GetxController
    implements EntranceExamsController {
  _FakeEntranceExamsController({
    required this.subjectId,
    required this.subjectName,
    List<TestModel>? entrance,
    List<TestModel>? model,
  }) {
    if (entrance != null) entranceTests.assignAll(entrance);
    if (model != null) modelTests.assignAll(model);
  }

  @override
  final int subjectId;

  @override
  final String subjectName;

  @override
  final RxList<TestModel> entranceTests = <TestModel>[].obs;

  @override
  final RxList<TestModel> modelTests = <TestModel>[].obs;

  @override
  final RxMap<int, bool> testHasQuestions = <int, bool>{}.obs;

  @override
  final RxMap<int, ResultModel> testResults = <int, ResultModel>{}.obs;

  @override
  final RxMap<int, int> testQuestionCounts = <int, int>{}.obs;

  @override
  final RxBool isLoading = false.obs;

  @override
  final RxBool isSyncing = false.obs;

  @override
  final RxString selectedStreamFilter = 'all'.obs;

  @override
  int getCurrentStep(int testId) => 0;

  @override
  int getMaxStep(int testId) => 60;

  @override
  int getCorrectAnswers(int testId) => 0;

  @override
  bool isInProgress(int testId) => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() {
    Get.reset();
    Get.testMode = true;
    Get.put<UserController>(_FakeUserController());
    Get.put<SubjectsController>(_FakeSubjectsController());
  });

  tearDown(Get.reset);

  group('Unified Mathematics & Subject layout rules', () {
    test(
      'keeps Grade 9-12 layout for Mathematics even when isCommon is true',
      () {
        final maths = SubjectModel.fromJson({
          'id': 3,
          'name': 'Mathematics',
          'is_natural': false,
          'is_common': true,
        });
        final english = SubjectModel.fromJson({
          'id': 1,
          'name': 'English',
          'is_natural': false,
          'is_common': true,
        });
        final sat = SubjectModel.fromJson({
          'id': 2,
          'name': 'SAT',
          'is_natural': false,
          'is_common': true,
        });

        expect(maths.isCommon, isTrue);
        expect(maths.usesSectionsLayout, isFalse);

        expect(english.isCommon, isTrue);
        expect(english.usesSectionsLayout, isTrue);

        expect(sat.isCommon, isTrue);
        expect(sat.usesSectionsLayout, isTrue);
      },
    );

    test('honors optional has_grades flag from JSON and route args', () {
      final explicitGraded = SubjectModel.fromJson({
        'id': 99,
        'name': 'Aptitude Custom',
        'is_natural': false,
        'is_common': true,
        'has_grades': true,
      });
      expect(explicitGraded.usesSectionsLayout, isFalse);

      expect(
        SubjectModel.usesSectionsFromArgs(
          {'title': 'Mathematics', 'is_common': true},
          title: 'Mathematics',
        ),
        isFalse,
      );
      expect(
        SubjectModel.usesSectionsFromArgs(
          {'title': 'English', 'is_common': true},
          title: 'English',
        ),
        isTrue,
      );
      expect(
        SubjectModel.usesSectionsFromArgs(
          {'title': 'SAT', 'uses_sections': false},
          title: 'SAT',
        ),
        isFalse,
      );
    });

    test(
      'maps Mathematics variants and other subjects to the expected artwork',
      () {
        expect(AppHelperFunctions.getSubjectImage('Mathematics'), AppImages.maths);
        expect(AppHelperFunctions.getSubjectImage('Maths'), AppImages.maths);
        expect(
          AppHelperFunctions.getSubjectImage('Natural Maths'),
          AppImages.maths,
        );
        expect(
          AppHelperFunctions.getSubjectImage('Social Maths'),
          AppImages.maths,
        );
        expect(AppHelperFunctions.getSubjectImage('English'), AppImages.english);
        expect(AppHelperFunctions.getSubjectImage('SAT'), AppImages.sat);
        expect(AppHelperFunctions.getSubjectImage('Aptitude'), AppImages.sat);
        expect(AppHelperFunctions.getSubjectImage('Physics'), AppImages.physics);
        expect(
          AppHelperFunctions.getSubjectImage('Something Else'),
          AppImages.unknownBook,
        );
      },
    );

    testWidgets(
      'SubjectModeModal shows Grades 9-12 copy for common Mathematics and Sections copy for SAT',
      (tester) async {
        final maths = SubjectModel(
          id: 3,
          name: 'Mathematics',
          isNatural: false,
          isCommon: true,
        );

        await tester.pumpWidget(
          GetMaterialApp(
            home: Scaffold(body: SubjectModeModal(subject: maths)),
          ),
        );
        await tester.pump();

        expect(find.text('Mathematics'), findsOneWidget);
        expect(find.text('Social Stream'), findsOneWidget);
        expect(
          find.text('Chapter and full-grade tests for Grades 9 – 12'),
          findsOneWidget,
        );
        expect(
          find.text('Chapter notes & summaries for Grades 9 – 12'),
          findsOneWidget,
        );

        final sat = SubjectModel(
          id: 2,
          name: 'SAT',
          isNatural: false,
          isCommon: true,
        );

        await tester.pumpWidget(
          GetMaterialApp(
            home: Scaffold(body: SubjectModeModal(subject: sat)),
          ),
        );
        await tester.pump();

        expect(find.text('SAT'), findsOneWidget);
        expect(
          find.text('Section-by-section practice tests and timed quizzes'),
          findsOneWidget,
        );
      },
    );
  });

  group('EntranceExams stream detection, sorting & filter UI', () {
    final now = DateTime(2027);
    final mixedExams = [
      TestModel(
        id: 725,
        subjectId: 3,
        questionCount: 60,
        createdAt: now,
        type: 'entrance',
        title: '2017 MATHS ENTRANCE EXAM (Natural)',
        time: 180,
      ),
      TestModel(
        id: 730,
        subjectId: 3,
        questionCount: 60,
        createdAt: now,
        type: 'entrance',
        title: '2017 EC MATHS SOCIAL EXAM',
        time: 180,
      ),
      TestModel(
        id: 805,
        subjectId: 3,
        questionCount: 60,
        createdAt: now,
        type: 'entrance',
        title: '2018 Maths Entrance Shared',
        time: 180,
      ),
    ];

    test('detects stream tags and prioritizes matching user stream', () {
      expect(
        EntranceExamsController.detectStreamTag('2017 MATHS ENTRANCE EXAM (Natural)'),
        'natural',
      );
      expect(
        EntranceExamsController.detectStreamTag('2017 EC MATHS SOCIAL EXAM'),
        'social',
      );
      expect(
        EntranceExamsController.detectStreamTag('2018 Maths Entrance Shared'),
        isNull,
      );
      expect(EntranceExamsController.hasStreamTaggedExams(mixedExams), isTrue);

      final prioritizedForSocial =
          EntranceExamsController.filterAndPrioritizeByStream(
            mixedExams,
            streamFilter: 'all',
            preferredStream: 'social',
          );
      expect(prioritizedForSocial.map((t) => t.id).toList(), [730, 805, 725]);

      final onlySocial = EntranceExamsController.filterAndPrioritizeByStream(
        mixedExams,
        streamFilter: 'social',
      );
      expect(onlySocial.map((t) => t.id).toList(), [730]);
    });

    testWidgets(
      'EntranceExamsScreen shows Natural/Social filter chips and filters interactively',
      (tester) async {
        Get.put<SyncingController>(_FakeSyncingController());
        Get.put<ExamSelectionController>(ExamSelectionController());
        Get.put<EntranceExamsController>(
          _FakeEntranceExamsController(
            subjectId: 3,
            subjectName: 'Mathematics',
            entrance: mixedExams,
            model: const [],
          ),
        );

        await tester.pumpWidget(
          const GetMaterialApp(home: EntranceExamsScreen()),
        );
        await tester.pumpAndSettle();

        expect(find.text('All (3)'), findsOneWidget);
        expect(find.text('Natural (1)'), findsOneWidget);
        expect(find.text('Social (1)'), findsOneWidget);
        expect(find.text('2017 EC MATHS SOCIAL EXAM'), findsOneWidget);
        expect(
          find.text('2017 MATHS ENTRANCE EXAM (Natural)'),
          findsOneWidget,
        );

        await tester.tap(find.text('Social (1)'));
        await tester.pumpAndSettle();

        expect(find.text('2017 EC MATHS SOCIAL EXAM'), findsOneWidget);
        expect(find.text('2017 MATHS ENTRANCE EXAM (Natural)'), findsNothing);
      },
    );
  });
}
