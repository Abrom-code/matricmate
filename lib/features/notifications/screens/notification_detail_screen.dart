import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:matricmate/common/widgets/appbar/modern_appbar.dart';
import 'package:matricmate/common/widgets/loaders/circular_loading.dart';
import 'package:matricmate/data/repositories/challenge/challenge_repository.dart';
import 'package:matricmate/features/challenges/controllers/challenge_home_controller.dart';
import 'package:matricmate/features/challenges/models/challenge_model.dart';
import 'package:matricmate/features/notifications/controllers/notifications_controller.dart';
import 'package:matricmate/features/notifications/models/notification_model.dart';
import 'package:matricmate/features/notifications/screens/widgets/notification_body_text.dart';
import 'package:matricmate/features/notifications/services/notification_link_parser.dart';
import 'package:matricmate/features/notifications/services/notification_navigator.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/routes/app_routes.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/helpers/helper_functions.dart';
import 'package:matricmate/utils/helpers/test_access_helper.dart';

class NotificationDetailScreen extends StatefulWidget {
  const NotificationDetailScreen({
    super.key,
    required this.notification,
    this.initialChallenge,
  });

  final AppNotification notification;
  final LeaderboardChallengeModel? initialChallenge;

  @override
  State<NotificationDetailScreen> createState() =>
      _NotificationDetailScreenState();
}

class _NotificationDetailScreenState extends State<NotificationDetailScreen> {
  bool _isNavigating = false;
  LeaderboardChallengeModel? _loadedChallenge;

  AppNotification get notification => widget.notification;

  List<NotificationLink> get _actionLinks =>
      NotificationLinkParser.extractAllLinks(
        notification.body,
        payload: notification.payload,
      );

  String get _paymentStatus => notification.payload['status']?.toString() ?? '';

  bool get _isApproved =>
      notification.type == 'payment' && _paymentStatus == 'active';

  bool get _isRejected =>
      notification.type == 'payment' && _paymentStatus == 'rejected';

  bool get _isChallengeNotification =>
      notification.type == 'challenge' ||
      notification.type == 'challenge_round' ||
      notification.type == 'challenge_reward' ||
      notification.payload.containsKey('challenge_id');

  bool get _isPilotExamNotification =>
      notification.isPilotExam || _actionLinks.any((l) => l.isPilotExam);

  bool get _isChallengeClosed {
    if (notification.type == 'challenge_reward') return true;
    final payloadStatus =
        notification.payload['status']?.toString().toLowerCase();
    if (payloadStatus == 'closed' || payloadStatus == 'archived') return true;
    if (_loadedChallenge != null) {
      return _loadedChallenge!.isClosed || _loadedChallenge!.isArchived;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _loadedChallenge = widget.initialChallenge;
    if (_loadedChallenge == null && _isChallengeNotification) {
      _fetchChallengeIfPresent();
    }
  }

  String? get _resolvedChallengeId {
    final fromPayload = notification.payload['challenge_id']?.toString() ??
        notification.payload['id']?.toString();
    if (fromPayload != null && fromPayload.trim().isNotEmpty) {
      return fromPayload.trim();
    }
    return _actionLinks
        .firstWhereOrNull((l) => l.challengeId != null)
        ?.challengeId;
  }

  Future<void> _fetchChallengeIfPresent() async {
    final challengeId = _resolvedChallengeId;
    if (challengeId != null &&
        challengeId.isNotEmpty &&
        _isChallengeNotification) {
      if (Get.isRegistered<ChallengeHomeController>()) {
        _loadedChallenge =
            ChallengeHomeController.instance.findChallengeById(challengeId);
      }

      if (_loadedChallenge != null) return;

      try {
        final fetched = await ChallengeRepository().fetchChallengeById(challengeId);
        if (fetched != null && mounted) {
          setState(() {
            _loadedChallenge = fetched;
          });
        }
      } catch (_) {}
    }
  }

  _TypeVisuals get _visuals {
    if (_isApproved) {
      return const _TypeVisuals(
        icon: Icons.verified_rounded,
        color: Color(0xFF10B981),
        typeName: 'Payment Approved',
      );
    }
    if (_isRejected) {
      return const _TypeVisuals(
        icon: Icons.cancel_rounded,
        color: Color(0xFFEF4444),
        typeName: 'Payment Issue',
      );
    }

    if (_isChallengeNotification) {
      return _TypeVisuals(
        icon: Icons.emoji_events_rounded,
        color: _isChallengeClosed
            ? const Color(0xFFD97706)
            : const Color(0xFF2563EB),
        typeName: _isChallengeClosed
            ? 'Challenge Completed'
            : 'Challenge / Competition',
      );
    }

    switch (notification.type) {
      case 'payment':
        return const _TypeVisuals(
          icon: Icons.account_balance_wallet_rounded,
          color: Color(0xFFF59E0B),
          typeName: 'Payment Update',
        );
      case 'new_content':
        if (_isPilotExamNotification) {
          return const _TypeVisuals(
            icon: Icons.assignment_turned_in_rounded,
            color: Color(0xFF0D9488),
            typeName: 'Pilot Exam',
          );
        }
        final isTest = notification.payload.containsKey('test_id');
        return _TypeVisuals(
          icon: Icons.menu_book_rounded,
          color: const Color(0xFF0284C7),
          typeName: isTest ? 'New Test Available' : 'New Content',
        );
      default:
        if (_isPilotExamNotification) {
          return const _TypeVisuals(
            icon: Icons.assignment_turned_in_rounded,
            color: Color(0xFF0D9488),
            typeName: 'Pilot Exam',
          );
        }
        return const _TypeVisuals(
          icon: Icons.campaign_rounded,
          color: AppColors.primary,
          typeName: 'Announcement',
        );
    }
  }

  Future<void> _handleAction() async {
    if (_isNavigating) return;
    setState(() => _isNavigating = true);

    try {
      if (_isChallengeNotification) {
        final targetChallengeId = _resolvedChallengeId ?? _loadedChallenge?.id;
        if (targetChallengeId != null && targetChallengeId.isNotEmpty) {
          Get.toNamed(
            Routes.challengeDetail,
            arguments: {
              'challenge_id': targetChallengeId,
              if (_loadedChallenge != null) 'challenge': _loadedChallenge,
              'title': _loadedChallenge?.title ?? notification.title,
            },
          );
          return;
        }
        await NotificationTestOpener.open({
          ...notification.payload,
          if (targetChallengeId != null) 'challenge_id': targetChallengeId,
        });
        return;
      }

      switch (notification.type) {
        case 'payment':
          if (_isApproved || TestAccessHelper.isCurrentUserPremium) {
            Get.until((route) => route.isFirst);
          } else {
            TestAccessHelper.openPremiumRoute(
              route: Routes.paymentVerification,
            );
          }
          break;
        case 'new_content':
          await NotificationTestOpener.open(notification.payload);
          break;
        default:
          Get.back();
          break;
      }
    } finally {
      if (mounted) setState(() => _isNavigating = false);
    }
  }

  void _deleteAndPop(BuildContext context) {
    NotificationsController.instance.deleteOne(notification.id);
    Get.back();

    final navContext = Get.context;
    if (navContext != null) {
      final messenger = ScaffoldMessenger.maybeOf(navContext);
      if (messenger != null) {
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            content: const Text('Notification deleted'),
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
            dismissDirection: DismissDirection.horizontal,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            action: SnackBarAction(
              label: 'Undo',
              textColor: const Color(0xFF5EEAD4),
              onPressed: () {
                messenger.hideCurrentSnackBar();
                NotificationsController.instance.undoDeleteOne();
              },
            ),
          ),
        );

        // Explicit auto-dismiss timer ensures SnackBar closes even when
        // Android accessibility services force duration to Duration(days: 1)
        Timer(const Duration(seconds: 4), () {
          messenger.hideCurrentSnackBar();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppHelperFunctions.isDark(context);
    final visuals = _visuals;
    final formattedDate =
        DateFormat('EEEE, MMM d, yyyy · hh:mm a').format(notification.createdAt);

    return Scaffold(
      backgroundColor: dark ? AppColors.dark : const Color(0xFFF8FAFC),
      appBar: ModernAppbarWithBuilder(
        title: 'Notification',
        showBackArrow: true,
        subtitleBuilder: (_) => Text(
          visuals.typeName,
          style: const TextStyle(
            color: Color(0xFFD1FAE5),
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Delete notification',
            icon: const Icon(Icons.delete_outline_rounded, color: Colors.white),
            onPressed: () => _deleteAndPop(context),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Top Header Card ──────────────────────────────────────
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                color: dark ? AppColors.darkCard : AppColors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: dark ? AppColors.darkBorder : const Color(0xFFE2E8F0),
                  width: 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.25 : 0.05),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      // Icon squircle
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: visuals.color.withValues(
                            alpha: dark ? 0.22 : 0.12,
                          ),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: visuals.color.withValues(
                              alpha: dark ? 0.35 : 0.25,
                            ),
                            width: 1.2,
                          ),
                        ),
                        child: Center(
                          child: Icon(
                            visuals.icon,
                            size: 24,
                            color: visuals.color,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),

                      // Type label & date
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              visuals.typeName,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: visuals.color,
                                letterSpacing: 0.2,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              formattedDate,
                              style: TextStyle(
                                fontSize: 12,
                                color: dark
                                    ? AppColors.darkGrey
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),

                      if (_isApproved)
                        _Badge(
                          label: 'Active',
                          color: const Color(0xFF10B981),
                          dark: dark,
                        )
                      else if (_isRejected)
                        _Badge(
                          label: 'Rejected',
                          color: const Color(0xFFEF4444),
                          dark: dark,
                        ),
                    ],
                  ),

                  const SizedBox(height: 16),
                  Divider(
                    height: 1,
                    thickness: 0.8,
                    color: dark
                        ? Colors.white.withValues(alpha: 0.08)
                        : const Color(0xFFF1F5F9),
                  ),
                  const SizedBox(height: 14),

                  // Title
                  NotificationBodyText(
                    text: notification.title,
                    payload: notification.payload,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      height: 1.3,
                      color: dark ? AppColors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // ── Rejection Reason Banner (if applicable) ───────────────
            if (_isRejected &&
                notification.payload['rejection_reason'] != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withValues(
                    alpha: dark ? 0.14 : 0.08,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: const Color(0xFFEF4444).withValues(
                      alpha: dark ? 0.3 : 0.2,
                    ),
                    width: 1.2,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      size: 20,
                      color: Color(0xFFEF4444),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Reason for Rejection',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFEF4444),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            notification.payload['rejection_reason'].toString(),
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.4,
                              color: dark
                                  ? const Color(0xFFFCA5A5)
                                  : const Color(0xFFDC2626),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // ── Body Message Card ────────────────────────────────────
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: dark ? AppColors.darkCard : AppColors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: dark ? AppColors.darkBorder : const Color(0xFFE2E8F0),
                  width: 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.2 : 0.04),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'MESSAGE',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1,
                      color:
                          dark ? AppColors.darkGrey : AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  NotificationBodyText(
                    text: notification.body,
                    payload: notification.payload,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.6,
                      color: dark
                          ? const Color(0xFFE2E8F0)
                          : const Color(0xFF334155),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 24),

            // ── Action Button ─────────────────────────────────────────
            Obx(() {
              // Track reactive user subscription changes so buttons update live
              if (Get.isRegistered<UserController>()) {
                UserController.instance.user.value;
                UserController.instance.isAdmin.value;
              }
              final isAlreadyPremium = TestAccessHelper.isCurrentUserPremium;
              final visibleLinks = isAlreadyPremium
                  ? _actionLinks.where((l) => !l.isPremiumUpgrade).toList()
                  : _actionLinks;

              if (notification.type == 'new_content' &&
                  !notification.isPilotExam &&
                  (notification.payload.containsKey('test_id') ||
                      notification.payload.containsKey('test_type'))) {
                return SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    onPressed: _isNavigating ? null : _handleAction,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0284C7),
                      foregroundColor: Colors.white,
                      side: const BorderSide(
                        color: Color(0xFF0284C7),
                        width: 1.5,
                      ),
                      disabledBackgroundColor:
                          const Color(0xFF0284C7).withValues(alpha: 0.7),
                      disabledForegroundColor: Colors.white70,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: _isNavigating
                        ? const AppCircularButtonLoading(color: Colors.white)
                        : const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.play_arrow_rounded, size: 22),
                              SizedBox(width: 8),
                              Text(
                                'Start Test',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                  ),
                );
              }

              final extraLinks = visibleLinks
                  .where((l) => l.isPremiumUpgrade || l.isPilotExam)
                  .toList();

              if (_isChallengeNotification) {
                return Column(
                  children: [
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: _isNavigating ? null : _handleAction,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          foregroundColor: Colors.white,
                          side: const BorderSide(
                            color: Color(0xFF2563EB),
                            width: 1.5,
                          ),
                          disabledBackgroundColor:
                              const Color(0xFF2563EB).withValues(alpha: 0.7),
                          disabledForegroundColor: Colors.white70,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: _isNavigating
                            ? const AppCircularButtonLoading(color: Colors.white)
                            : const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.emoji_events_rounded, size: 20),
                                  SizedBox(width: 8),
                                  Text(
                                    'Open Challenge',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                    for (final link in extraLinks) ...[
                      const SizedBox(height: 10),
                      _buildActionButton(link, isPrimary: false, dark: dark),
                    ],
                  ],
                );
              }

              if (notification.type == 'payment') {
                final effectivelyApproved = _isApproved || isAlreadyPremium;
                return Column(
                  children: [
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: _isNavigating ? null : _handleAction,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: effectivelyApproved
                              ? const Color(0xFF10B981)
                              : _isRejected
                                  ? const Color(0xFFEF4444)
                                  : const Color(0xFFF59E0B),
                          foregroundColor: Colors.white,
                          side: BorderSide(
                            color: effectivelyApproved
                                ? const Color(0xFF10B981)
                                : _isRejected
                                    ? const Color(0xFFEF4444)
                                    : const Color(0xFFF59E0B),
                            width: 1.5,
                          ),
                          disabledBackgroundColor: (effectivelyApproved
                                  ? const Color(0xFF10B981)
                                  : _isRejected
                                      ? const Color(0xFFEF4444)
                                      : const Color(0xFFF59E0B))
                              .withValues(alpha: 0.7),
                          disabledForegroundColor: Colors.white70,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: _isNavigating
                            ? const AppCircularButtonLoading(color: Colors.white)
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    effectivelyApproved
                                        ? Icons.bolt_rounded
                                        : Icons.account_balance_wallet_rounded,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    effectivelyApproved
                                        ? 'Explore Features'
                                        : _isRejected
                                            ? 'Retry Payment'
                                            : 'Check Status',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                    for (final link in extraLinks) ...[
                      const SizedBox(height: 10),
                      _buildActionButton(link, isPrimary: false, dark: dark),
                    ],
                  ],
                );
              }

              if (visibleLinks.isNotEmpty) {
                return Column(
                  children: [
                    for (int i = 0; i < visibleLinks.length; i++) ...[
                      if (i > 0) const SizedBox(height: 10),
                      _buildActionButton(
                        visibleLinks[i],
                        isPrimary: i == 0,
                        dark: dark,
                      ),
                    ],
                  ],
                );
              }

              return const SizedBox.shrink();
            }),

            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButton(
    NotificationLink link, {
    required bool isPrimary,
    required bool dark,
  }) {
    final isPremium = link.isPremiumUpgrade;
    final isPilot = link.isPilotExam;
    final isChallenge = link.isChallenge;
    final isTelegram = link.isTelegram;
    final isPlayStore = link.isPlayStore;
    final isContact = link.isContactOrSupport;

    final bgColor = isPremium
        ? const Color(0xFFD97706)
        : (isPilot
            ? const Color(0xFF0D9488)
            : (isChallenge
                ? const Color(0xFF2563EB)
                : (isTelegram
                    ? const Color(0xFF0284C7)
                    : (isPlayStore
                        ? const Color(0xFF10B981)
                        : (isPrimary
                            ? AppColors.primary
                            : (dark
                                ? const Color(0xFF1E293B)
                                : const Color(0xFFF1F5F9)))))));
    final fgColor = (isPremium ||
            isPilot ||
            isChallenge ||
            isTelegram ||
            isPlayStore ||
            isPrimary)
        ? Colors.white
        : (dark ? const Color(0xFFE2E8F0) : AppColors.primary);
    final borderColor = isPremium
        ? const Color(0xFFD97706)
        : (isPilot
            ? const Color(0xFF0D9488)
            : (isChallenge
                ? const Color(0xFF2563EB)
                : (isTelegram
                    ? const Color(0xFF0284C7)
                    : (isPlayStore
                        ? const Color(0xFF10B981)
                        : (isPrimary
                            ? AppColors.primary
                            : (dark
                                ? AppColors.darkBorder
                                : const Color(0xFFCBD5E1)))))));

    return SizedBox(
      width: double.infinity,
      height: 50,
      child: ElevatedButton(
        onPressed: () => NotificationLinkParser.launchLink(link.url),
        style: ElevatedButton.styleFrom(
          backgroundColor: bgColor,
          foregroundColor: fgColor,
          side: BorderSide(
            color: borderColor,
            width: 1.5,
          ),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (isPremium)
              const Icon(Icons.workspace_premium_rounded, size: 20)
            else if (isPilot)
              const Icon(Icons.assignment_turned_in_rounded, size: 20)
            else if (isChallenge)
              const Icon(Icons.emoji_events_rounded, size: 20)
            else if (isTelegram)
              Transform.rotate(
                angle: -25 * (3.141592653589793 / 180),
                child: const Icon(Icons.send_rounded, size: 20),
              )
            else if (isPlayStore)
              const Icon(Icons.system_update_rounded, size: 20)
            else if (isContact)
              const Icon(Icons.support_agent_rounded, size: 20)
            else
              Icon(
                Icons.open_in_new_rounded,
                size: 20,
                color: fgColor,
              ),
            const SizedBox(width: 8),
            Text(
              link.actionButtonLabel,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: fgColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TypeVisuals {
  final IconData icon;
  final Color color;
  final String typeName;
  const _TypeVisuals({
    required this.icon,
    required this.color,
    required this.typeName,
  });
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.label,
    required this.color,
    required this.dark,
  });
  final String label;
  final Color color;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.22 : 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: color.withValues(alpha: dark ? 0.4 : 0.25),
          width: 1,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
