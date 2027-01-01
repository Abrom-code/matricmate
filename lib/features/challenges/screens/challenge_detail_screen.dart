import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:iconsax_flutter/iconsax_flutter.dart';
import 'package:matricmate/common/widgets/appbar/modern_appbar.dart';
import 'package:matricmate/common/widgets/appbar/reactive_refresh_button.dart';
import 'package:matricmate/common/widgets/loaders/circular_loading.dart';
import 'package:matricmate/controllers/navigation_controller.dart';
import 'package:matricmate/data/repositories/challenge/challenge_repository.dart';
import 'package:matricmate/features/challenges/controllers/challenge_home_controller.dart';
import 'package:matricmate/features/challenges/models/challenge_model.dart';
import 'package:matricmate/features/challenges/screens/widgets/available_challenge_card.dart';
import 'package:matricmate/features/challenges/screens/widgets/completed_challenge_card.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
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
      final isClosedOrArchived = ch.isClosed || ch.isArchived;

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
          ],
        ),
      );
    });
  }
}
