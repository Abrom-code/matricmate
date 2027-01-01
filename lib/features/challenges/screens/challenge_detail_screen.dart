import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:iconsax_flutter/iconsax_flutter.dart';
import 'package:intl/intl.dart';
import 'package:matricmate/common/widgets/appbar/modern_appbar.dart';
import 'package:matricmate/common/widgets/appbar/reactive_refresh_button.dart';
import 'package:matricmate/common/widgets/loaders/circular_loading.dart';
import 'package:matricmate/controllers/navigation_controller.dart';
import 'package:matricmate/data/repositories/challenge/challenge_repository.dart';
import 'package:matricmate/features/challenges/constants/challenge_colors.dart';
import 'package:matricmate/features/challenges/controllers/challenge_home_controller.dart';
import 'package:matricmate/features/challenges/models/challenge_model.dart';
import 'package:matricmate/features/challenges/screens/widgets/available_challenge_card.dart';
import 'package:matricmate/features/challenges/screens/widgets/completed_challenge_card.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/helpers/challenge_access_helper.dart';
import 'package:matricmate/utils/helpers/helper_functions.dart';

/// Displays a single challenge regardless of its lifecycle state
/// (`live`, `scheduled`, `closed`, `archived`, or `draft`).
class ChallengeDetailScreen extends StatefulWidget {
  const ChallengeDetailScreen({
    super.key,
    required this.challengeId,
    this.initialChallenge,
    this.fallbackTitle,
    this.controllerOverride,
    this.fetchChallengeOverride,
  });

  final String challengeId;
  final LeaderboardChallengeModel? initialChallenge;
  final String? fallbackTitle;

  /// Optional test hook for injecting a fake [ChallengeHomeController].
  final ChallengeHomeController? controllerOverride;

  /// Optional test hook for loading a challenge without live Supabase calls.
  final Future<LeaderboardChallengeModel?> Function(String challengeId)?
      fetchChallengeOverride;

  @override
  State<ChallengeDetailScreen> createState() => _ChallengeDetailScreenState();
}

class _ChallengeDetailScreenState extends State<ChallengeDetailScreen> {
  late final ChallengeHomeController _ctrl;
  LeaderboardChallengeModel? _challenge;
  bool _isLoading = false;
  bool _isRefreshing = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _ctrl = widget.controllerOverride ??
        (Get.isRegistered<ChallengeHomeController>()
            ? ChallengeHomeController.instance
            : Get.put(ChallengeHomeController()));

    _challenge = widget.initialChallenge ??
        _ctrl.findChallengeById(widget.challengeId);

    if (widget.challengeId.trim().isNotEmpty) {
      _loadChallenge();
    } else if (_challenge == null) {
      _errorMessage = 'Challenge details are unavailable.';
    }
  }

  Future<void> _loadChallenge({bool isRefresh = false}) async {
    final cleanId = widget.challengeId.trim();
    if (cleanId.isEmpty) return;

    if (mounted) {
      setState(() {
        if (isRefresh) {
          _isRefreshing = true;
        } else if (_challenge == null) {
          _isLoading = true;
        }
        _errorMessage = null;
      });
    }

    try {
      final fetched = widget.fetchChallengeOverride != null
          ? await widget.fetchChallengeOverride!(cleanId)
          : await ChallengeRepository().fetchChallengeById(cleanId);

      if (!mounted) return;

      if (fetched != null) {
        setState(() {
          _challenge = fetched;
          _errorMessage = null;
        });

        if (widget.fetchChallengeOverride == null) {
          await _syncLocalAndParticipantState(fetched);
        }
      } else if (_challenge == null) {
        setState(() {
          _errorMessage = 'This challenge is no longer available.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      if (_challenge == null) {
        setState(() {
          _errorMessage = AppExceptionHandler.handle(e).message;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    }
  }

  Future<void> _syncLocalAndParticipantState(
    LeaderboardChallengeModel challenge,
  ) async {
    try {
      final counts = await ChallengeRepository()
          .fetchParticipantCounts(challengeIds: [challenge.id]);
      if (counts.isNotEmpty) {
        _ctrl.participantCounts.addAll(counts);
      }
    } catch (_) {}
    try {
      await _ctrl.refreshDownloadStates();
      await _ctrl.refreshAttemptStates();
    } catch (_) {}
  }

  _StatusMeta _statusMeta(LeaderboardChallengeModel ch) {
    if (ch.isDraft) {
      return const _StatusMeta(
        label: 'Draft',
        color: Color(0xFFF59E0B),
        icon: Icons.edit_note_rounded,
      );
    }
    if (ch.isLive) {
      return const _StatusMeta(
        label: 'Live Now',
        color: ChallengeColors.live,
        icon: Icons.bolt_rounded,
      );
    }
    if (ch.isScheduled) {
      return const _StatusMeta(
        label: 'Scheduled',
        color: Color(0xFF0284C7),
        icon: Icons.schedule_rounded,
      );
    }
    if (ch.isArchived) {
      return const _StatusMeta(
        label: 'Archived',
        color: Color(0xFF64748B),
        icon: Icons.inventory_2_outlined,
      );
    }
    return const _StatusMeta(
      label: 'Closed',
      color: Color(0xFFD97706),
      icon: Icons.event_available_rounded,
    );
  }

  String _audienceLabel(String audience) {
    switch (audience.toLowerCase().trim()) {
      case 'natural':
        return 'Natural Stream';
      case 'social':
        return 'Social Stream';
      default:
        return 'All Streams';
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppHelperFunctions.isDark(context);

    return Scaffold(
      backgroundColor: dark ? AppColors.dark : const Color(0xFFF8FAFC),
      appBar: ModernAppbarWithBuilder(
        title: 'Challenge',
        showBackArrow: true,
        subtitleBuilder: (_) => Text(
          _challenge?.subjectName?.isNotEmpty == true
              ? _challenge!.subjectName!
              : (widget.fallbackTitle?.isNotEmpty == true
                  ? widget.fallbackTitle!
                  : 'Challenge Details'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFFD1FAE5),
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ReactiveRefreshButton(
              isRefreshing: _isRefreshing,
              onRefresh: () => _loadChallenge(isRefresh: true),
              tooltip: 'Refresh challenge',
              color: Colors.white,
            ),
          ),
        ],
      ),
      body: _buildBody(context, dark),
    );
  }

  Widget _buildBody(BuildContext context, bool dark) {
    if (_isLoading && _challenge == null) {
      return const AppCircularLoading(title: 'Loading challenge...');
    }

    if (_challenge == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: dark ? Colors.white10 : const Color(0xFFF1F5F9),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Iconsax.cup_copy,
                  size: 36,
                  color: dark ? AppColors.darkGrey : AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                widget.fallbackTitle?.isNotEmpty == true
                    ? widget.fallbackTitle!
                    : 'Challenge Unavailable',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: dark ? AppColors.white : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _errorMessage ?? 'This challenge could not be loaded.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: dark ? AppColors.darkGrey : AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  ElevatedButton.icon(
                    onPressed: () => _loadChallenge(isRefresh: true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Retry'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => NavigationController.navigateToTab(1),
                    icon: const Icon(Iconsax.cup_copy, size: 17),
                    label: const Text('All Challenges'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Obx(() {
      _ctrl.now.value;
      final ch = _challenge!;
      final meta = _statusMeta(ch);
      final isClosedOrArchived = ch.isClosed || ch.isArchived;
      final userStream = Get.isRegistered<UserController>()
          ? UserController.instance.user.value.stream.trim().toLowerCase()
          : '';
      final aud = ch.audience.trim().toLowerCase();
      final hasStreamMismatch =
          aud != 'both' &&
          aud.isNotEmpty &&
          userStream.isNotEmpty &&
          aud != userStream;
      final isDone = _ctrl.isAttemptedOrPracticed(ch.id, setId: ch.setId);
      final durationMins = ch.durationMinutes > 0
          ? ch.durationMinutes
          : (ch.durationSeconds / 60).round();
      final dateFmt = DateFormat('MMM d, yyyy • h:mm a');

      return RefreshIndicator(
        color: AppColors.primary,
        onRefresh: () => _loadChallenge(isRefresh: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            MediaQuery.paddingOf(context).bottom + 24,
          ),
          children: [
            // ── Status & Schedule Summary Card ──────────────────────────
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: dark ? AppColors.darkCard : Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: dark ? AppColors.darkBorder : const Color(0xFFE2E8F0),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.22 : 0.04),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _InfoPill(
                        icon: meta.icon,
                        label: meta.label,
                        color: meta.color,
                        dark: dark,
                      ),
                      _InfoPill(
                        icon: Icons.school_outlined,
                        label: _audienceLabel(ch.audience),
                        color: AppColors.primary,
                        dark: dark,
                      ),
                      _InfoPill(
                        icon: ch.isPremium
                            ? Icons.workspace_premium_rounded
                            : Icons.lock_open_rounded,
                        label: ch.isPremium ? 'Premium' : 'Free',
                        color: ch.isPremium
                            ? const Color(0xFFD97706)
                            : const Color(0xFF10B981),
                        dark: dark,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (ch.startsAt != null) ...[
                    _ScheduleLine(
                      icon: Icons.play_circle_outline_rounded,
                      label: ch.isScheduled ? 'Starts' : 'Started',
                      value: dateFmt.format(ch.startsAt!),
                      dark: dark,
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (ch.endsAt != null) ...[
                    _ScheduleLine(
                      icon: Icons.event_available_rounded,
                      label: isClosedOrArchived ? 'Closed' : 'Closes',
                      value: dateFmt.format(ch.endsAt!),
                      dark: dark,
                    ),
                    const SizedBox(height: 8),
                  ],
                  _ScheduleLine(
                    icon: Icons.timer_outlined,
                    label: 'Format',
                    value: ch.questionCount > 0
                        ? '$durationMins mins • ${ch.questionCount} questions'
                        : '$durationMins mins',
                    dark: dark,
                  ),
                  if (isDone) ...[
                    const SizedBox(height: 8),
                    _ScheduleLine(
                      icon: Icons.check_circle_outline_rounded,
                      label: 'Your Status',
                      value: _ctrl.getScoreText(ch.id),
                      dark: dark,
                      valueColor: AppColors.primary,
                    ),
                  ],
                ],
              ),
            ),

            if (hasStreamMismatch) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(
                    alpha: dark ? 0.16 : 0.1,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.info_outline_rounded,
                      size: 18,
                      color: Color(0xFFD97706),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'This round is configured for ${_audienceLabel(ch.audience)} students.',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: dark
                              ? const Color(0xFFFDE68A)
                              : const Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 16),

            // ── Primary Interactive Challenge Card ──────────────────────
            if (isClosedOrArchived)
              CompletedChallengeCard(
                challenge: ch,
                ctrl: _ctrl,
                dark: dark,
              )
            else
              AvailableChallengeCard(
                challenge: ch,
                ctrl: _ctrl,
                dark: dark,
              ),

            // Optional Standings link for completed closed rounds (within 3 days)
            if (isClosedOrArchived && isDone && ch.shouldShowLeaderboard) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.amber,
                    side: BorderSide(
                      color: AppColors.amber.withValues(alpha: 0.5),
                      width: 1.2,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () => ChallengeAccessHelper.openLeaderboard(
                    challengeId: ch.id,
                    challengeTitle: ch.title,
                    audience: ch.audience,
                  ),
                  icon: const Icon(Icons.leaderboard_rounded, size: 18),
                  label: const Text(
                    'View Standings',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],

            const SizedBox(height: 16),
            TextButton.icon(
              onPressed: () => NavigationController.navigateToTab(1),
              icon: const Icon(Iconsax.cup_copy, size: 17),
              label: const Text('Browse All Challenges'),
            ),
          ],
        ),
      );
    });
  }
}

class _StatusMeta {
  const _StatusMeta({
    required this.label,
    required this.color,
    required this.icon,
  });

  final String label;
  final Color color;
  final IconData icon;
}

class _InfoPill extends StatelessWidget {
  const _InfoPill({
    required this.icon,
    required this.label,
    required this.color,
    required this.dark,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.18 : 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _ScheduleLine extends StatelessWidget {
  const _ScheduleLine({
    required this.icon,
    required this.label,
    required this.value,
    required this.dark,
    this.valueColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool dark;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(
          icon,
          size: 16,
          color: dark ? AppColors.darkGrey : AppColors.textSecondary,
        ),
        const SizedBox(width: 8),
        Text(
          '$label:',
          style: TextStyle(
            fontSize: 13,
            color: dark ? AppColors.darkGrey : AppColors.textSecondary,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: valueColor ??
                  (dark ? AppColors.white : const Color(0xFF0F172A)),
            ),
          ),
        ),
      ],
    );
  }
}
