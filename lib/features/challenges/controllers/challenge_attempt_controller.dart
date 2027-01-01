import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:matricmate/common/widgets/loaders/full_screen_loader.dart';
import 'package:matricmate/controllers/navigation_controller.dart';
import 'package:matricmate/data/database/database_service.dart';
import 'package:matricmate/features/challenges/controllers/challenge_archive_controller.dart';
import 'package:matricmate/features/challenges/controllers/challenge_card_controller.dart';
import 'package:matricmate/features/challenges/controllers/challenge_home_controller.dart';
import 'package:matricmate/data/repositories/challenge/challenge_repository.dart';
import 'package:matricmate/features/challenges/models/challenge_question_model.dart';
import 'package:matricmate/features/exam/models/passage_model.dart';
import 'package:matricmate/features/challenges/screens/challenge_practice_screen.dart';
import 'package:matricmate/features/challenges/screens/challenge_review_screen.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/helpers/challenge_access_helper.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';

class ChallengeAttemptController extends GetxController
    with WidgetsBindingObserver {
  ChallengeAttemptController({
    required this.challengeId,
    required this.title,
    this.audience,
    this.endsAt,
    this.setId,
    this.isRedo = false,
    int? durationMinutes,
  }) {
    if (durationMinutes != null && durationMinutes > 0) {
      durationSeconds = durationMinutes * 60;
    }
    startedAt = DateTime.now();
    _updateRemainingSeconds();
  }

  final String challengeId;
  final String title;
  final String? audience;
  final String? setId;
  final bool isRedo;

  final _repo = ChallengeRepository();

  final isLoading = true.obs;
  final isSubmitting = false.obs;
  final questions = <ChallengeQuestionModel>[].obs;
  final currentIndex = 0.obs;

  // Selected answers: { question_id: selected_choice_text }
  final userAnswers = <String, String>{}.obs;

  String? attemptId;
  int durationSeconds = 3600;
  DateTime? startedAt;
  DateTime? endsAt;

  final remainingSeconds = 0.obs;
  Timer? _timer;
  int _timeSpentSeconds = 0;
  bool _isPaused = false;
  bool _isCompletedOrSubmitted = false;

  // ── Passage States ──────────────────────────────────────────────────────────
  final isFullScreenPassage = false.obs;
  final isPassageHidden = false.obs;
  final textScale = 1.0.obs;

  void increaseTextScale() =>
      textScale.value < 1.4 ? textScale.value += 0.1 : null;
  void decreaseTextScale() =>
      textScale.value > 0.8 ? textScale.value -= 0.1 : null;
  void togglePassage() => isPassageHidden.value = !isPassageHidden.value;
  void togglePassageSize() =>
      isFullScreenPassage.value = !isFullScreenPassage.value;

  ChallengeQuestionModel? get currentQ =>
      questions.isNotEmpty && currentIndex.value < questions.length
          ? questions[currentIndex.value]
          : null;

  PassageModel? get currentPassage => currentQ?.passage;

  int get totalQuestions => questions.length;
  int get answeredCount => userAnswers.length;
  double get progress =>
      totalQuestions > 0 ? answeredCount / totalQuestions : 0.0;

  String get formattedRemainingTime {
    final secs = remainingSeconds.value;
    final mins = secs ~/ 60;
    final s = secs % 60;
    return '${mins.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  void onInit() {
    super.onInit();
    WidgetsBinding.instance.addObserver(this);
    startChallenge();
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    pauseTimer();
    super.onClose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      pauseTimer();
    } else if (state == AppLifecycleState.resumed) {
      resumeTimer();
    }
  }

  Future<void> startChallenge() async {
    isLoading.value = true;
    try {
      if (isRedo) {
        List<ChallengeQuestionModel> loaded = [];
        final rows = await DatabaseService.instance.getDownloadedChallengeQuestions(
          challengeId,
          setId: setId,
        );
        if (rows.isNotEmpty) {
          loaded = rows.map((r) => ChallengeQuestionModel.fromJson(r)).toList();
        } else {
          loaded = await _repo.fetchQuestionsForReview(challengeId, setId: setId);
        }

        final fullList = <ChallengeQuestionModel>[];
        for (final q in loaded) {
          if (q.passageId != null && q.passage == null) {
            final p = await _repo.getPassage(q.passageId);
            fullList.add(q.copyWith(passage: p));
          } else {
            fullList.add(q);
          }
        }
        questions.value = fullList;
        userAnswers.clear();
        _timeSpentSeconds = 0;
        currentIndex.value = 0;
        _startTimer();
        return;
      }

      final userId = await UserController.instance.ensureAuthenticatedUserId();
      if (userId.isEmpty) {
        throw 'Session expired. Please log in again.';
      }
      final data = await _repo.startAttempt(
        challengeId: challengeId,
        userId: userId,
      );

      attemptId = data['attempt_id'];
      durationSeconds = data['duration_seconds'] ?? 3600;
      startedAt = data['started_at'];
      endsAt = data['ends_at'];
      questions.value = data['questions'] ?? [];

      // Fallback: If questions are empty (e.g. on resume), check local SQLite and review questions
      if (questions.isEmpty) {
        final localRows =
            await DatabaseService.instance.getDownloadedChallengeQuestions(
          challengeId,
          setId: setId,
        );
        if (localRows.isNotEmpty) {
          questions.value =
              localRows.map((r) => ChallengeQuestionModel.fromJson(r)).toList();
        } else {
          final fallback =
              await _repo.fetchQuestionsForReview(challengeId, setId: setId);
          if (fallback.isNotEmpty) {
            questions.value = fallback;
          }
        }
      }

      // Cache loaded questions locally into SQLite so subsequent resumes are instant
      if (questions.isNotEmpty) {
        try {
          await DatabaseService.instance.insertDownloadedChallengeBundle({
            'id': challengeId,
            'challenge_id': challengeId,
            'set_id': setId ?? challengeId,
            'title': title,
            'audience': audience ?? '',
            'questions': questions.map((q) => q.toJson()).toList(),
          });
        } catch (_) {}
      }

      _markStatusInProgress();

      // Restore existing answers if resuming an ongoing attempt
      try {
        final existing = await _repo.fetchUserAttempt(
          challengeId: challengeId,
          userId: userId,
        );
        if (existing != null && existing['user_answers'] is Map) {
          final map = existing['user_answers'] as Map;
          for (final e in map.entries) {
            if (e.key != null && e.value != null) {
              userAnswers[e.key.toString()] = e.value.toString();
            }
          }
        }
      } catch (_) {}

      // Restore from local SQLite practice result if local had any answers
      try {
        final localResult =
            await DatabaseService.instance.getChallengePracticeResult(challengeId);
        if (localResult != null && localResult['user_answers'] != null) {
          final rawAns = localResult['user_answers'];
          final map = rawAns is String ? jsonDecode(rawAns) : rawAns;
          if (map is Map) {
            for (final e in map.entries) {
              if (e.key != null && e.value != null) {
                userAnswers.putIfAbsent(e.key.toString(), () => e.value.toString());
              }
            }
          }
        }
      } catch (_) {}

      // Restore active time spent if resuming
      try {
        final prefs = await SharedPreferences.getInstance();
        final savedTime = prefs.getInt('challenge_time_spent_$challengeId');
        if (savedTime != null && savedTime > 0) {
          _timeSpentSeconds = savedTime;
        } else {
          final localResult =
              await DatabaseService.instance.getChallengePracticeResult(challengeId);
          if (localResult != null && localResult['time_spent_seconds'] != null) {
            final t = (localResult['time_spent_seconds'] as num?)?.toInt() ?? 0;
            if (t > 0) _timeSpentSeconds = t;
          }
        }
      } catch (_) {}

      // Restore last question position where user left off
      try {
        final prefs = await SharedPreferences.getInstance();
        final savedIdx = prefs.getInt('last_q_index_$challengeId');
        if (savedIdx != null && savedIdx >= 0 && savedIdx < questions.length) {
          currentIndex.value = savedIdx;
        } else if (userAnswers.isNotEmpty) {
          final firstUnanswered = questions.indexWhere(
            (q) => !userAnswers.containsKey(q.id),
          );
          if (firstUnanswered != -1) {
            currentIndex.value = firstUnanswered;
          } else {
            currentIndex.value =
                (questions.length - 1).clamp(0, questions.length - 1);
          }
        }
      } catch (_) {}

      _updateRemainingSeconds();
      _startTimer();
    } catch (e) {
      Get.back();
      final msg = e.toString().toLowerCase();
      if (msg.contains('already_submitted') ||
          msg.contains('invalid_or_completed_attempt') ||
          msg.contains('already completed')) {
        _isCompletedOrSubmitted = true;
        unawaited(_clearChallengeProgress());
        ChallengeCardController.notifyChallengeCompleted(
          challengeId: challengeId,
          setId: setId,
          questionCount: questions.isNotEmpty ? questions.length : null,
        );
        ToastHelper.info(
          'You have already completed this challenge.',
        );
        NavigationController.navigateToTab(1);
      } else if (msg.contains('challenge_not_started') ||
          msg.contains('not_open_yet')) {
        ToastHelper.info(
          'This challenge has not started yet. Check the countdown on the Challenges tab.',
        );
        NavigationController.navigateToTab(1);
      } else if (msg.contains('challenge_ended') ||
          msg.contains('challenge_closed') ||
          msg.contains('challenge_not_active')) {
        ToastHelper.info(
          'This challenge round has ended. You can practice it now.',
        );
        Get.to(
          () => ChallengePracticeScreen(challengeId: challengeId, title: title),
        );
      } else if (msg.contains('premium_required')) {
        NavigationController.navigateToTab(1);
      } else if (msg.contains('stream_not_eligible') ||
          msg.contains('audience_mismatch')) {
        ToastHelper.warning('This challenge is not available for your stream.');
        NavigationController.navigateToTab(1);
      } else {
        AppExceptionHandler.handleResponse(e);
      }
    } finally {
      isLoading.value = false;
    }
  }

  void _updateRemainingSeconds() {
    int remaining = durationSeconds - _timeSpentSeconds;

    // Hard cutoff: clamp to challenge window closing time (endsAt, e.g., 4:00 PM) for live attempts
    if (!isRedo && endsAt != null) {
      final secondsUntilClose = endsAt!.difference(DateTime.now()).inSeconds;
      if (secondsUntilClose < remaining) {
        remaining = secondsUntilClose;
      }
    }

    if (remaining <= 0) {
      remainingSeconds.value = 0;
      _timer?.cancel();
      _onTimeExpired();
    } else {
      remainingSeconds.value = remaining;
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _isPaused = false;
    _updateRemainingSeconds();

    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_isPaused || isSubmitting.value) return;

      _timeSpentSeconds++;
      _updateRemainingSeconds();

      // Periodically persist active time spent every 5 seconds to ensure zero data loss
      if (_timeSpentSeconds % 5 == 0) {
        _saveActiveTimeSpent();
      }
    });
  }

  /// Pauses time counting when the user leaves the challenge or background the app.
  void pauseTimer() {
    if (_isPaused) return;
    _isPaused = true;
    _timer?.cancel();
    _timer = null;
    if (_isCompletedOrSubmitted || isSubmitting.value) return;
    _saveActiveTimeSpent();
    _markStatusInProgress();
  }

  /// Resumes time counting when the user returns to the challenge.
  void resumeTimer() {
    if (isSubmitting.value || _isCompletedOrSubmitted) return;
    _isPaused = false;
    _startTimer();
  }

  void _markStatusInProgress() {
    if (isRedo || _isCompletedOrSubmitted || isSubmitting.value) return;
    if (Get.isRegistered<ChallengeHomeController>()) {
      ChallengeHomeController.instance.markInProgress(challengeId);
    }
    ChallengeArchiveController.forEachActive((aCtrl) {
      aCtrl.markInProgress(challengeId);
    });
  }

  Future<void> _saveActiveTimeSpent() async {
    if (isRedo || _isCompletedOrSubmitted || isSubmitting.value) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('challenge_time_spent_$challengeId', _timeSpentSeconds);
      await prefs.setBool('challenge_in_progress_$challengeId', true);

      await DatabaseService.instance.saveChallengePracticeResult(
        challengeId: challengeId,
        score: 0,
        totalQuestions: totalQuestions,
        userAnswers: Map<String, String>.from(userAnswers),
        timeSpentSeconds: _timeSpentSeconds,
      );
    } catch (_) {}
  }

  Future<void> _clearChallengeProgress() async {
    if (isRedo) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('challenge_time_spent_$challengeId');
      await prefs.remove('challenge_in_progress_$challengeId');
      await prefs.remove('last_q_index_$challengeId');
    } catch (_) {}
    if (Get.isRegistered<ChallengeHomeController>()) {
      ChallengeHomeController.instance.clearInProgress(challengeId);
    }
    ChallengeArchiveController.forEachActive((aCtrl) {
      aCtrl.clearInProgress(challengeId);
    });
  }

  void _onTimeExpired() {
    if (isSubmitting.value) return;
    if (Get.isDialogOpen ?? false) {
      Get.back();
    }
    if (Get.isBottomSheetOpen ?? false) {
      Get.back();
    }
    ToastHelper.warning('Time is up! Submitting your attempt...');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      submitAttempt(isAutoExpire: true);
    });
  }

  Future<void> _saveLastQuestionIndex(int index) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('last_q_index_$challengeId', index);
    } catch (_) {}
  }

  void selectChoice(String questionId, String choice) {
    if (userAnswers[questionId] == choice) return;

    userAnswers[questionId] = choice;
    if (!isRedo) {
      _saveLastQuestionIndex(currentIndex.value);
      _saveActiveTimeSpent();

      // Save locally to SQLite immediately — zero network latency, 100% crash/offline safe
      DatabaseService.instance.saveChallengePracticeResult(
        challengeId: challengeId,
        score: 0,
        totalQuestions: totalQuestions,
        userAnswers: Map<String, String>.from(userAnswers),
        timeSpentSeconds: _timeSpentSeconds,
      ).catchError((_) {});
    }
  }

  void nextQuestion() {
    if (currentIndex.value < totalQuestions - 1) {
      currentIndex.value++;
      _saveLastQuestionIndex(currentIndex.value);
    }
  }

  void prevQuestion() {
    if (currentIndex.value > 0) {
      currentIndex.value--;
      _saveLastQuestionIndex(currentIndex.value);
    }
  }

  void goToQuestion(int index) {
    if (index >= 0 && index < totalQuestions) {
      currentIndex.value = index;
      _saveLastQuestionIndex(index);
    }
  }

  Future<void> submitAttempt({bool isAutoExpire = false}) async {
    if (isSubmitting.value || (!isRedo && attemptId == null)) return;

    // Ensure any ongoing dialog/modal pop route transition has settled
    await WidgetsBinding.instance.endOfFrame;
    if (isSubmitting.value) return;

    isSubmitting.value = true;
    _timer?.cancel();
    await _clearChallengeProgress();

    AppFullScreenLoader.openLoadingDialog(
      isAutoExpire
          ? 'Time is up! Submitting attempt...'
          : (isRedo ? 'Calculating redo results...' : 'Submitting challenge attempt...'),
    );

    try {
      if (isRedo) {
        int correctCount = 0;
        for (final q in questions) {
          final ans = userAnswers[q.id];
          if (ans != null && ans.isNotEmpty) {
            final parsedIdx = int.tryParse(q.correctChoice);
            if (parsedIdx != null && parsedIdx >= 0 && parsedIdx < q.choices.length) {
              final sIdx = int.tryParse(ans);
              if (sIdx == parsedIdx || ans == q.choices[parsedIdx]) {
                correctCount++;
                continue;
              }
            }
            if (ans == q.correctChoice) correctCount++;
          }
        }

        try {
          final db = DatabaseService.instance;
          await db.saveChallengePracticeResult(
            challengeId: challengeId,
            score: correctCount,
            totalQuestions: totalQuestions,
            userAnswers: Map<String, String>.from(userAnswers),
            timeSpentSeconds: _timeSpentSeconds,
          );
        } catch (_) {}

        AppFullScreenLoader.stopLoading();
        await Future.delayed(const Duration(milliseconds: 100));
        await WidgetsBinding.instance.endOfFrame;

        Get.off(
          () => ChallengeReviewScreen(
            title: title,
            questions: questions.toList(),
            userAnswers: Map<String, String>.from(userAnswers),
            score: correctCount,
            timeSpentSeconds: _timeSpentSeconds,
            challengeId: challengeId,
            audience: audience,
            isRedo: true,
            isLive: false,
          ),
        );
        return;
      }

      // 0. Pre-save answers locally to SQLite to ensure zero data loss
      try {
        final db = DatabaseService.instance;
        await db.saveChallengePracticeResult(
          challengeId: challengeId,
          score: 0,
          totalQuestions: totalQuestions,
          userAnswers: Map<String, String>.from(userAnswers),
          timeSpentSeconds: _timeSpentSeconds,
        );
      } catch (_) {}

      // 1. Batch sync all local answers to guarantee 100% data integrity even after network glitches
      await _repo.batchSubmitAnswers(
        attemptId: attemptId!,
        answers: userAnswers,
      );

      // 2. Finalize submission and get scored results
      final res = await _repo.submitAttempt(
        attemptId: attemptId!,
        totalTimeSeconds: _timeSpentSeconds,
      );

      final score = (res['score'] as num?)?.toInt() ?? 0;
      final rawQuestions = res['questions'];
      List<ChallengeQuestionModel> reviewQuestions = [];
      if (rawQuestions is List && rawQuestions.isNotEmpty) {
        reviewQuestions = rawQuestions
            .map(
              (q) => ChallengeQuestionModel.fromJson(q as Map<String, dynamic>),
            )
            .toList();
      } else {
        try {
          reviewQuestions = await _repo.fetchQuestionsForReview(challengeId);
        } catch (_) {
          reviewQuestions = questions.toList();
        }
      }

      // 3. Auto-cache attempt results and questions locally to SQLite for instant offline review
      try {
        final db = DatabaseService.instance;
        await db.saveChallengePracticeResult(
          challengeId: challengeId,
          score: score,
          totalQuestions: reviewQuestions.length,
          userAnswers: Map<String, String>.from(userAnswers),
          timeSpentSeconds: _timeSpentSeconds,
        );

        if (reviewQuestions.isNotEmpty) {
          final isDown = await db.isChallengeDownloaded(challengeId);
          if (!isDown) {
            await db.insertDownloadedChallengeBundle({
              'id': challengeId,
              'challenge_id': challengeId,
              'title': title,
              'audience': audience ?? 'both',
              'questions': reviewQuestions.map((q) => q.toJson()).toList(),
            });
          }
        }
      } catch (_) {}

      AppFullScreenLoader.stopLoading();
      await Future.delayed(const Duration(milliseconds: 100));
      await WidgetsBinding.instance.endOfFrame;

      _isCompletedOrSubmitted = true;

      try {
        final submittedCount =
            reviewQuestions.isNotEmpty ? reviewQuestions.length : questions.length;
        ChallengeCardController.notifyChallengeCompleted(
          challengeId: challengeId,
          setId: setId,
          questionCount: submittedCount,
          score: score,
          totalQuestions: reviewQuestions.isNotEmpty ? reviewQuestions.length : null,
          markDownloaded: reviewQuestions.isNotEmpty,
        );
      } catch (_) {}

      final isChallengeLive = !isRedo &&
          ((endsAt != null && DateTime.now().isBefore(endsAt!)) ||
              (Get.isRegistered<ChallengeHomeController>() &&
                  ChallengeHomeController.instance.availableChallenges
                      .any((c) => c.id == challengeId && c.isLive)));

      // 4. Show completion feedback and transition to review screen or leaderboard
      if (reviewQuestions.isEmpty) {
        ToastHelper.success(
          'Attempt submitted! Question review will be unlocked once this challenge closes.',
        );
        ChallengeAccessHelper.openLeaderboard(
          challengeId: challengeId,
          challengeTitle: title,
          audience: audience,
          userScore: score,
          userTimeSeconds: _timeSpentSeconds,
          replace: true,
        );
      } else {
        Get.off(
          () => ChallengeReviewScreen(
            title: title,
            questions: reviewQuestions,
            userAnswers: Map<String, String>.from(userAnswers),
            score: score,
            timeSpentSeconds: _timeSpentSeconds,
            challengeId: challengeId,
            audience: audience,
            isLive: isChallengeLive,
          ),
        );
      }
    } catch (e) {
      AppFullScreenLoader.stopLoading();
      await Future.delayed(const Duration(milliseconds: 100));
      await WidgetsBinding.instance.endOfFrame;
      final msg = e.toString().toLowerCase();
      if (msg.contains('already_submitted')) {
        _isCompletedOrSubmitted = true;
        ChallengeCardController.notifyChallengeCompleted(
          challengeId: challengeId,
          setId: setId,
          questionCount: questions.isNotEmpty ? questions.length : null,
        );
        Get.off(
          () => ChallengeReviewScreen(
            title: title,
            questions: questions.toList(),
            userAnswers: Map<String, String>.from(userAnswers),
            score: 0,
            timeSpentSeconds: _timeSpentSeconds,
            challengeId: challengeId,
            audience: audience,
            isLive: !isRedo,
          ),
        );
      } else if (isAutoExpire || remainingSeconds.value <= 0) {
        // Show persistent retry modal when network drops during expiry auto-submit
        Get.defaultDialog(
          title: 'Submission Incomplete',
          barrierDismissible: false,
          content: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Your connection was interrupted while submitting your attempt. Your answers have been preserved locally.\n\nPlease check your connection and tap Retry Submission.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13),
            ),
          ),
          confirm: FilledButton.icon(
            onPressed: () {
              if (Get.isDialogOpen ?? false) Get.back();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                submitAttempt(isAutoExpire: isAutoExpire);
              });
            },
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Retry Submission'),
          ),
        );
      } else {
        AppExceptionHandler.handleResponse(e);
      }
    } finally {
      isSubmitting.value = false;
    }
  }
}
