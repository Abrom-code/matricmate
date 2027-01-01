import 'package:get/get.dart';
import 'package:matricmate/data/repositories/exam/test_repository.dart';
import 'package:matricmate/features/exam/models/result_model.dart';
import 'package:matricmate/features/exam/models/test_model.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';

class EntranceExamsController extends GetxController {
  static EntranceExamsController get instance => Get.find();

  EntranceExamsController({TestRepository? testRepository})
    : _testRepository = testRepository ?? TestRepository();

  final TestRepository _testRepository;

  // Separate lists for each tab
  final RxList<TestModel> entranceTests = <TestModel>[].obs;
  final RxList<TestModel> modelTests = <TestModel>[].obs;

  final RxMap<int, bool> testHasQuestions = <int, bool>{}.obs;
  final RxMap<int, ResultModel> testResults = <int, ResultModel>{}.obs;
  final RxMap<int, int> testQuestionCounts = <int, int>{}.obs;

  final RxBool isLoading = false.obs;
  final RxBool isSyncing = false.obs;
  final RxString selectedStreamFilter = 'all'.obs; // 'all', 'natural', 'social'

  late String subjectName;
  late int subjectId;

  static final RegExp _natWord = RegExp(r'\bnatural\b', caseSensitive: false);
  static final RegExp _socWord = RegExp(r'\bsocial\b', caseSensitive: false);

  /// Extracts `'natural'` or `'social'` from a stream-tagged exam title
  /// (e.g. `"2017 EC Maths Entrance Exam (Natural)"` or `"2017 Social Aptitude"`).
  static String? detectStreamTag(String title) {
    final hasNat = _natWord.hasMatch(title);
    final hasSoc = _socWord.hasMatch(title);
    if (hasNat && !hasSoc) return 'natural';
    if (hasSoc && !hasNat) return 'social';
    return null;
  }

  /// True when any exam in [list] has an explicit Natural or Social title tag.
  static bool hasStreamTaggedExams(List<TestModel> list) =>
      list.any((t) => detectStreamTag(t.title) != null);

  /// Filters [list] by [streamFilter] (`'all'`, `'natural'`, `'social'`)
  /// and orders exams matching [preferredStream] first when showing `'all'`.
  static List<TestModel> filterAndPrioritizeByStream(
    List<TestModel> list, {
    required String streamFilter,
    String? preferredStream,
  }) {
    final normFilter = streamFilter.toLowerCase().trim();
    if (normFilter == 'natural' || normFilter == 'social') {
      return list.where((t) => detectStreamTag(t.title) == normFilter).toList();
    }

    final pref = preferredStream?.toLowerCase().trim() ?? '';
    if (pref != 'natural' && pref != 'social') return list;

    final primary = <TestModel>[];
    final shared = <TestModel>[];
    final secondary = <TestModel>[];
    for (final t in list) {
      final tag = detectStreamTag(t.title);
      if (tag == pref) {
        primary.add(t);
      } else if (tag == null) {
        shared.add(t);
      } else {
        secondary.add(t);
      }
    }
    return [...primary, ...shared, ...secondary];
  }

  @override
  void onInit() {
    super.onInit();
    final args = Get.arguments ?? {};
    subjectName = args['subject'] ?? '';
    subjectId = args['subject_id'] ?? 0;
    loadAllExams(subjectId);
  }

  Future<void> loadAllExams(int subjectId) async {
    try {
      isLoading.value = true;
      testHasQuestions.clear();
      testResults.clear();
      testQuestionCounts.clear();
      entranceTests.clear();
      modelTests.clear();

      // Load both types in parallel
      final results = await Future.wait([
        _testRepository.getLocalTests(subjectId: subjectId, type: 'entrance'),
        _testRepository.getLocalTests(subjectId: subjectId, type: 'model'),
      ]);

      final entrance = results[0].map((e) => TestModel.fromMap(e)).toList()
        ..sort((a, b) => b.title.compareTo(a.title));
      final model = results[1].map((e) => TestModel.fromMap(e)).toList()
        ..sort((a, b) => b.title.compareTo(a.title));

      entranceTests.assignAll(entrance);
      modelTests.assignAll(model);

      final all = [...entrance, ...model];
      await Future.wait([
        loadTestQuestionFlags(all),
        loadActualQuestionCounts(all),
        loadTestResults(all),
      ]);
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> loadTestQuestionFlags(List<TestModel> tests) async {
    try {
      for (final test in tests) {
        final hasQn = await _testRepository.hasQns(test.id);
        testHasQuestions[test.id] = hasQn;
      }
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    }
  }

  Future<void> loadActualQuestionCounts(List<TestModel> tests) async {
    try {
      await Future.wait(
        tests.map((test) async {
          final count = await _testRepository.getActualQuestionCount(test.id);
          testQuestionCounts[test.id] = count;
        }),
      );
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    }
  }

  Future<void> loadTestResults(List<TestModel> tests) async {
    try {
      for (final test in tests) {
        final result = await _testRepository.loadSavedResults(test.id);
        if (result != null) {
          testResults[test.id] = result;
        } else {
          // Remove any stale entry — the result was deleted or never existed.
          testResults.remove(test.id);
        }
      }
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    }
  }

  int getCurrentStep(int testId) =>
      testResults[testId]?.selectedAnswers.length ?? 0;

  int getCorrectAnswers(int testId) => testResults[testId]?.correctAnswers ?? 0;

  bool isInProgress(int testId) =>
      testResults.containsKey(testId) &&
      testResults[testId]!.isCompleted == false;

  int getMaxStep(int testId) {
    final result = testResults[testId];
    if (result != null) return result.testQuestions.length;
    final all = [...entranceTests, ...modelTests];
    return all.firstWhereOrNull((t) => t.id == testId)?.questionCount ?? 0;
  }
}
