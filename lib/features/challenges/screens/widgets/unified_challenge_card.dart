import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:matricmate/common/widgets/loaders/circular_loading.dart';
import 'package:matricmate/features/challenges/constants/challenge_colors.dart';
import 'package:matricmate/features/challenges/controllers/challenge_card_controller.dart';
import 'package:matricmate/features/challenges/models/challenge_model.dart';
import 'package:matricmate/features/challenges/screens/challenge_attempt_screen.dart';
import 'package:matricmate/features/challenges/screens/challenge_practice_screen.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/helpers/challenge_access_helper.dart';
import 'package:matricmate/utils/helpers/helper_functions.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';

/// Unified expandable card representing Live, Upcoming, Submitted, Ended, or Draft challenges
/// while preserving MatricET's light/dark palette and primary teal accents.
class UnifiedChallengeCard extends StatefulWidget {
  const UnifiedChallengeCard({
    super.key,
    required this.challenge,
    required this.ctrl,
    required this.dark,
  });

  final LeaderboardChallengeModel challenge;
  final ChallengeCardController ctrl;
  final bool dark;

  @override
  State<UnifiedChallengeCard> createState() => _UnifiedChallengeCardState();
}

class _UnifiedChallengeCardState extends State<UnifiedChallengeCard> {
  /// Null until the user manually toggles expansion so auto-live transitions stay automatic.
  bool? _manualExpanded;

  bool _isCardExpanded({
    required bool isLive,
    required bool isDone,
    required bool isDraft,
  }) {
    if (_manualExpanded != null) return _manualExpanded!;
    return (isLive && !isDone) || isDraft;
  }

  void _toggleExpanded(bool currentExpanded) {
    setState(() => _manualExpanded = !currentExpanded);
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final now = widget.ctrl.now.value;
      final ch = widget.challenge;
      final dark = widget.dark;

      final isDraft = ch.isDraft;
      final isLive = ch.isLive;
      final isScheduled = ch.isScheduled;
      final isClosed = ch.isClosed || ch.isArchived;

      final isDone = widget.ctrl.isAttemptedOrPracticed(
        ch.id,
        setId: ch.setId,
      );
      final isInProg = widget.ctrl.isInProgress(ch.id) ||
          (ch.setId.isNotEmpty && widget.ctrl.isInProgress(ch.setId));
      final isDown = widget.ctrl.isDownloaded(ch.id, setId: ch.setId);
      final isBusy = widget.ctrl.isDownloading[ch.id] == true;
      final isReviewing = widget.ctrl.isOpeningReview[ch.id] == true;

      final canAccess = widget.ctrl.canAccess(ch);
      final isPending = UserController.instance.user.value.isPending;
      final isAdmin = UserController.instance.isAdmin.value;

      final isActiveHighlight = isLive && !isDone;
      final isExpanded = _isCardExpanded(
        isLive: isLive,
        isDone: isDone,
        isDraft: isDraft,
      );

      final durationMins = ch.durationMinutes > 0
          ? ch.durationMinutes
          : (ch.durationSeconds / 60).round();

      // Card styling: highlighted current-app teal accent for live rounds, neutral card otherwise
      final Decoration decoration = isActiveHighlight
          ? BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: dark
                    ? const [Color(0xFF0E2926), AppColors.darkCard]
                    : const [Color(0xFFF0FDFA), AppColors.white],
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: AppColors.primary.withValues(alpha: dark ? 0.72 : 0.60),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: dark ? 0.20 : 0.12),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            )
          : BoxDecoration(
              color: dark ? AppColors.darkCard : AppColors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: dark ? AppColors.darkBorder : const Color(0xFFE2E8F0),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: dark
                      ? Colors.black.withValues(alpha: 0.24)
                      : const Color(0xFF64748B).withValues(alpha: 0.06),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
            );

      return AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: decoration,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Header Row (tappable accordion trigger) ─────────────────
            InkWell(
              onTap: () => _toggleExpanded(isExpanded),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Left rounded square status icon (Live, Scheduled, Submitted, Ended, Draft)
                    _StatusBadgeIcon(
                      isDraft: isDraft,
                      isLive: isLive,
                      isDone: isDone,
                      isScheduled: isScheduled,
                      dark: dark,
                    ),
                    const SizedBox(width: 12),

                    // Center title + compact meta row
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  ch.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: dark
                                        ? Colors.white
                                        : AppColors.textPrimary,
                                    height: 1.25,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: AnimatedRotation(
                                  turns: isExpanded ? 0.5 : 0.0,
                                  duration: const Duration(milliseconds: 200),
                                  child: Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 20,
                                    color: dark
                                        ? Colors.white60
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          _MetaRow(
                            challenge: ch,
                            durationMins: durationMins,
                            canAccess: canAccess,
                            isCompletedStyle: isClosed || isDone,
                            participantCount: widget.ctrl.getParticipantCount(ch.id),
                            dark: dark,
                            onLockTap: () => widget.ctrl.onChallengeTapped(ch),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── Upcoming Countdown Strip (always shown when Scheduled) ──
            if (isScheduled && ch.startsAt != null)
              _UpcomingCountdownStrip(
                startsAt: ch.startsAt!,
                now: now,
                dark: dark,
              ),

            // ── Expandable Accordion Body ───────────────────────────────
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeInOut,
              alignment: Alignment.topCenter,
              child: isExpanded
                  ? _buildExpandedContent(
                      context: context,
                      now: now,
                      ch: ch,
                      dark: dark,
                      isDraft: isDraft,
                      isLive: isLive,
                      isScheduled: isScheduled,
                      isClosed: isClosed,
                      isDone: isDone,
                      isInProg: isInProg,
                      isDown: isDown,
                      isBusy: isBusy,
                      isReviewing: isReviewing,
                      canAccess: canAccess,
                      isPending: isPending,
                      isAdmin: isAdmin,
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildExpandedContent({
    required BuildContext context,
    required DateTime now,
    required LeaderboardChallengeModel ch,
    required bool dark,
    required bool isDraft,
    required bool isLive,
    required bool isScheduled,
    required bool isClosed,
    required bool isDone,
    required bool isInProg,
    required bool isDown,
    required bool isBusy,
    required bool isReviewing,
    required bool canAccess,
    required bool isPending,
    required bool isAdmin,
  }) {
    if (isDraft && isAdmin) {
      return _buildAdminDraftTray(context, ch, dark, isLive);
    }

    if (isLive && !isDone) {
      return _buildLiveHeroTray(
        ch: ch,
        now: now,
        dark: dark,
        canAccess: canAccess,
        isPending: isPending,
        isInProg: isInProg,
      );
    }

    if (isScheduled) {
      return _buildScheduledTray(
        ch: ch,
        dark: dark,
        canAccess: canAccess,
        isPending: isPending,
        isAdmin: isAdmin,
      );
    }

    if (isDone) {
      return _buildSubmittedTray(
        context: context,
        ch: ch,
        dark: dark,
        isClosed: isClosed,
        isDown: isDown,
        isBusy: isBusy,
        isReviewing: isReviewing,
        canAccess: canAccess,
        isPending: isPending,
      );
    }

    // Ended / Closed / Archived (not yet attempted/practiced)
    return _buildEndedTray(
      context: context,
      ch: ch,
      dark: dark,
      isDown: isDown,
      isBusy: isBusy,
      canAccess: canAccess,
      isPending: isPending,
    );
  }

  Widget _buildLiveHeroTray({
    required LeaderboardChallengeModel ch,
    required DateTime now,
    required bool dark,
    required bool canAccess,
    required bool isPending,
    required bool isInProg,
  }) {
    final targetTime = ch.endsAt ?? ch.startsAt;
    final remaining = targetTime != null
        ? targetTime.difference(now)
        : Duration.zero;
    final countdownStr = _formatClockCountdown(remaining);
    final muted = dark ? Colors.white60 : AppColors.textSecondary;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Divider(
            height: 1,
            color: dark ? Colors.white10 : const Color(0xFFE2E8F0),
          ),
          const SizedBox(height: 12),

          _buildLiveCtaButton(
            ch: ch,
            canAccess: canAccess,
            isPending: isPending,
            isInProg: isInProg,
          ),

          const SizedBox(height: 10),

          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.access_time_rounded, size: 14, color: muted),
                        const SizedBox(width: 5),
                        Text(
                          'Closes in  ',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: muted,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          countdownStr,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: dark ? AppColors.teal : AppColors.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (ch.shouldShowLeaderboard) ...[
                const SizedBox(width: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => ChallengeAccessHelper.openLeaderboard(
                    challengeId: ch.id,
                    challengeTitle: ch.title,
                    audience: ch.audience,
                  ),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Text(
                      'View rankings →',
                      style: TextStyle(
                        color: AppColors.amber,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLiveCtaButton({
    required LeaderboardChallengeModel ch,
    required bool canAccess,
    required bool isPending,
    required bool isInProg,
  }) {
    if (!canAccess) {
      return _ProLockButton(
        height: 42,
        fullWidth: true,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        isPending: isPending,
        onPressed: () => widget.ctrl.onChallengeTapped(ch),
      );
    }

    if (widget.ctrl.isOffline.value) {
      return SizedBox(
        width: double.infinity,
        height: 42,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.grey.shade600,
            foregroundColor: Colors.white,
            side: BorderSide.none,
            elevation: 0,
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: () => ToastHelper.warning(
            'Live challenges require an internet connection.',
          ),
          child: const FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.wifi_off_rounded, size: 15, color: Colors.white),
                SizedBox(width: 6),
                Text(
                  'Needs Internet',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    height: 1.1,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      height: 42,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          side: BorderSide.none,
          elevation: 0,
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: () => widget.ctrl.onChallengeTapped(ch),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.play_arrow_rounded, size: 18, color: Colors.white),
              const SizedBox(width: 6),
              Text(
                isInProg ? 'Resume' : 'Join Challenge',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAdminDraftTray(
    BuildContext context,
    LeaderboardChallengeModel ch,
    bool dark,
    bool isLive,
  ) {
    final publishFg = dark
        ? const Color(0xFF34D399)
        : const Color(0xFF059669);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: Column(
        children: [
          Divider(
            height: 1,
            color: dark ? Colors.white10 : const Color(0xFFE2E8F0),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 42,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ChallengeColors.accent,
                      foregroundColor: Colors.white,
                      side: BorderSide.none,
                      elevation: 0,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => widget.ctrl.onChallengeTapped(ch),
                    icon: const Icon(
                      Icons.visibility_outlined,
                      size: 16,
                      color: Colors.white,
                    ),
                    label: const Text(
                      'Preview',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 42,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: dark
                          ? ChallengeColors.completed.withValues(alpha: 0.15)
                          : ChallengeColors.completedTintLight,
                      foregroundColor: publishFg,
                      side: BorderSide(
                        color: ChallengeColors.completed.withValues(alpha: 0.5),
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () {
                      AppHelperFunctions.showAppDialog(
                        context,
                        'Publish Challenge?',
                        'This challenge will be verified and published for students nationwide.',
                        () async {
                          Get.back();
                          await widget.ctrl.verifyAndPublishChallenge(ch.id);
                        },
                        okText: 'Publish Now',
                        cancelText: 'Cancel',
                        icon: Icons.verified_rounded,
                        iconColor: ChallengeColors.completed,
                      );
                    },
                    icon: Icon(
                      Icons.verified_rounded,
                      size: 16,
                      color: publishFg,
                    ),
                    label: Text(
                      'Publish Now',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: publishFg,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildScheduledTray({
    required LeaderboardChallengeModel ch,
    required bool dark,
    required bool canAccess,
    required bool isPending,
    required bool isAdmin,
  }) {
    final schedFg = dark
        ? const Color(0xFF60A5FA)
        : ChallengeColors.scheduled;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: !canAccess
          ? _ProLockButton(
              height: 42,
              fullWidth: true,
              isPending: isPending,
              onPressed: () => widget.ctrl.onChallengeTapped(ch),
            )
          : SizedBox(
              width: double.infinity,
              height: 42,
              child: isAdmin
                  ? ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: ChallengeColors.accent,
                        foregroundColor: Colors.white,
                        side: BorderSide.none,
                        elevation: 0,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => widget.ctrl.onChallengeTapped(ch),
                      icon: const Icon(
                        Icons.visibility_outlined,
                        size: 16,
                        color: Colors.white,
                      ),
                      label: const Text(
                        'Preview Questions',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                          height: 1.1,
                        ),
                      ),
                    )
                  : OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: dark
                            ? ChallengeColors.scheduled.withValues(alpha: 0.14)
                            : ChallengeColors.scheduledTintLight,
                        foregroundColor: schedFg,
                        side: BorderSide(
                          color: ChallengeColors.scheduled.withValues(alpha: 0.35),
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => widget.ctrl.onChallengeTapped(ch),
                      icon: Icon(
                        Icons.notifications_outlined,
                        size: 16,
                        color: schedFg,
                      ),
                      label: Text(
                        'Scheduled',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: schedFg,
                          height: 1.1,
                        ),
                      ),
                    ),
            ),
    );
  }

  Widget _buildSubmittedTray({
    required BuildContext context,
    required LeaderboardChallengeModel ch,
    required bool dark,
    required bool isClosed,
    required bool isDown,
    required bool isBusy,
    required bool isReviewing,
    required bool canAccess,
    required bool isPending,
  }) {
    final manageButton = isClosed
        ? Padding(
            padding: const EdgeInsets.only(left: 4),
            child: IconButton(
              tooltip: 'Manage challenge',
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  widget.ctrl.showChallengeManageSheet(context, ch),
              icon: Icon(
                Icons.more_vert_rounded,
                size: 18,
                color: dark ? Colors.white60 : AppColors.textSecondary,
              ),
            ),
          )
        : const SizedBox.shrink();

    final standingsButton = ch.shouldShowLeaderboard
        ? TextButton.icon(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: AppColors.amber,
            ),
            onPressed: () => ChallengeAccessHelper.openLeaderboard(
              challengeId: ch.id,
              challengeTitle: ch.title,
              audience: ch.audience,
            ),
            icon: const Icon(
              Icons.leaderboard_rounded,
              size: 15,
              color: AppColors.amber,
            ),
            label: const Text(
              'Standings',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.amber,
              ),
            ),
          )
        : null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Divider(
            height: 1,
            color: dark ? Colors.white10 : const Color(0xFFE2E8F0),
          ),
          const SizedBox(height: 12),

          if (!canAccess)
            Row(
              children: [
                Expanded(
                  child: _ProLockButton(
                    height: 42,
                    fullWidth: true,
                    isPending: isPending,
                    onPressed: () => widget.ctrl.onChallengeTapped(ch),
                  ),
                ),
                manageButton,
              ],
            )
          else if (isClosed && !isDown)
            Row(
              children: [
                if (standingsButton != null) ...[
                  standingsButton,
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        side: BorderSide.none,
                        elevation: 0,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 0,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: isBusy
                          ? null
                          : () => widget.ctrl.downloadChallenge(ch),
                      icon: isBusy
                          ? const SizedBox.shrink()
                          : const Icon(
                              Icons.download_rounded,
                              size: 17,
                              color: Colors.white,
                            ),
                      label: isBusy
                          ? const AppCircularButtonLoading(color: Colors.white)
                          : const Text(
                              'Download',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                                height: 1.1,
                              ),
                            ),
                    ),
                  ),
                ),
                manageButton,
              ],
            )
          else ...[
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        side: const BorderSide(
                          color: AppColors.primary,
                          width: 1.2,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: isReviewing
                          ? null
                          : () => widget.ctrl.openCompletedChallenge(ch),
                      icon: isReviewing
                          ? const SizedBox.shrink()
                          : Icon(
                              ch.canReviewQuestions
                                  ? Icons.visibility_outlined
                                  : Icons.lock_clock_outlined,
                              size: 16,
                              color: AppColors.primary,
                            ),
                      label: isReviewing
                          ? const AppCircularButtonLoading(
                              color: AppColors.primary,
                            )
                          : Text(
                              ch.canReviewQuestions
                                  ? 'Review'
                                  : 'Review when closed',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primary,
                                height: 1.1,
                              ),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        side: BorderSide.none,
                        elevation: 0,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => Get.to(
                        () => ChallengeAttemptScreen(
                          challengeId: ch.id,
                          title: ch.title,
                          audience: ch.audience,
                          durationMinutes: ch.durationMinutes,
                          setId: ch.setId,
                          isRedo: true,
                        ),
                      ),
                      icon: const Icon(
                        Icons.replay_rounded,
                        size: 16,
                        color: Colors.white,
                      ),
                      label: const Text(
                        'Redo',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                          height: 1.1,
                        ),
                      ),
                    ),
                  ),
                ),
                manageButton,
              ],
            ),
            if (standingsButton != null) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: standingsButton,
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildEndedTray({
    required BuildContext context,
    required LeaderboardChallengeModel ch,
    required bool dark,
    required bool isDown,
    required bool isBusy,
    required bool canAccess,
    required bool isPending,
  }) {
    final Widget mainAction;
    if (!canAccess) {
      mainAction = _ProLockButton(
        height: 42,
        isPending: isPending,
        onPressed: () => widget.ctrl.onChallengeTapped(ch),
      );
    } else if (!isDown) {
      mainAction = SizedBox(
        height: 42,
        child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            side: BorderSide.none,
            elevation: 0,
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: isBusy ? null : () => widget.ctrl.downloadChallenge(ch),
          icon: isBusy
              ? const SizedBox.shrink()
              : const Icon(
                  Icons.download_rounded,
                  size: 17,
                  color: Colors.white,
                ),
          label: isBusy
              ? const AppCircularButtonLoading(color: Colors.white)
              : const Text(
                  'Download',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                    height: 1.1,
                  ),
                ),
        ),
      );
    } else {
      mainAction = SizedBox(
        height: 42,
        child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            side: BorderSide.none,
            elevation: 0,
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: () => Get.to(
            () => ChallengePracticeScreen(
              challengeId: ch.id,
              title: ch.title,
              setId: ch.setId,
            ),
          ),
          icon: const Icon(
            Icons.menu_book_rounded,
            size: 16,
            color: Colors.white,
          ),
          label: const Text(
            'Practice',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: Colors.white,
              height: 1.1,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Divider(
            height: 1,
            color: dark ? Colors.white10 : const Color(0xFFE2E8F0),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (ch.shouldShowLeaderboard) ...[
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: AppColors.amber,
                  ),
                  onPressed: () => ChallengeAccessHelper.openLeaderboard(
                    challengeId: ch.id,
                    challengeTitle: ch.title,
                    audience: ch.audience,
                  ),
                  icon: const Icon(Icons.leaderboard_rounded, size: 15),
                  label: const Text(
                    'Standings',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(child: mainAction),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Manage challenge',
                visualDensity: VisualDensity.compact,
                onPressed: () =>
                    widget.ctrl.showChallengeManageSheet(context, ch),
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 18,
                  color: dark ? Colors.white60 : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _formatClockCountdown(Duration diff) {
    final totalSec = diff.isNegative ? 0 : diff.inSeconds;
    final days = totalSec ~/ 86400;
    final hours = (totalSec % 86400) ~/ 3600;
    final minutes = (totalSec % 3600) ~/ 60;
    final seconds = totalSec % 60;

    final h = hours.toString().padLeft(2, '0');
    final m = minutes.toString().padLeft(2, '0');
    final s = seconds.toString().padLeft(2, '0');

    return days > 0 ? '${days}d ${h}h ${m}m ${s}s' : '$h:$m:$s';
  }
}

class _StatusBadgeIcon extends StatelessWidget {
  const _StatusBadgeIcon({
    required this.isDraft,
    required this.isLive,
    required this.isDone,
    required this.isScheduled,
    required this.dark,
  });

  final bool isDraft;
  final bool isLive;
  final bool isDone;
  final bool isScheduled;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    late final String label;
    late final IconData icon;
    late final Color bg;
    late final Color fg;
    Color? borderColor;

    if (isDraft) {
      label = 'Draft';
      icon = Icons.edit_note_rounded;
      fg = const Color(0xFFD97706);
      bg = fg.withValues(alpha: dark ? 0.22 : 0.14);
      borderColor = fg.withValues(alpha: dark ? 0.35 : 0.22);
    } else if (isLive && !isDone) {
      label = 'Live';
      icon = Icons.bolt_rounded;
      fg = Colors.white;
      bg = ChallengeColors.live;
    } else if (isDone) {
      label = 'Submitted';
      icon = Icons.task_alt_rounded;
      fg = dark ? const Color(0xFF34D399) : const Color(0xFF059669);
      bg = ChallengeColors.completed.withValues(alpha: dark ? 0.22 : 0.12);
      borderColor = ChallengeColors.completed.withValues(
        alpha: dark ? 0.35 : 0.22,
      );
    } else if (isScheduled) {
      label = 'Upcoming';
      icon = Icons.schedule_rounded;
      fg = dark ? const Color(0xFF60A5FA) : ChallengeColors.scheduled;
      bg = ChallengeColors.scheduled.withValues(alpha: dark ? 0.22 : 0.12);
      borderColor = ChallengeColors.scheduled.withValues(
        alpha: dark ? 0.35 : 0.22,
      );
    } else {
      label = 'Ended';
      icon = Icons.history_rounded;
      fg = dark ? Colors.white70 : const Color(0xFF64748B);
      bg = dark ? Colors.white10 : const Color(0xFFF1F5F9);
      borderColor = (dark ? Colors.white24 : const Color(0xFFCBD5E1));
    }

    return Tooltip(
      message: label,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: borderColor != null ? Border.all(color: borderColor) : null,
        ),
        child: Icon(icon, size: 22, color: fg),
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.challenge,
    required this.durationMins,
    required this.canAccess,
    required this.isCompletedStyle,
    required this.participantCount,
    required this.dark,
    required this.onLockTap,
  });

  final LeaderboardChallengeModel challenge;
  final int durationMins;
  final bool canAccess;
  final bool isCompletedStyle;
  final int participantCount;
  final bool dark;
  final VoidCallback onLockTap;

  @override
  Widget build(BuildContext context) {
    final mutedColor = dark ? Colors.white60 : AppColors.textSecondary;
    final divColor = dark ? Colors.white24 : const Color(0xFFCBD5E1);
    final metaStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: mutedColor,
    );
    final qCount = challenge.questionCount;

    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.access_time_rounded, size: 13.5, color: mutedColor),
            const SizedBox(width: 4),
            Text('$durationMins mins', style: metaStyle),
          ],
        ),
        if (isCompletedStyle) ...[
          if (qCount > 0) ...[
            Text('|', style: TextStyle(color: divColor, fontSize: 12)),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.quiz_outlined, size: 13.5, color: mutedColor),
                const SizedBox(width: 4),
                Text(
                  '$qCount ${qCount == 1 ? 'question' : 'questions'}',
                  style: metaStyle,
                ),
              ],
            ),
          ],
        ] else ...[
          Text('|', style: TextStyle(color: divColor, fontSize: 12)),
          if (!canAccess && challenge.isPremium)
            InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: onLockTap,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.lock_rounded,
                    size: 13.5,
                    color: AppColors.amber,
                  ),
                  const SizedBox(width: 4),
                  Text('joined', style: metaStyle),
                ],
              ),
            )
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.people_outline_rounded, size: 14, color: mutedColor),
                const SizedBox(width: 4),
                Text('$participantCount joined', style: metaStyle),
              ],
            ),
        ],
      ],
    );
  }
}

class _UpcomingCountdownStrip extends StatelessWidget {
  const _UpcomingCountdownStrip({
    required this.startsAt,
    required this.now,
    required this.dark,
  });

  final DateTime startsAt;
  final DateTime now;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final diff = startsAt.difference(now);
    final clockText = _UnifiedChallengeCardState._formatClockCountdown(diff);
    final muted = dark ? Colors.white60 : AppColors.textSecondary;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(
          height: 1,
          color: dark ? Colors.white10 : const Color(0xFFE2E8F0),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.access_time_rounded, size: 14, color: muted),
              const SizedBox(width: 6),
              Text(
                'Starts in  ',
                style: TextStyle(
                  fontSize: 12.5,
                  color: muted,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    clockText,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: dark ? AppColors.teal : AppColors.primary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ProLockButton extends StatelessWidget {
  const _ProLockButton({
    required this.height,
    required this.isPending,
    required this.onPressed,
    this.padding,
    this.fullWidth = false,
  });

  final double height;
  final bool isPending;
  final VoidCallback onPressed;
  final EdgeInsetsGeometry? padding;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final bg = isPending ? const Color(0xFFD97706) : Colors.amber.shade700;
    return SizedBox(
      width: fullWidth ? double.infinity : null,
      height: height,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: Colors.white,
          side: BorderSide.none,
          elevation: 0,
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: padding ??
              const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: onPressed,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isPending ? Icons.hourglass_top_rounded : Icons.lock_rounded,
                size: 15,
                color: Colors.white,
              ),
              const SizedBox(width: 6),
              Text(
                isPending ? 'Verifying' : 'Unlock (Pro)',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
