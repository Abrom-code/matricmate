import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:matricmate/data/database/database_service.dart';
import 'package:matricmate/data/repositories/challenge/challenge_repository.dart';
import 'package:matricmate/features/challenges/controllers/challenge_archive_controller.dart';
import 'package:matricmate/features/challenges/controllers/challenge_home_controller.dart';
import 'package:matricmate/features/challenges/models/challenge_model.dart';
import 'package:matricmate/features/challenges/screens/challenge_attempt_screen.dart';
import 'package:matricmate/features/challenges/screens/challenge_practice_screen.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/routes/app_routes.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Immutable snapshot of local and remote attempt state used to prevent
/// status flicker between ended/unattempted and submitted/completed icons.
class AttemptStateSnapshot {
  const AttemptStateSnapshot({
    required this.deleted,
    required this.attempted,
    required this.inProgress,
    required this.scores,
  });

  final Set<String> deleted;
  final Set<String> attempted;
  final Set<String> inProgress;
  final Map<String, Map<String, int>> scores;
}

/// Shared controller contract consumed by [UnifiedChallengeCard] across both
/// [ChallengeHomeScreen] and [ChallengeArchiveScreen].
abstract class ChallengeCardController {
  Rx<DateTime> get now;
  RxBool get isOffline;
  RxMap<String, bool> get isDownloading;
  RxMap<String, bool> get isOpeningReview;

  bool canAccess(LeaderboardChallengeModel challenge);
  bool isAttemptedOrPracticed(String challengeId, {String? setId});
  bool isInProgress(String challengeId);
  bool isDownloaded(String challengeId, {String? setId});
  int getParticipantCount(String challengeId);

  Future<void> downloadChallenge(LeaderboardChallengeModel challenge);
  Future<void> openCompletedChallenge(LeaderboardChallengeModel challenge);
  Future<void> showChallengeManageSheet(
    BuildContext context,
    LeaderboardChallengeModel challenge,
  );
  Future<void> verifyAndPublishChallenge(String challengeId);
  void onChallengeTapped(LeaderboardChallengeModel challenge);

  static String _submittedCacheKey(String userId) =>
      'cached_submitted_challenge_ids_${userId.trim()}';

  /// Persists a newly submitted challenge ID immediately so subsequent loads
  /// know it is completed even before remote sync finishes.
  static Future<void> persistSubmittedId(
    String userId,
    String challengeId,
  ) async {
    final cleanUid = userId.trim();
    final cleanCid = challengeId.trim();
    if (cleanUid.isEmpty || cleanCid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _submittedCacheKey(cleanUid);
      final current = (prefs.getStringList(key) ?? const <String>[]).toSet();
      if (current.add(cleanCid)) {
        await prefs.setStringList(key, current.toList());
      }
    } catch (_) {}
  }

  /// Loads deleted, local practice, cached submitted, and (when online) server
  /// attempt states without clearing previously known submitted IDs mid-flight.
  static Future<AttemptStateSnapshot> loadAttemptStates({
    required DatabaseService db,
    required ChallengeRepository repo,
    required bool checkOnline,
    required String userId,
    Set<String> existingAttempted = const {},
    SharedPreferences? prefsOverride,
  }) async {
    final deleted = await db.getDeletedChallengeIds();
    final local = await db.getCompletedPracticeChallengeIds();
    final scores = await db.getChallengePracticeScores();

    final cleanUid = userId.trim();
    final cachedSubmitted = <String>{};
    final localInProg = <String>{};

    try {
      final prefs = prefsOverride ?? await SharedPreferences.getInstance();
      if (cleanUid.isNotEmpty) {
        final stored = prefs.getStringList(_submittedCacheKey(cleanUid));
        if (stored != null) {
          cachedSubmitted.addAll(stored.where((id) => id.isNotEmpty));
        }
      }

      for (final k in prefs.getKeys()) {
        if (k.startsWith('challenge_in_progress_') &&
            prefs.getBool(k) == true) {
          final cid = k.substring('challenge_in_progress_'.length);
          if (cid.isNotEmpty) localInProg.add(cid);
        }
      }
    } catch (_) {}

    final cachedAndLocalAttempted =
        {...existingAttempted, ...local, ...cachedSubmitted}.difference(deleted);

    if (!checkOnline || cleanUid.isEmpty) {
      return AttemptStateSnapshot(
        deleted: deleted,
        attempted: cachedAndLocalAttempted,
        inProgress: localInProg
            .difference(deleted)
            .difference(cachedAndLocalAttempted),
        scores: scores,
      );
    }

    try {
      final result = await repo.fetchUserChallengeAttemptIds(cleanUid);
      final submitted = result['submitted'] ?? <String>{};
      final remoteInProg = result['inProgress'] ?? <String>{};

      try {
        final prefs = prefsOverride ?? await SharedPreferences.getInstance();
        await prefs.setStringList(
          _submittedCacheKey(cleanUid),
          submitted.toList(),
        );
      } catch (_) {}

      final mergedAttempted = {...local, ...submitted}.difference(deleted);
      final mergedInProg =
          {...localInProg, ...remoteInProg}
              .difference(deleted)
              .difference(mergedAttempted);

      return AttemptStateSnapshot(
        deleted: deleted,
        attempted: mergedAttempted,
        inProgress: mergedInProg,
        scores: scores,
      );
    } catch (_) {
      return AttemptStateSnapshot(
        deleted: deleted,
        attempted: cachedAndLocalAttempted,
        inProgress: localInProg
            .difference(deleted)
            .difference(cachedAndLocalAttempted),
        scores: scores,
      );
    }
  }

  /// Broadcasts challenge completion to [ChallengeHomeController] and all active
  /// [ChallengeArchiveController] instances so cards flip to Submitted/Completed
  /// immediately upon return without requiring a manual reload.
  static void notifyChallengeCompleted({
    required String challengeId,
    String? setId,
    int? questionCount,
    int? score,
    int? totalQuestions,
    bool markDownloaded = false,
  }) {
    void updateDownloads(RxSet<String> downloadedIds) {
      if (!markDownloaded) return;
      downloadedIds.add(challengeId);
      if (setId != null && setId.isNotEmpty) downloadedIds.add(setId);
      downloadedIds.refresh();
    }

    if (Get.isRegistered<ChallengeHomeController>()) {
      final hCtrl = ChallengeHomeController.instance;
      hCtrl.markAttemptedOrPracticed(
        challengeId,
        setId: setId,
        questionCount: questionCount,
        score: score,
        totalQuestions: totalQuestions,
      );
      updateDownloads(hCtrl.downloadedIds);
    }

    ChallengeArchiveController.forEachActive((aCtrl) {
      aCtrl.markAttemptedOrPracticed(
        challengeId,
        setId: setId,
        questionCount: questionCount,
        score: score,
        totalQuestions: totalQuestions,
      );
      updateDownloads(aCtrl.downloadedIds);
    });
  }

  /// Resolves locally known question counts keyed by challenge/set ID from
  /// downloaded SQLite bundles and saved practice results.
  static Future<Map<String, int>> loadLocalQuestionCounts({
    required DatabaseService db,
    Map<String, Map<String, int>>? practiceScores,
  }) async {
    final counts = <String, int>{};
    try {
      final sqlCounts = await db.getDownloadedChallengeQuestionCounts();
      counts.addAll(sqlCounts);
    } catch (_) {}

    try {
      final scores = practiceScores ?? await db.getChallengePracticeScores();
      for (final entry in scores.entries) {
        final total = entry.value['total_questions'] ?? 0;
        if (total > 0 && (counts[entry.key] ?? 0) == 0) {
          counts[entry.key] = total;
        }
      }
    } catch (_) {}
    return counts;
  }

  /// Fills missing (`<= 0`) [LeaderboardChallengeModel.questionCount] values
  /// using [localCounts] and then non-zero counts in [fallbackChallenges].
  static List<LeaderboardChallengeModel> enrichQuestionCounts(
    Iterable<LeaderboardChallengeModel> challenges, {
    required Map<String, int> localCounts,
    Iterable<LeaderboardChallengeModel> fallbackChallenges = const [],
  }) {
    final resolvedByKey = <String, int>{...localCounts};
    for (final c in fallbackChallenges) {
      if (c.questionCount <= 0) continue;
      if (c.id.isNotEmpty) {
        resolvedByKey.putIfAbsent(c.id, () => c.questionCount);
      }
      if (c.setId.isNotEmpty) {
        resolvedByKey.putIfAbsent(c.setId, () => c.questionCount);
      }
    }

    return challenges.map((c) {
      if (c.questionCount > 0) return c;
      final resolved =
          resolvedByKey[c.id] ??
          (c.setId.isNotEmpty ? resolvedByKey[c.setId] : null) ??
          0;
      return resolved > 0 ? c.copyWith(questionCount: resolved) : c;
    }).toList();
  }

  /// Patches any matching entry whose `questionCount <= 0` when [questionCount]
  /// becomes known locally (e.g., on download or review open).
  static List<LeaderboardChallengeModel> patchQuestionCount(
    Iterable<LeaderboardChallengeModel> items, {
    required String challengeId,
    String? setId,
    required int questionCount,
  }) {
    if (questionCount <= 0) return items.toList();
    return items.map((c) {
      if (c.questionCount > 0) return c;
      final matchesId = c.id == challengeId || c.setId == challengeId;
      final matchesSet =
          setId != null &&
          setId.isNotEmpty &&
          (c.id == setId || c.setId == setId);
      return (matchesId || matchesSet)
          ? c.copyWith(questionCount: questionCount)
          : c;
    }).toList();
  }

  /// Returns whether any item in [after] gained a different `questionCount`
  /// compared to [before].
  static bool questionCountsChanged(
    List<LeaderboardChallengeModel> before,
    List<LeaderboardChallengeModel> after,
  ) {
    if (before.length != after.length) return true;
    for (var i = 0; i < before.length; i++) {
      if (before[i].id != after[i].id ||
          before[i].questionCount != after[i].questionCount) {
        return true;
      }
    }
    return false;
  }

  /// Sorts challenges consistently:
  /// 1. Live & uncompleted (closing soonest first)
  /// 2. Scheduled / Upcoming (starting soonest first)
  /// 3. Live & already submitted
  /// 4. Drafts (Admin)
  /// 5. Ended / Closed (newest first)
  static List<LeaderboardChallengeModel> sortChallenges(
    Iterable<LeaderboardChallengeModel> source, {
    required bool Function(LeaderboardChallengeModel) isCompleted,
  }) {
    int priority(LeaderboardChallengeModel c) {
      final done = isCompleted(c);
      if (c.isLive && !done) return 0;
      if (c.isScheduled) return 1;
      if (c.isLive && done) return 2;
      if (c.isDraft) return 3;
      return 4;
    }

    final items = List<LeaderboardChallengeModel>.from(source);
    items.sort((a, b) {
      final pA = priority(a);
      final pB = priority(b);
      if (pA != pB) return pA.compareTo(pB);

      if (pA == 0 || pA == 2) {
        if (a.endsAt != null && b.endsAt != null) {
          final cmp = a.endsAt!.compareTo(b.endsAt!);
          if (cmp != 0) return cmp;
        } else if (a.endsAt != null) {
          return -1;
        } else if (b.endsAt != null) {
          return 1;
        }
      } else if (pA == 1) {
        if (a.startsAt != null && b.startsAt != null) {
          final cmp = a.startsAt!.compareTo(b.startsAt!);
          if (cmp != 0) return cmp;
        } else if (a.startsAt != null) {
          return -1;
        } else if (b.startsAt != null) {
          return 1;
        }
      } else if (pA == 4) {
        final dateA = a.endsAt ?? a.createdAt;
        final dateB = b.endsAt ?? b.createdAt;
        final cmp = dateB.compareTo(dateA);
        if (cmp != 0) return cmp;
      }

      return b.createdAt.compareTo(a.createdAt);
    });
    return items;
  }

  /// Human-readable countdown used in upcoming toast feedback.
  static String formatCountdown(DateTime target, DateTime now) {
    final diff = target.difference(now);
    if (diff.isNegative) return 'Starting now...';

    final days = diff.inDays;
    final hours = diff.inHours % 24;
    final minutes = diff.inMinutes % 60;
    final seconds = diff.inSeconds % 60;

    if (days > 0) {
      return '${days}d ${hours}h ${minutes}m ${seconds}s';
    } else if (hours > 0) {
      return '${hours}h ${minutes}m ${seconds}s';
    } else if (minutes > 0) {
      return '${minutes}m ${seconds}s';
    } else {
      return '${seconds}s';
    }
  }

  /// Shared tap handler for navigating into attempt, practice, preview, or paywall.
  static void handleCardTap({
    required LeaderboardChallengeModel challenge,
    required bool canAccess,
    required bool isCompleted,
    required DateTime now,
    required Future<void> Function() onOpenCompleted,
  }) {
    if (!canAccess) {
      if (UserController.instance.user.value.isPending) {
        Get.toNamed(Routes.paymentVerification);
        return;
      }
      Get.toNamed(Routes.premium);
      return;
    }

    if (isCompleted) {
      onOpenCompleted();
      return;
    }

    final isAdmin = UserController.instance.isAdmin.value;

    if (challenge.isLive) {
      if (isAdmin && challenge.isDraft) {
        Get.to(
          () => ChallengePracticeScreen(
            challengeId: challenge.id,
            title: '${challenge.title} (Admin Preview)',
            setId: challenge.setId,
            isDraft: true,
          ),
        );
        return;
      }
      Get.to(
        () => ChallengeAttemptScreen(
          challengeId: challenge.id,
          title: challenge.title,
          audience: challenge.audience,
          endsAt: challenge.endsAt,
          durationMinutes: challenge.durationMinutes,
          setId: challenge.setId,
        ),
      );
    } else if (challenge.isScheduled || challenge.isDraft) {
      if (isAdmin) {
        Get.to(
          () => ChallengePracticeScreen(
            challengeId: challenge.id,
            title: '${challenge.title} (Admin Preview)',
            setId: challenge.setId,
            isDraft: challenge.isDraft,
          ),
        );
        return;
      }
      if (challenge.startsAt != null) {
        ToastHelper.info(
          'Opens in ${formatCountdown(challenge.startsAt!, now)}. Get ready!',
        );
      } else {
        ToastHelper.info('This challenge has not started yet.');
      }
    } else if (challenge.isClosed || challenge.isArchived) {
      Get.to(
        () => ChallengePracticeScreen(
          challengeId: challenge.id,
          title: challenge.title,
          setId: challenge.setId,
        ),
      );
    }
  }
}
