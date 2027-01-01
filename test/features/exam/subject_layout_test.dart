import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:matricmate/features/authentication/models/user_model.dart';
import 'package:matricmate/features/exam/controllers/subjects_controller.dart';
import 'package:matricmate/features/exam/models/subject_model.dart';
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
}
