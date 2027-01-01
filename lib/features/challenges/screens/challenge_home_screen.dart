import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:iconsax_flutter/iconsax_flutter.dart';
import 'package:matricmate/common/widgets/appbar/modern_appbar.dart';
import 'package:matricmate/common/widgets/appbar/reactive_refresh_button.dart';
import 'package:matricmate/common/widgets/loaders/circular_loading.dart';
import 'package:matricmate/features/challenges/constants/challenge_colors.dart';
import 'package:matricmate/features/challenges/controllers/challenge_home_controller.dart';
import 'package:matricmate/features/challenges/screens/challenge_archive_screen.dart';
import 'package:matricmate/features/challenges/screens/widgets/challenge_empty_states.dart';
import 'package:matricmate/features/challenges/screens/widgets/challenge_subject_nav_card.dart';
import 'package:matricmate/features/challenges/screens/widgets/unified_challenge_card.dart';
import 'package:matricmate/features/challenges/utils/challenge_subject_helper.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/constants/sizes.dart';
import 'package:matricmate/utils/helpers/challenge_access_helper.dart';
import 'package:matricmate/utils/helpers/helper_functions.dart';

class ChallengeHomeScreen extends StatefulWidget {
  const ChallengeHomeScreen({super.key, this.controllerOverride});

  /// Optional test hook for injecting a fake or pre-seeded controller.
  final ChallengeHomeController? controllerOverride;

  @override
  State<ChallengeHomeScreen> createState() => _ChallengeHomeScreenState();
}

class _ChallengeHomeScreenState extends State<ChallengeHomeScreen> {
  late final ChallengeHomeController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = widget.controllerOverride ?? Get.put(ChallengeHomeController());
  }

  Future<void> _openSubjectArchive({
    int? subjectId,
    String? subjectTitle,
  }) async {
    await Get.to(
      () => ChallengeArchiveScreen(
        subjectId: subjectId,
        subjectTitle: subjectTitle,
      ),
    );
    _ctrl.refreshDownloadStates();
    _ctrl.refreshAttemptStates();
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppHelperFunctions.isDark(context);

    return Scaffold(
      appBar: ModernAppbarWithBuilder(
        title: 'Challenges',
        subtitleBuilder: (_) => Obx(() {
          final stream = UserController.instance.user.value.stream;
          if (stream.isEmpty) return const SizedBox.shrink();
          return Text(
            '${stream[0].toUpperCase()}${stream.substring(1)} Stream Competitions',
            style: const TextStyle(
              color: Color(0xFFD1FAE5),
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
            ),
          );
        }),
        actions: [
          Center(
            child: Tooltip(
              message: 'Period Standings',
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => ChallengeAccessHelper.openLeaderboard(),
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.white.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: AppColors.white.withValues(alpha: 0.30),
                        width: 1,
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.leaderboard_rounded,
                          size: 14,
                          color: Colors.white,
                        ),
                        SizedBox(width: 5),
                        Text(
                          'Standings',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Obx(
              () => ReactiveRefreshButton(
                isRefreshing: _ctrl.isRefreshing.value,
                onRefresh: () =>
                    _ctrl.loadAllChallenges(showLoading: false, isManual: true),
                tooltip: 'Refresh challenges',
                color: Colors.white,
                backgroundColor: AppColors.white.withValues(alpha: 0.16),
              ),
            ),
          ),
        ],
      ),
      body: Obx(() {
        _ctrl.isRefreshing.value; // Track refresh state in Obx
        if (_ctrl.isLoading.value) {
          return const AppCircularLoading(title: 'Loading challenges...');
        }

        final activeRounds = _ctrl.availableChallenges;
        final subjects = _ctrl.filterSubjects;
        final allCount = _ctrl.allChallenges.length;
        final hasAny = allCount > 0;

        if (_ctrl.isOffline.value && !hasAny) {
          return RefreshIndicator(
            color: AppColors.primary,
            onRefresh: () =>
                _ctrl.loadAllChallenges(showLoading: false, isManual: true),
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Center(
                    child: ChallengeOfflineState(
                      dark: dark,
                      rxRefreshing: _ctrl.isRefreshing,
                      onRefresh: () => _ctrl.loadAllChallenges(
                        showLoading: false,
                        isManual: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        return RefreshIndicator(
          color: AppColors.primary,
          onRefresh: () =>
              _ctrl.loadAllChallenges(showLoading: false, isManual: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              AppSizes.md,
              AppSizes.md,
              AppSizes.md,
              MediaQuery.paddingOf(context).bottom + 96,
            ),
            children: [
              if (_ctrl.isOffline.value && hasAny) ...[
                _OfflineBanner(count: allCount),
                const SizedBox(height: AppSizes.spaceBtwItems),
              ],

              // ── 1. Live & Scheduled Challenges ──────────────────────
              if (activeRounds.isNotEmpty) ...[
                const SizedBox(height: 12),
                ...activeRounds.map((challenge) {
                  return Padding(
                    padding: const EdgeInsets.only(
                      bottom: AppSizes.spaceBtwItems,
                    ),
                    child: UnifiedChallengeCard(
                      key: ValueKey('challenge_card_${challenge.id}'),
                      challenge: challenge,
                      ctrl: _ctrl,
                      dark: dark,
                    ),
                  );
                }),
              ] else ...[
                _NoActiveRoundsBanner(dark: dark),
                const SizedBox(height: AppSizes.spaceBtwItems),
              ],

              Divider(
                height: 24,
                color: dark ? AppColors.darkBorder : AppColors.borderPrimary,
              ),
              const SizedBox(height: 4),

              // ── 2. All + Subject Lists ──────────────────────────────
              Row(
                children: [
                  const Icon(
                    Iconsax.book_1_copy,
                    size: 15,
                    color: ChallengeColors.accent,
                  ),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      'Browse by Subject',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'All + ${subjects.length} subjects',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: dark ? Colors.white60 : AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // "All" Card
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: ChallengeSubjectNavCard(
                  key: const Key('subject_nav_all'),
                  customTitle: 'All',
                  customIcon: Iconsax.category_copy,
                  customAccentColor: AppColors.primary,
                  challengeCount: allCount,
                  dark: dark,
                  isOffline: _ctrl.isOffline.value,
                  onTap: () => _openSubjectArchive(
                    subjectId: null,
                    subjectTitle: 'All Challenges',
                  ),
                ),
              ),

              // Subject Cards
              ...subjects.map((subj) {
                final visual = ChallengeSubjectHelper.forSubject(subj.name);
                final count = _ctrl.countForSubject(subj.id);

                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: ChallengeSubjectNavCard(
                    key: Key('subject_nav_${subj.id}'),
                    subject: subj,
                    customIcon: visual.icon,
                    customAccentColor: visual.color,
                    challengeCount: count,
                    dark: dark,
                    isOffline: _ctrl.isOffline.value,
                    onTap: () => _openSubjectArchive(
                      subjectId: subj.id,
                      subjectTitle: ChallengeSubjectHelper.displaySubjectName(
                        subj.name,
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        );
      }),
    );
  }
}

class _NoActiveRoundsBanner extends StatelessWidget {
  const _NoActiveRoundsBanner({required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: dark ? AppColors.darkCard : AppColors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: dark ? AppColors.darkBorder : AppColors.borderPrimary,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: dark ? 0.18 : 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Iconsax.cup_copy,
              size: 20,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'No live or scheduled rounds right now',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: dark ? Colors.white : AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Open All or choose a subject below to browse challenges.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: dark ? Colors.white60 : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8.5),
      decoration: BoxDecoration(
        color: Colors.amber.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.amber.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.wifi_off_rounded, size: 16, color: Colors.amber),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Offline mode: Showing $count cached or downloaded challenge(s).',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: Colors.amber,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
