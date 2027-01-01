import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:iconsax_flutter/iconsax_flutter.dart';
import 'package:matricmate/common/widgets/loaders/circular_loading.dart';
import 'package:matricmate/features/challenges/controllers/challenge_archive_controller.dart';
import 'package:matricmate/features/challenges/screens/widgets/challenge_empty_states.dart';
import 'package:matricmate/features/challenges/screens/widgets/unified_challenge_card.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/constants/sizes.dart';
import 'package:matricmate/utils/helpers/helper_functions.dart';

class ChallengeArchiveScreen extends StatefulWidget {
  const ChallengeArchiveScreen({
    super.key,
    this.subjectId,
    this.subjectTitle,
    this.controllerOverride,
  });

  final int? subjectId;
  final String? subjectTitle;

  /// Optional test hook for injecting a fake or pre-seeded archive controller.
  final ChallengeArchiveController? controllerOverride;

  @override
  State<ChallengeArchiveScreen> createState() => _ChallengeArchiveScreenState();
}

class _ChallengeArchiveScreenState extends State<ChallengeArchiveScreen> {
  late final ChallengeArchiveController _ctrl;
  final _tag = UniqueKey().toString();
  bool _ownsController = false;

  @override
  void initState() {
    super.initState();
    if (widget.controllerOverride != null) {
      _ctrl = widget.controllerOverride!;
    } else {
      _ownsController = true;
      _ctrl = Get.put(
        ChallengeArchiveController(
          subjectId: widget.subjectId,
          subjectTitle: widget.subjectTitle,
        ),
        tag: _tag,
      );
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      Get.delete<ChallengeArchiveController>(tag: _tag);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppHelperFunctions.isDark(context);

    return Scaffold(
      appBar: AppBar(
        title: Obx(() => Text(_ctrl.selectedSubjectTitle)),
        actions: [
          Obx(() {
            if (_ctrl.isManualRefreshing.value) {
              return const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16.0),
                child: Center(
                  child: AppCircularButtonLoading(color: AppColors.primary),
                ),
              );
            }
            return IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => _ctrl.manualRefresh(),
            );
          }),
          const SizedBox(width: 4),
        ],
      ),
      body: Obx(() {
        _ctrl.isManualRefreshing.value; // Track refresh state in Obx
        if (_ctrl.isLoading.value) {
          return const AppCircularLoading(
            title: 'Loading challenges...',
          );
        }

        final displayed = _ctrl.displayedChallenges;

        if (displayed.isEmpty) {
          return RefreshIndicator(
            color: AppColors.primary,
            onRefresh: () => _ctrl.manualRefresh(),
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Center(
                    child: _ctrl.isOffline.value
                        ? ChallengeOfflineState(
                            dark: dark,
                            rxRefreshing: _ctrl.isManualRefreshing,
                            onRefresh: () => _ctrl.manualRefresh(),
                          )
                        : ChallengeEmptyState(
                            title: 'No ${_ctrl.selectedSubjectTitle} Available',
                            subtitle:
                                'New rounds and archive challenges will appear here for practice and review.',
                            dark: dark,
                            icon: Iconsax.archive_book_copy,
                          ),
                  ),
                ),
              ),
            ),
          );
        }

        return RefreshIndicator(
          color: AppColors.primary,
          onRefresh: () => _ctrl.manualRefresh(),
          child: ListView.separated(
            padding: EdgeInsets.fromLTRB(
              AppSizes.md,
              AppSizes.md,
              AppSizes.md,
              MediaQuery.paddingOf(context).bottom + 24,
            ),
            itemCount: displayed.length + (_ctrl.isOffline.value ? 1 : 0),
            separatorBuilder: (_, __) =>
                const SizedBox(height: AppSizes.spaceBtwItems),
            itemBuilder: (context, idx) {
              if (_ctrl.isOffline.value && idx == 0) {
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8.5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.amber.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.wifi_off_rounded,
                        size: 16,
                        color: Colors.amber,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Offline mode: Showing ${displayed.length} downloaded challenge(s).',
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

              final actualIndex = _ctrl.isOffline.value ? idx - 1 : idx;
              final challenge = displayed[actualIndex];

              return UnifiedChallengeCard(
                key: ValueKey('archive_challenge_${challenge.id}'),
                challenge: challenge,
                ctrl: _ctrl,
                dark: dark,
              );
            },
          ),
        );
      }),
    );
  }
}
