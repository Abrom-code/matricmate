import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:matricmate/utils/constants/app_timeouts.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/data/database/database_service.dart';
import 'package:matricmate/data/repositories/challenge/challenge_repository.dart';
import 'package:matricmate/features/challenges/models/challenge_attempt_model.dart';
import 'package:matricmate/features/challenges/models/challenge_model.dart';
import 'package:matricmate/features/challenges/models/challenge_question_model.dart';
import 'package:matricmate/features/challenges/controllers/challenge_card_controller.dart';
import 'package:matricmate/features/challenges/controllers/challenge_home_controller.dart';
import 'package:matricmate/features/challenges/screens/challenge_review_screen.dart';
import 'package:matricmate/features/challenges/screens/widgets/challenge_manage_sheet.dart';
import 'package:matricmate/features/challenges/utils/challenge_subject_helper.dart';
import 'package:matricmate/features/exam/controllers/subjects_controller.dart';
import 'package:matricmate/features/exam/models/subject_model.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/routes/app_routes.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/helpers/challenge_access_helper.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';
import 'package:matricmate/utils/network_manager/network_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ChallengeArchiveController extends GetxController
    implements ChallengeCardController {
  ChallengeArchiveController({
    this.subjectId,
    this.subjectTitle,
    this.autoInitialize = true,
  });

  static ChallengeArchiveController get instance => Get.find();

  static final Set<ChallengeArchiveController> _activeInstances = {};

  /// Invokes [fn] on every currently active [ChallengeArchiveController]
  /// regardless of GetX tag (`ChallengeArchiveScreen` uses a unique tag),
  /// plus any untagged instance registered directly (e.g. in tests).
  static void forEachActive(
    void Function(ChallengeArchiveController ctrl) fn,
  ) {
    final visited = <ChallengeArchiveController>{};
    for (final ctrl in _activeInstances.toList()) {
      if (visited.add(ctrl)) fn(ctrl);
    }
    if (Get.isRegistered<ChallengeArchiveController>()) {
      final untagged = Get.find<ChallengeArchiveController>();
      if (visited.add(untagged)) fn(untagged);
    }
  }

  final int? subjectId;
  final String? subjectTitle;
  final bool autoInitialize;

  late final RxnInt selectedSubjectId = RxnInt(subjectId);

  late final _repo = ChallengeRepository();
  late final _db = DatabaseService.instance;

  final isLoading = false.obs;
  final isManualRefreshing = false.obs;
  final challenges = <LeaderboardChallengeModel>[].obs;
  final downloadedIds = <String>{}.obs;
  final isDownloading = <String, bool>{}.obs;
  final isOpeningReview = <String, bool>{}.obs;
  final attemptedIds = <String>{}.obs;
  final inProgressIds = <String>{}.obs;
  final deletedChallengeIds = <String>{}.obs;
  final participantCounts = <String, int>{}.obs;
  final now = DateTime.now().obs;
  final isOffline = false.obs;

  Timer? _countdownTimer;

  @override
  int getParticipantCount(String challengeId) {
    if (participantCounts.containsKey(challengeId)) {
      return participantCounts[challengeId]!;
    }
    if (Get.isRegistered<ChallengeHomeController>()) {
      final home = ChallengeHomeController.instance;
      if (home.participantCounts.containsKey(challengeId)) {
        return home.participantCounts[challengeId]!;
      }
    }
    final ch = challenges.firstWhereOrNull((c) => c.id == challengeId);
    return ch?.attemptCount ?? 0;
  }

  bool get isPremium => UserController.instance.user.value.isActive;
  String get userStream =>
      UserController.instance.user.value.stream.toLowerCase().trim();

  bool canAccess(LeaderboardChallengeModel challenge) =>
      ChallengeAccessHelper.canAccess(
        challenge: challenge,
        user: UserController.instance.user.value,
      );

  List<SubjectModel> get studentSubjects {
    final streamTag = userStream;
    final isNatural = streamTag == 'natural';
    if (Get.isRegistered<SubjectsController>()) {
      final list = SubjectsController.instance.subjects;
      if (list.isEmpty) return [];
      if (streamTag.isEmpty) return list;
      return list.where((s) {
        return s.isCommon || (isNatural ? s.isNatural : !s.isNatural);
      }).toList();
    }
    return [];
  }

  String get selectedSubjectTitle {
    if (selectedSubjectId.value == null) return 'All Challenges';
    final subj = studentSubjects.firstWhereOrNull(
      (s) => s.id == selectedSubjectId.value,
    );
    if (subj != null) {
      return '${ChallengeSubjectHelper.displaySubjectName(subj.name)} Challenges';
    }
    if (subjectTitle != null && subjectTitle!.trim().isNotEmpty) {
      final normalized = ChallengeSubjectHelper.displaySubjectName(
        subjectTitle,
      );
      return normalized.toLowerCase().endsWith('challenges')
          ? normalized
          : '$normalized Challenges';
    }
    return 'Challenges';
  }

  List<LeaderboardChallengeModel> get displayedChallenges {
    final items = selectedSubjectId.value == null
        ? challenges
        : challenges
            .where((c) => c.subjectId == selectedSubjectId.value)
            .toList();
    return ChallengeCardController.sortChallenges(
      items,
      isCompleted: (c) => isAttemptedOrPracticed(c.id, setId: c.setId),
    );
  }

  void selectSubject(int? id) {
    selectedSubjectId.value = id;
  }

  int countForSubject(int? subjId) {
    if (subjId == null) return challenges.length;
    return challenges.where((c) => c.subjectId == subjId).length;
  }

  @override
  void onInit() {
    super.onInit();
    _activeInstances.add(this);
    if (!autoInitialize) return;
    if (Get.isRegistered<ChallengeHomeController>()) {
      final home = ChallengeHomeController.instance;
      participantCounts.addAll(home.participantCounts);
      if (home.allChallenges.isNotEmpty) {
        challenges.assignAll(home.allChallenges);
        downloadedIds.addAll(home.downloadedIds);
        attemptedIds.addAll(home.attemptedIds);
        inProgressIds.addAll(home.inProgressIds);
      }
    }
    _preloadLocalArchivedChallenges();
    loadArchive(showLoading: challenges.isEmpty);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      now.value = DateTime.now();
    });

    String lastUserId = UserController.instance.user.value.id;
    String lastUserStream = UserController.instance.user.value.stream;
    String lastUserStatus = UserController.instance.user.value.status;

    ever(UserController.instance.user, (u) {
      if (u.id != lastUserId ||
          u.stream != lastUserStream ||
          u.status != lastUserStatus) {
        lastUserId = u.id;
        lastUserStream = u.stream;
        lastUserStatus = u.status;
        loadArchive(showLoading: false, isManual: false);
      }
    });
  }

  @override
  void onClose() {
    _activeInstances.remove(this);
    _countdownTimer?.cancel();
    super.onClose();
  }

  Future<void> _preloadLocalArchivedChallenges() async {
    await refreshAttemptStates(checkOnline: false);
    final cachedPrev = await _getCachedArchiveChallenges();
    final localCounts = await ChallengeCardController.loadLocalQuestionCounts(
      db: _db,
      practiceScores: practiceScores,
    );
    final local = await _loadLocalArchivedChallenges();

    if (challenges.isEmpty && local.isNotEmpty) {
      challenges.assignAll(
        ChallengeCardController.enrichQuestionCounts(
          local,
          localCounts: localCounts,
          fallbackChallenges: cachedPrev,
        ),
      );
      await refreshDownloadStates();
      return;
    }

    if (challenges.isNotEmpty) {
      final enriched = ChallengeCardController.enrichQuestionCounts(
        challenges,
        localCounts: localCounts,
        fallbackChallenges: [...local, ...cachedPrev],
      );
      if (ChallengeCardController.questionCountsChanged(challenges, enriched)) {
        challenges.assignAll(enriched);
      }
    }
  }

  void _patchAndCacheQuestionCount({
    required String challengeId,
    String? setId,
    required int questionCount,
  }) {
    if (questionCount <= 0) return;
    final next = ChallengeCardController.patchQuestionCount(
      challenges,
      challengeId: challengeId,
      setId: setId,
      questionCount: questionCount,
    );
    if (ChallengeCardController.questionCountsChanged(challenges, next)) {
      challenges.assignAll(next);
      unawaited(_saveCachedArchiveChallenges(next));
      if (Get.isRegistered<ChallengeHomeController>()) {
        ChallengeHomeController.instance.syncQuestionCounts(next);
      }
    }
  }

  Future<void> _saveCachedArchiveChallenges(
    List<LeaderboardChallengeModel> list,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final tag = subjectId != null ? 'archive_$subjectId' : 'archive_all';
      final jsonList = list.map((c) => c.toJson()).toList();
      final encoded = jsonEncode(jsonList);
      await prefs.setString('cached_$tag', encoded);
      if (userStream.isNotEmpty) {
        await prefs.setString('cached_${tag}_$userStream', encoded);
      }
    } catch (_) {}
  }

  Future<List<LeaderboardChallengeModel>> _getCachedArchiveChallenges() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final tag = subjectId != null ? 'archive_$subjectId' : 'archive_all';
      String? str;
      if (userStream.isNotEmpty) {
        str = prefs.getString('cached_${tag}_$userStream');
      }
      str ??= prefs.getString('cached_$tag');

      // If subject archive cache is empty, fallback to main all-challenges cache filtered by subject
      if ((str == null || str.isEmpty) && subjectId != null) {
        if (userStream.isNotEmpty) {
          str = prefs.getString('cached_all_challenges_$userStream');
        }
        str ??= prefs.getString('cached_all_challenges');
        str ??= prefs.getString('cached_closed_challenges_$userStream');
        str ??= prefs.getString('cached_closed_challenges');
      }

      if (str == null || str.isEmpty) return [];
      final List decoded = jsonDecode(str);
      final list = decoded
          .map(
            (j) =>
                LeaderboardChallengeModel.fromJson(j as Map<String, dynamic>),
          )
          .toList();
      if (subjectId != null) {
        return list.where((c) => c.subjectId == subjectId).toList();
      }
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<List<LeaderboardChallengeModel>> _loadLocalArchivedChallenges() async {
    try {
      final subjectsList = Get.isRegistered<SubjectsController>()
          ? SubjectsController.instance.subjects
          : [];
      final isNatural = userStream == 'natural';
      final Map<String, LeaderboardChallengeModel> challengeMap = {};

      final deleted = await _db.getDeletedChallengeIds();
      deletedChallengeIds.assignAll(deleted);

      // 1. Load previously cached challenges from SharedPreferences
      final cachedList = await _getCachedArchiveChallenges();
      for (final c in cachedList) {
        if (deleted.contains(c.id) ||
            (c.setId.isNotEmpty && deleted.contains(c.setId)))
          continue;
        if (!c.isClosed && !c.isArchived) continue;

        final aud = c.audience.toLowerCase().trim();
        final matchesAud =
            userStream.isEmpty || aud == 'both' || aud == userStream;
        if (!matchesAud) continue;

        if (subjectsList.isNotEmpty && userStream.isNotEmpty) {
          final subj = subjectsList.firstWhereOrNull(
            (s) => s.id == c.subjectId,
          );
          if (subj != null) {
            final matchesSubj =
                subj.isCommon || (isNatural ? subj.isNatural : !subj.isNatural);
            if (!matchesSubj) continue;
          }
        }
        challengeMap[c.id] = c;
      }

      // 2. Load downloaded challenge sets from SQLite
      final rows = await _db.getDownloadedChallengeSets(subjectId: subjectId);
      for (final r in rows) {
        final cId = r['challenge_id']?.toString() ?? r['id']?.toString() ?? '';
        if (cId.isEmpty || deleted.contains(cId)) continue;
        final sId = (r['subject_id'] as num?)?.toInt() ?? 0;
        final title = r['title']?.toString() ?? 'Challenge Set';
        final aud = (r['audience']?.toString() ?? 'both').toLowerCase().trim();

        final matchesAud =
            userStream.isEmpty || aud == 'both' || aud == userStream;
        if (!matchesAud) continue;

        if (subjectsList.isNotEmpty && userStream.isNotEmpty) {
          final subj = subjectsList.firstWhereOrNull((s) => s.id == sId);
          if (subj != null) {
            final matchesSubj =
                subj.isCommon || (isNatural ? subj.isNatural : !subj.isNatural);
            if (!matchesSubj) continue;
          }
        }

        final qRows = await _db.getDownloadedChallengeQuestions(cId);

        String? subjName;
        if (subjectsList.isNotEmpty) {
          final subj = subjectsList.firstWhereOrNull((s) => s.id == sId);
          subjName = subj?.name;
        }

        final rawPrem = r['is_premium'];
        final isPrem = rawPrem == null
            ? (challengeMap[cId]?.isPremium ?? true)
            : (rawPrem == 1 || rawPrem == true || rawPrem == '1');

        challengeMap[cId] = LeaderboardChallengeModel(
          id: cId,
          setId: cId,
          title: title,
          subjectId: sId,
          subjectName:
              subjName ??
              challengeMap[cId]?.subjectName ??
              subjectTitle ??
              'Subject',
          audience: aud,
          questionCount: qRows.isNotEmpty
              ? qRows.length
              : (challengeMap[cId]?.questionCount ?? 0),
          status: 'closed',
          createdAt: DateTime.now(),
          isPremium: isPrem,
        );
      }

      return challengeMap.values.toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _applyOfflineArchiveFallback() async {
    isOffline.value = true;
    await refreshAttemptStates(checkOnline: false);
    final cachedPrev = await _getCachedArchiveChallenges();
    final localCounts = await ChallengeCardController.loadLocalQuestionCounts(
      db: _db,
      practiceScores: practiceScores,
    );
    final localChallenges = ChallengeCardController.enrichQuestionCounts(
      await _loadLocalArchivedChallenges(),
      localCounts: localCounts,
      fallbackChallenges: cachedPrev,
    );
    if (localChallenges.isNotEmpty || challenges.isEmpty) {
      challenges.value = localChallenges;
    } else if (challenges.isNotEmpty) {
      final enriched = ChallengeCardController.enrichQuestionCounts(
        challenges,
        localCounts: localCounts,
        fallbackChallenges: cachedPrev,
      );
      if (ChallengeCardController.questionCountsChanged(challenges, enriched)) {
        challenges.value = enriched;
      }
    }
    await refreshDownloadStates();
  }

  Future<void> loadArchive({
    bool showLoading = true,
    bool isManual = false,
  }) async {
    if (isManual) {
      isManualRefreshing.value = true;
    } else if (showLoading) {
      isLoading.value = true;
    }
    final stopwatch = Stopwatch()..start();
    try {
      // 1. Internet Reachability Check (DNS + socket probes with generous timeout)
      final hasNet = await NetworkManager.instance
          .isConnected(force: isManual)
          .timeout(const Duration(seconds: 8), onTimeout: () => false);
      if (!hasNet) {
        if (isManual && stopwatch.elapsedMilliseconds < 500) {
          await Future.delayed(
            Duration(milliseconds: 500 - stopwatch.elapsedMilliseconds),
          );
        }
        await _applyOfflineArchiveFallback();

        if (isManual) {
          ToastHelper.warning('No internet connection. Showing offline data.');
        }
        return;
      }

      // Fetch all challenges and user attempt states in parallel so completed cards never flash
      final challengesFuture = _repo
          .fetchAllSubjectChallenges(stream: userStream)
          .timeout(AppTimeouts.query);
      final attemptSnapFuture = ChallengeCardController.loadAttemptStates(
        db: _db,
        repo: _repo,
        checkOnline: true,
        userId: _currentUserId,
        existingAttempted: attemptedIds,
      );

      final list = await challengesFuture;
      final attemptSnap = await attemptSnapFuture;
      final deleted = attemptSnap.deleted;
      final isNatural = userStream == 'natural';

      final subjectsList = Get.isRegistered<SubjectsController>()
          ? SubjectsController.instance.subjects
          : [];

      final filtered = list.where((c) {
        if (deleted.contains(c.id) ||
            (c.setId.isNotEmpty && deleted.contains(c.setId))) {
          return false;
        }
        final aud = c.audience.toLowerCase().trim();
        final matchesAudience =
            aud == 'both' || aud == userStream || userStream.isEmpty;
        if (!matchesAudience) return false;

        if (subjectsList.isNotEmpty) {
          final subj = subjectsList.firstWhereOrNull(
            (s) => s.id == c.subjectId,
          );
          if (subj != null) {
            return subj.isCommon ||
                (isNatural ? subj.isNatural : !subj.isNatural);
          }
        }
        return true;
      }).toList();

      final downloaded = <String>{};
      for (final c in filtered) {
        if (await _db.isChallengeDownloaded(c.id, setId: c.setId)) {
          downloaded.add(c.id);
          if (c.setId.isNotEmpty) downloaded.add(c.setId);
        }
      }

      // Apply attempt & download states before updating visible challenges list
      _applyAttemptSnapshot(attemptSnap);
      downloadedIds.assignAll(downloaded);
      downloadedIds.refresh();

      final cachedPrev = await _getCachedArchiveChallenges();
      final localCounts = await ChallengeCardController.loadLocalQuestionCounts(
        db: _db,
        practiceScores: attemptSnap.scores,
      );
      final enriched = ChallengeCardController.enrichQuestionCounts(
        filtered,
        localCounts: localCounts,
        fallbackChallenges: [...challenges, ...cachedPrev],
      );

      challenges.value = enriched;
      isOffline.value = false;
      _saveCachedArchiveChallenges(enriched);
      if (Get.isRegistered<ChallengeHomeController>()) {
        ChallengeHomeController.instance.syncQuestionCounts(enriched);
      }
      try {
        final ids = enriched.map((c) => c.id).toList();
        if (ids.isNotEmpty) {
          final counts = await _repo
              .fetchParticipantCounts(challengeIds: ids)
              .timeout(AppTimeouts.query);
          participantCounts.addAll(counts);
        }
      } catch (_) {}

      if (isManual) {
        ToastHelper.success('Refreshed successfully');
      }
    } catch (e) {
      if (isManual && stopwatch.elapsedMilliseconds < 500) {
        await Future.delayed(
          Duration(milliseconds: 500 - stopwatch.elapsedMilliseconds),
        );
      }
      await _applyOfflineArchiveFallback();

      if (isManual) {
        if (e is TimeoutException) {
          ToastHelper.warning(
            'Refresh timed out. Please check your connection.',
          );
        } else {
          ToastHelper.warning('No internet connection. Showing offline data.');
        }
      }
    } finally {
      isLoading.value = false;
      isManualRefreshing.value = false;
    }
  }

  Future<void> manualRefresh() => loadArchive(isManual: true);

  Future<void> refreshDownloadStates() async {
    final downloaded = <String>{};
    for (final c in challenges) {
      final isDown = await _db.isChallengeDownloaded(c.id, setId: c.setId);
      if (isDown) downloaded.add(c.id);
    }
    downloadedIds.assignAll(downloaded);
  }

  final practiceScores = <String, Map<String, int>>{}.obs;

  String getScoreText(String challengeId) {
    final res = practiceScores[challengeId];
    if (res != null) {
      final score = res['score'] ?? 0;
      final total = res['total_questions'] ?? 0;
      if (total > 0) {
        return '$score / $total correct';
      }
    }
    return 'Completed';
  }

  String get _currentUserId {
    final uid = UserController.instance.user.value.id;
    return uid.isNotEmpty
        ? uid
        : (Supabase.instance.client.auth.currentUser?.id ?? '');
  }

  void _applyAttemptSnapshot(AttemptStateSnapshot snap) {
    deletedChallengeIds.assignAll(snap.deleted);
    attemptedIds.assignAll(snap.attempted);
    inProgressIds.assignAll(snap.inProgress);
    practiceScores.assignAll(snap.scores);

    if (Get.isRegistered<ChallengeHomeController>()) {
      final home = ChallengeHomeController.instance;
      home.attemptedIds.addAll(snap.attempted);
      home.inProgressIds.removeAll(snap.attempted);
    }
  }

  Future<void> refreshAttemptStates({bool checkOnline = true}) async {
    try {
      final snap = await ChallengeCardController.loadAttemptStates(
        db: _db,
        repo: _repo,
        checkOnline: checkOnline && !isOffline.value,
        userId: _currentUserId,
        existingAttempted: attemptedIds,
      );
      _applyAttemptSnapshot(snap);
    } catch (_) {}
  }

  bool isDownloaded(String challengeId, {String? setId}) {
    if (downloadedIds.contains(challengeId)) return true;
    if (setId != null && setId.isNotEmpty && downloadedIds.contains(setId)) {
      return true;
    }
    return false;
  }

  bool isAttemptedOrPracticed(String challengeId, {String? setId}) {
    if (attemptedIds.contains(challengeId)) return true;
    if (setId != null && setId.isNotEmpty && attemptedIds.contains(setId)) {
      return true;
    }
    return false;
  }

  bool isInProgress(String challengeId) => inProgressIds.contains(challengeId);

  void markInProgress(String challengeId) {
    if (isAttemptedOrPracticed(challengeId)) return;
    inProgressIds.add(challengeId);
    SharedPreferences.getInstance()
        .then((p) => p.setBool('challenge_in_progress_$challengeId', true))
        .catchError((_) => false);
  }

  void clearInProgress(String challengeId) {
    inProgressIds.remove(challengeId);
    SharedPreferences.getInstance()
        .then((p) => p.remove('challenge_in_progress_$challengeId'))
        .catchError((_) => false);
  }

  void markAttemptedOrPracticed(
    String challengeId, {
    String? setId,
    int? questionCount,
    int? score,
    int? totalQuestions,
  }) {
    attemptedIds.add(challengeId);
    inProgressIds.remove(challengeId);
    if (setId != null && setId.isNotEmpty) {
      attemptedIds.add(setId);
      inProgressIds.remove(setId);
    }
    attemptedIds.refresh();
    inProgressIds.refresh();
    if (score != null && totalQuestions != null && totalQuestions > 0) {
      practiceScores[challengeId] = {
        'score': score,
        'total_questions': totalQuestions,
      };
    }
    if (questionCount != null && questionCount > 0) {
      _patchAndCacheQuestionCount(
        challengeId: challengeId,
        setId: setId,
        questionCount: questionCount,
      );
    }
    unawaited(
      ChallengeCardController.persistSubmittedId(_currentUserId, challengeId),
    );
  }

  Future<void> downloadChallenge(LeaderboardChallengeModel challenge) async {
    if (!canAccess(challenge)) {
      if (UserController.instance.user.value.isPending) {
        Get.toNamed(Routes.paymentVerification);
        return;
      }
      Get.toNamed(Routes.premium);
      return;
    }

    try {
      isDownloading[challenge.id] = true;
      final userId = await UserController.instance.ensureAuthenticatedUserId();
      if (userId.isEmpty) {
        ToastHelper.warning('Session expired. Please log in again.');
        return;
      }

      final bundle = await _repo.fetchChallengeBundle(
        challengeId: challenge.id,
        userId: userId,
      );

      await _db.insertDownloadedChallengeBundle(bundle);
      final qList = bundle['questions'];
      if (qList is List && qList.isNotEmpty) {
        _patchAndCacheQuestionCount(
          challengeId: challenge.id,
          setId: challenge.setId,
          questionCount: qList.length,
        );
      }
      downloadedIds.add(challenge.id);
      if (challenge.setId.isNotEmpty) downloadedIds.add(challenge.setId);
      downloadedIds.refresh();

      if (Get.isRegistered<ChallengeHomeController>()) {
        final hCtrl = Get.find<ChallengeHomeController>();
        hCtrl.downloadedIds.add(challenge.id);
        if (challenge.setId.isNotEmpty)
          hCtrl.downloadedIds.add(challenge.setId);
        hCtrl.downloadedIds.refresh();
      }
      ToastHelper.success('Downloaded for offline practice!');
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    } finally {
      isDownloading[challenge.id] = false;
    }
  }

  Future<void> confirmDeleteDownload(
    BuildContext context,
    LeaderboardChallengeModel challenge,
  ) async {
    await showChallengeManageSheet(context, challenge);
  }

  Future<void> showChallengeManageSheet(
    BuildContext context,
    LeaderboardChallengeModel challenge,
  ) async {
    final isDown = isDownloaded(challenge.id);

    await ChallengeManageSheet.show(
      context: context,
      challenge: challenge,
      isDownloaded: isDown,
      onDownload: () => downloadChallenge(challenge),
      onRemoveDownload: () => removeChallengeDownload(challenge),
      onHideChallenge: () => hideChallenge(context, challenge),
    );
  }

  Future<void> removeChallengeDownload(
    LeaderboardChallengeModel challenge,
  ) async {
    try {
      await _db.deleteDownloadedChallenge(
        challenge.id,
        setId: challenge.setId,
        keepPracticeResult: true,
      );
      downloadedIds.remove(challenge.id);
      if (challenge.setId.isNotEmpty) downloadedIds.remove(challenge.setId);
      downloadedIds.refresh();

      if (Get.isRegistered<ChallengeHomeController>()) {
        final hCtrl = Get.find<ChallengeHomeController>();
        hCtrl.downloadedIds.remove(challenge.id);
        if (challenge.setId.isNotEmpty)
          hCtrl.downloadedIds.remove(challenge.setId);
        hCtrl.downloadedIds.refresh();
      }

      await refreshDownloadStates();
      ToastHelper.success('Downloaded questions removed.');
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    }
  }

  Future<void> hideChallenge(
    BuildContext context,
    LeaderboardChallengeModel challenge,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove from History'),
        content: Text(
          'Are you sure you want to remove "${challenge.title}" from your archive list? Your official national leaderboard ranking will remain preserved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      // 1. Permanently record deletion in local DB (purges local offline bundle & practice results)
      await _db.markChallengeAsDeleted(challenge.id, setId: challenge.setId);

      // Note: We deliberately do NOT delete the attempt from Supabase server so the student's
      // official national ranking and scores remain safely preserved!

      // 2. Update reactive state sets
      deletedChallengeIds.add(challenge.id);
      if (challenge.setId.isNotEmpty) deletedChallengeIds.add(challenge.setId);

      downloadedIds.remove(challenge.id);
      downloadedIds.remove(challenge.setId);
      attemptedIds.remove(challenge.id);
      attemptedIds.remove(challenge.setId);
      inProgressIds.remove(challenge.id);
      inProgressIds.remove(challenge.setId);

      // 3. Immediately remove from UI list so it disappears!
      challenges.removeWhere(
        (c) =>
            c.id == challenge.id ||
            c.setId == challenge.id ||
            (challenge.setId.isNotEmpty &&
                (c.id == challenge.setId || c.setId == challenge.setId)),
      );

      // 4. Update cached SharedPreferences
      final cached = await _getCachedArchiveChallenges();
      final updatedCache = cached
          .where(
            (c) =>
                c.id != challenge.id &&
                c.setId != challenge.id &&
                (challenge.setId.isEmpty ||
                    (c.id != challenge.setId && c.setId != challenge.setId)),
          )
          .toList();
      await _saveCachedArchiveChallenges(updatedCache);

      // 5. Update home controller if registered
      if (Get.isRegistered<ChallengeHomeController>()) {
        final hCtrl = Get.find<ChallengeHomeController>();
        hCtrl.deletedChallengeIds.add(challenge.id);
        if (challenge.setId.isNotEmpty)
          hCtrl.deletedChallengeIds.add(challenge.setId);
        hCtrl.downloadedIds.remove(challenge.id);
        hCtrl.downloadedIds.remove(challenge.setId);
        hCtrl.attemptedIds.remove(challenge.id);
        hCtrl.attemptedIds.remove(challenge.setId);
        hCtrl.inProgressIds.remove(challenge.id);
        hCtrl.inProgressIds.remove(challenge.setId);
        hCtrl.availableChallenges.removeWhere(
          (c) =>
              c.id == challenge.id ||
              c.setId == challenge.id ||
              (challenge.setId.isNotEmpty &&
                  (c.id == challenge.setId || c.setId == challenge.setId)),
        );
        hCtrl.completedChallenges.removeWhere(
          (c) =>
              c.id == challenge.id ||
              c.setId == challenge.id ||
              (challenge.setId.isNotEmpty &&
                  (c.id == challenge.setId || c.setId == challenge.setId)),
        );
      }

      ToastHelper.success('Challenge removed from archive.');
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    }
  }

  @override
  Future<void> verifyAndPublishChallenge(String challengeId) async {
    try {
      isLoading.value = true;
      final ok = await _repo.verifyAndPublishChallenge(challengeId);
      if (ok) {
        ToastHelper.success('Challenge verified and published!');
        await loadArchive(showLoading: true);
      }
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    } finally {
      isLoading.value = false;
    }
  }

  @override
  void onChallengeTapped(LeaderboardChallengeModel challenge) {
    ChallengeCardController.handleCardTap(
      challenge: challenge,
      canAccess: canAccess(challenge),
      isCompleted: isAttemptedOrPracticed(challenge.id, setId: challenge.setId),
      now: now.value,
      onOpenCompleted: () => openCompletedChallenge(challenge),
    );
  }

  @override
  Future<void> openCompletedChallenge(
    LeaderboardChallengeModel challenge,
  ) async {
    if (!challenge.canReviewQuestions) {
      ToastHelper.info(
        'Question review will be unlocked once this challenge closes.',
      );
      return;
    }
    if (isOpeningReview[challenge.id] == true) return;
    isOpeningReview[challenge.id] = true;
    try {
      final userId = UserController.instance.user.value.id.isNotEmpty
          ? UserController.instance.user.value.id
          : (Supabase.instance.client.auth.currentUser?.id ?? '');

      // 1. Check local practice results first (fastest & offline)
      final localPractice = await _db.getChallengePracticeResult(
        challenge.id,
        setId: challenge.setId,
      );
      if (localPractice != null) {
        final answersStr = localPractice['user_answers']?.toString() ?? '{}';
        Map<String, String> userAnswers = {};
        try {
          final decoded = jsonDecode(answersStr) as Map<String, dynamic>;
          userAnswers = decoded.map((k, v) => MapEntry(k, v.toString()));
        } catch (_) {}

        List<ChallengeQuestionModel> questions = [];
        final localRows = await _db.getDownloadedChallengeQuestions(
          challenge.id,
          setId: challenge.setId,
        );
        if (localRows.isNotEmpty) {
          questions = localRows
              .map((r) => ChallengeQuestionModel.fromJson(r))
              .toList();
        } else {
          try {
            questions = await _repo.fetchQuestionsForReview(
              challenge.id,
              setId: challenge.setId,
            );
            if (questions.isNotEmpty) {
              await _db.insertDownloadedChallengeBundle({
                'id': challenge.id,
                'challenge_id': challenge.id,
                'set_id': challenge.setId,
                'subject_id': challenge.subjectId,
                'title': challenge.title,
                'audience': challenge.audience,
                'questions': questions.map((q) => q.toJson()).toList(),
              });
            }
          } catch (_) {}
        }

        if (questions.isNotEmpty) {
          _patchAndCacheQuestionCount(
            challengeId: challenge.id,
            setId: challenge.setId,
            questionCount: questions.length,
          );
          Get.to(
            () => ChallengeReviewScreen(
              challengeId: challenge.id,
              title: challenge.title,
              audience: challenge.audience,
              questions: questions,
              userAnswers: userAnswers,
              score: (localPractice['score'] as num?)?.toInt() ?? 0,
              timeSpentSeconds:
                  (localPractice['time_spent_seconds'] as num?)?.toInt() ?? 0,
              isLive: challenge.isLive,
            ),
          );
          return;
        }
      }

      // 2. Check online submitted attempt
      if (userId.isNotEmpty) {
        final attemptData = await _repo.fetchUserAttempt(
          challengeId: challenge.id,
          userId: userId,
        );

        if (attemptData != null) {
          final attempt = attemptData['attempt'] as ChallengeAttemptModel;
          final userAnswers =
              attemptData['user_answers'] as Map<String, String>;

          List<ChallengeQuestionModel> questions = [];
          final localRows = await _db.getDownloadedChallengeQuestions(
            challenge.id,
            setId: challenge.setId,
          );
          if (localRows.isNotEmpty) {
            questions = localRows
                .map((r) => ChallengeQuestionModel.fromJson(r))
                .toList();
          } else {
            questions = await _repo.fetchQuestionsForReview(
              challenge.id,
              setId: challenge.setId,
            );
          }

          if (questions.isNotEmpty) {
            _patchAndCacheQuestionCount(
              challengeId: challenge.id,
              setId: challenge.setId,
              questionCount: questions.length,
            );
            // Cache to local practice DB & SQLite question bundle for instant subsequent review
            await _db.saveChallengePracticeResult(
              challengeId: challenge.id,
              score: attempt.score,
              totalQuestions: questions.length,
              userAnswers: userAnswers,
              timeSpentSeconds: attempt.totalTimeSeconds,
            );
            practiceScores[challenge.id] = {
              'score': attempt.score,
              'total_questions': questions.length,
            };

            await _db.insertDownloadedChallengeBundle({
              'id': challenge.id,
              'challenge_id': challenge.id,
              'set_id': challenge.setId,
              'subject_id': challenge.subjectId,
              'title': challenge.title,
              'audience': challenge.audience,
              'questions': questions.map((q) => q.toJson()).toList(),
            });

            Get.to(
              () => ChallengeReviewScreen(
                challengeId: challenge.id,
                title: challenge.title,
                audience: challenge.audience,
                questions: questions,
                userAnswers: userAnswers,
                score: attempt.score,
                timeSpentSeconds: attempt.totalTimeSeconds,
                isLive: challenge.isLive,
              ),
            );
            return;
          }
        }
      }

      ToastHelper.warning('No completed attempt found to review.');
    } catch (e) {
      ToastHelper.error('Could not load review. Please check your connection.');
    } finally {
      isOpeningReview[challenge.id] = false;
    }
  }
}
