import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:iconsax_flutter/iconsax_flutter.dart';
import 'package:matricmate/common/widgets/appbar/appbar.dart';
import 'package:matricmate/common/widgets/appbar/sync_icon_button.dart';
import 'package:matricmate/common/widgets/loaders/circular_loading.dart';
import 'package:matricmate/features/exam/controllers/entrance_exams_controller.dart';
import 'package:matricmate/features/exam/controllers/exam_selection_controller.dart';
import 'package:matricmate/features/exam/controllers/syncing_controller.dart';
import 'package:matricmate/features/exam/models/test_model.dart';
import 'package:matricmate/features/exam/screens/ready/ready.dart';
import 'package:matricmate/features/exam/screens/tests_list/widgets/test_tile.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/routes/app_routes.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/helpers/helper_functions.dart';
import 'package:matricmate/utils/helpers/test_access_helper.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';

class EntranceExamsScreen extends StatefulWidget {
  const EntranceExamsScreen({super.key});

  @override
  State<EntranceExamsScreen> createState() => _EntranceExamsScreenState();
}

class _EntranceExamsScreenState extends State<EntranceExamsScreen>
    with RouteAware {
  EntranceExamsController get ctrl => EntranceExamsController.instance;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    appRouteObserver.subscribe(this, ModalRoute.of(context)!);
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  void didPopNext() {
    final all = [...ctrl.entranceTests, ...ctrl.modelTests];
    if (all.isNotEmpty) ctrl.loadTestResults(all);
  }

  @override
  Widget build(BuildContext context) {
    final tabCtrl = ExamSelectionController.instance;
    final subject = ctrl.subjectName;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: Appbar.toolbarHeight(context),
        leading: Padding(
          padding: const EdgeInsets.only(left: 4),
          child: IconButton(
            onPressed: Get.back,
            tooltip: 'Back',
            icon: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: AppColors.white.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: const Center(
                child: Icon(
                  Icons.arrow_back_ios_new_rounded,
                  size: 16,
                  color: AppColors.white,
                ),
              ),
            ),
          ),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              subject,
              style: const TextStyle(
                color: AppColors.white,
                fontSize: 18.5,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
              ),
            ),
            const Text(
              'Entrance & Model Exams',
              style: TextStyle(
                color: Color(0xFFD1FAE5),
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        actions: [
          Obx(() {
            final syncing = ctrl.isSyncing.value ||
                SyncingController.instance.isSyncingSubject(ctrl.subjectId);
            return SyncIconButton(
              isSyncing: syncing,
              tooltip: 'Sync $subject exams',
              onPressed: () =>
                  SyncingController.instance.syncEntranceExamsForSubject(
                ctrl.subjectId,
                subjectName: subject,
              ),
            );
          }),
          const SizedBox(width: 8),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            height: 38,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: AppColors.white.withValues(alpha: 0.12),
                width: 1,
              ),
            ),
            child: TabBar(
              controller: tabCtrl.tabController,
              indicator: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                color: AppColors.white.withValues(alpha: 0.22),
                border: Border.all(
                  color: AppColors.white.withValues(alpha: 0.35),
                  width: 1,
                ),
              ),
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              labelColor: AppColors.white,
              unselectedLabelColor: AppColors.white.withValues(alpha: 0.70),
              labelPadding: EdgeInsets.zero,
              tabs: tabCtrl.tabs.map((t) {
                return Tab(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        t['label'],
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
      ),
      body: Obx(() {
        if (ctrl.isLoading.value) {
          return const AppCircularLoading(title: 'Loading exams...');
        }

        final entranceTests = ctrl.entranceTests.toList();
        final modelTests = ctrl.modelTests.toList();

        return TabBarView(
          controller: tabCtrl.tabController,
          children: [
            _ExamList(
              tests: entranceTests,
              controller: ctrl,
              label: 'Entrance',
            ),
            _ExamList(
              tests: modelTests,
              controller: ctrl,
              label: 'Model',
            ),
          ],
        );
      }),
    );
  }
}

// ── Private list widget ───────────────────────────────────────────────────────

class _ExamList extends StatelessWidget {
  const _ExamList({
    required this.tests,
    required this.controller,
    required this.label,
  });

  final List<TestModel> tests;
  final EntranceExamsController controller;
  final String label;

  @override
  Widget build(BuildContext context) {
    final dark = AppHelperFunctions.isDark(context);

    if (tests.isEmpty) {
      return RefreshIndicator(
        color: AppColors.primary,
        onRefresh: () => SyncingController.instance.syncEntranceExamsForSubject(
          controller.subjectId,
          subjectName: controller.subjectName,
          showUiLoading: false,
        ),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 32.0, vertical: 64.0),
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: AppColors.primary
                        .withValues(alpha: dark ? 0.15 : 0.08),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.assignment_outlined,
                    size: 40,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'No $label Exams Available',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Pull down to check for newly added exams.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final showStreamChips =
        EntranceExamsController.hasStreamTaggedExams(tests);
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () => SyncingController.instance.syncEntranceExamsForSubject(
        controller.subjectId,
        subjectName: controller.subjectName,
        showUiLoading: false,
      ),
      child: Obx(() {
        final user = UserController.instance.user.value;
        final streamFilter =
            showStreamChips ? controller.selectedStreamFilter.value : 'all';
        final streamSorted =
            EntranceExamsController.filterAndPrioritizeByStream(
              tests,
              streamFilter: streamFilter,
              preferredStream: user.stream,
            );
        final displayTests = TestAccessHelper.sortForUser(streamSorted, user);

        final list = ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 40),
          itemCount: displayTests.length + 1,
          itemBuilder: (context, index) {
            // Top count header (+ optional Natural/Social filter chips for common subjects)
            if (index == 0) {
              final naturalCount = tests
                  .where(
                    (t) =>
                        EntranceExamsController.detectStreamTag(t.title) ==
                        'natural',
                  )
                  .length;
              final socialCount = tests
                  .where(
                    (t) =>
                        EntranceExamsController.detectStreamTag(t.title) ==
                        'social',
                  )
                  .length;

              return Padding(
                padding: const EdgeInsets.only(bottom: 12, left: 2, right: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '$label Papers',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: dark
                                ? AppColors.darkGrey
                                : AppColors.textSecondary,
                            letterSpacing: 0.2,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3.5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(
                              alpha: dark ? 0.2 : 0.1,
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '${displayTests.length} tests available',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (showStreamChips) ...[
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _StreamFilterChip(
                              label: 'All (${tests.length})',
                              isSelected: streamFilter == 'all',
                              dark: dark,
                              onTap: () =>
                                  controller.selectedStreamFilter.value = 'all',
                            ),
                            if (naturalCount > 0) ...[
                              const SizedBox(width: 8),
                              _StreamFilterChip(
                                label: 'Natural ($naturalCount)',
                                isSelected: streamFilter == 'natural',
                                dark: dark,
                                onTap: () =>
                                    controller.selectedStreamFilter.value =
                                        'natural',
                              ),
                            ],
                            if (socialCount > 0) ...[
                              const SizedBox(width: 8),
                              _StreamFilterChip(
                                label: 'Social ($socialCount)',
                                isSelected: streamFilter == 'social',
                                dark: dark,
                                onTap: () =>
                                    controller.selectedStreamFilter.value =
                                        'social',
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }

            final test = displayTests[index - 1];

            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Obx(() {
                final user = UserController.instance.user.value;
                final canAccess = TestAccessHelper.canAccess(
                  test: test,
                  user: user,
                );

                // Subscribe to testResults so tile rebuilds reactively.
                final _ = controller.testResults[test.id];

                return TestTile(
                  testId: test.id,
                  icon: canAccess ? Iconsax.message_question_copy : Icons.lock,
                  iconColor: canAccess ? AppColors.primary : Colors.amber,
                  currentStep: controller.getCurrentStep(test.id),
                  maxStep: controller.getMaxStep(test.id),
                  correctAnswers: controller.getCorrectAnswers(test.id),
                  isInProgress: controller.isInProgress(test.id),
                  testName: test.title,
                  description: test.description,
                  questionCount:
                      controller.testQuestionCounts[test.id] ??
                      test.questionCount,
                  timeMinutes: test.time,
                  isNew: test.isNew,
                  onTap: () {
                    TestAccessHelper.handleTestTap(
                      test: test,
                      user: user,
                      onQuestionsDownloaded: (hasQuestions, count) {
                        controller.testHasQuestions[test.id] = hasQuestions;
                        controller.testQuestionCounts[test.id] = count;
                      },
                      onStart: () {
                        final currentHasQn =
                            controller.testHasQuestions[test.id] ?? false;
                        if (!currentHasQn) {
                          ToastHelper.info('No questions added yet!');
                          return;
                        }
                        final updatedCount =
                            controller.testQuestionCounts[test.id] ??
                            test.questionCount;
                        Get.to(
                          () => ReadyScreen(
                            qnCount: updatedCount,
                            time: test.time,
                            testId: test.id,
                            id: 2,
                            examTitle: test.title,
                            description: test.description,
                            subjectName: controller.subjectName,
                            draft: controller.isInProgress(test.id)
                                ? controller.testResults[test.id]
                                : null,
                          ),
                        );
                      },
                    );
                  },
                );
              }),
            );
          },
        );

        return isLandscape
            ? Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: list,
                ),
              )
            : list;
      }),
    );
  }
}

class _StreamFilterChip extends StatelessWidget {
  const _StreamFilterChip({
    required this.label,
    required this.isSelected,
    required this.dark,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      showCheckmark: false,
      selected: isSelected,
      onSelected: (_) => onTap(),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
          color: isSelected
              ? Colors.white
              : (dark ? AppColors.white : AppColors.textPrimary),
        ),
      ),
      selectedColor: AppColors.primary,
      backgroundColor: dark ? AppColors.darkCard : Colors.white,
      side: BorderSide(
        color: isSelected
            ? AppColors.primary
            : (dark ? AppColors.darkBorder : AppColors.borderPrimary),
      ),
      visualDensity: VisualDensity.compact,
    );
  }
}
