import 'package:matricmate/features/exam/models/subject_model.dart';
import 'dart:convert';
import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:matricmate/data/database/database_service.dart';
import 'package:matricmate/data/repositories/challenge/challenge_repository.dart';
import 'package:matricmate/features/challenges/models/challenge_attempt_model.dart';
import 'package:matricmate/features/challenges/models/challenge_model.dart';
import 'package:matricmate/features/challenges/models/challenge_question_model.dart';
import 'package:matricmate/features/challenges/screens/challenge_review_screen.dart';
import 'package:matricmate/features/challenges/screens/widgets/challenge_manage_sheet.dart';
import 'package:matricmate/features/challenges/controllers/challenge_archive_controller.dart';
import 'package:matricmate/features/challenges/controllers/challenge_card_controller.dart';
import 'package:matricmate/features/exam/controllers/subjects_controller.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/routes/app_routes.dart';
import 'package:matricmate/utils/constants/app_timeouts.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/helpers/challenge_access_helper.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';
import 'package:matricmate/utils/network_manager/network_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ChallengeHomeController extends GetxController
    implements ChallengeCardController {
  ChallengeHomeController({this.autoInitialize = true});

  static ChallengeHomeController get instance => Get.find();

  final bool autoInitialize;

  late final _repo = ChallengeRepository();
  late final _db = DatabaseService.instance;
  late final _sb = Supabase.instance.client;

  final isLoading = true.obs;
  final isRefreshing = false.obs;
  final availableChallenges = <LeaderboardChallengeModel>[].obs;
  final completedChallenges = <LeaderboardChallengeModel>[].obs;

  final downloadedIds = <String>{}.obs;
  final isDownloading = <String, bool>{}.obs;
  final isOpeningReview = <String, bool>{}.obs;
  final attemptedIds = <String>{}.obs;
  final inProgressIds = <String>{}.obs;
  final deletedChallengeIds = <String>{}.obs;
  final participantCounts = <String, int>{}.obs;
  final selectedSubjectId = RxnInt(); // null = All Subjects
  final isOffline = false.obs;

  int getParticipantCount(String challengeId) {
    if (participantCounts.containsKey(challengeId)) {
      return participantCounts[challengeId]!;
    }
    final ch =
        availableChallenges.firstWhereOrNull((c) => c.id == challengeId) ??
        completedChallenges.firstWhereOrNull((c) => c.id == challengeId);
    return ch?.attemptCount ?? 0;
  }

  bool get hasLiveChallenges => availableChallenges.any((c) => c.isLive);

  /// Finds a cached challenge in memory by its ID or question-set ID.
  LeaderboardChallengeModel? findChallengeById(String challengeId) {
    final clean = challengeId.trim();
    if (clean.isEmpty) return null;
    return availableChallenges.firstWhereOrNull(
          (c) => c.id == clean || c.setId == clean,
        ) ??
        completedChallenges.firstWhereOrNull(
          (c) => c.id == clean || c.setId == clean,
        );
  }

  List<SubjectModel> get studentSubjects {
    final streamTag = userStream.toLowerCase().trim();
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

  /// Subjects displayed in the top filter bar. Uses [studentSubjects] when loaded,
  /// and falls back to distinct subjects derived from loaded challenges.
  List<SubjectModel> get filterSubjects {
    final fromStore = studentSubjects;
    if (fromStore.isNotEmpty) return fromStore;

    final byId = <int, SubjectModel>{};
    for (final c in allChallenges) {
      if (c.subjectId <= 0) continue;
      byId.putIfAbsent(
        c.subjectId,
        () => SubjectModel(
          id: c.subjectId,
          name: (c.subjectName?.trim().isNotEmpty == true)
              ? c.subjectName!.trim()
              : 'Subject ${c.subjectId}',
          isNatural: true,
          isCommon: true,
        ),
      );
    }
    return byId.values.toList();
  }

  /// Unified sorted list of all visible challenges (live, upcoming, submitted, ended).
  List<LeaderboardChallengeModel> get allChallenges {
    final seen = <String>{};
    final combined = <LeaderboardChallengeModel>[];
    for (final c in [...availableChallenges, ...completedChallenges]) {
      if (c.id.isEmpty) continue;
      if (deletedChallengeIds.contains(c.id) ||
          (c.setId.isNotEmpty && deletedChallengeIds.contains(c.setId))) {
        continue;
      }
      if (seen.add(c.id)) {
        combined.add(c);
      }
    }
    return ChallengeCardController.sortChallenges(
      combined,
      isCompleted: (c) => isAttemptedOrPracticed(c.id, setId: c.setId),
    );
  }

  /// Challenges filtered by [selectedSubjectId] (`null` shows all challenges).
  List<LeaderboardChallengeModel> get displayedChallenges {
    final items = allChallenges;
    final subjId = selectedSubjectId.value;
    if (subjId == null) return items;
    return items.where((c) => c.subjectId == subjId).toList();
  }

  int countForSubject(int? subjectId) {
    final items = allChallenges;
    if (subjectId == null) return items.length;
    return items.where((c) => c.subjectId == subjectId).length;
  }

  void selectSubject(int? subjectId) {
    selectedSubjectId.value = subjectId;
  }

  final now = DateTime.now().obs;

  Timer? _countdownTimer;
  RealtimeChannel? _realtimeChannel;
  Timer? _realtimeDebounceTimer;

  bool get isPremium => UserController.instance.user.value.isActive;
  String get userStream => UserController.instance.user.value.stream;

  bool canAccess(LeaderboardChallengeModel challenge) =>
      ChallengeAccessHelper.canAccess(
        challenge: challenge,
        user: UserController.instance.user.value,
      );

  @override
  void onInit() {
    super.onInit();
    if (!autoInitialize) return;
    _preloadLocalChallenges();
    loadAllChallenges();
    _startTimer();
    _startRealtime();

    String lastUserId = UserController.instance.user.value.id;
    String lastUserStream = UserController.instance.user.value.stream;
    String lastUserStatus = UserController.instance.user.value.status;

    ever(UserController.instance.user, (u) {
      final userChanged = u.id != lastUserId;
      if (userChanged ||
          u.stream != lastUserStream ||
          u.status != lastUserStatus) {
        lastUserId = u.id;
        lastUserStream = u.stream;
        lastUserStatus = u.status;
        if (userChanged) {
          attemptedIds.clear();
          inProgressIds.clear();
          downloadedIds.clear();
          practiceScores.clear();
        }
        loadAllChallenges(showLoading: false);
      }
    });
  }

  @override
  void onClose() {
    _countdownTimer?.cancel();
    _realtimeDebounceTimer?.cancel();
    if (_realtimeChannel != null) {
      _sb.removeChannel(_realtimeChannel!);
      _realtimeChannel = null;
    }
    super.onClose();
  }

  void _startTimer() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      now.value = DateTime.now();
      _checkTimeTransitions();
    });
  }

  void _checkTimeTransitions() {
    bool stateChanged = false;
    final currentTime = now.value;

    // 1. Check if any available challenge has now closed (endsAt passed)
    final newlyClosed = <LeaderboardChallengeModel>[];
    final remainingAvailable = <LeaderboardChallengeModel>[];

    for (final c in availableChallenges) {
      if (c.endsAt != null && currentTime.isAfter(c.endsAt!)) {
        newlyClosed.add(c);
        stateChanged = true;
      } else {
        remainingAvailable.add(c);
      }
    }

    if (newlyClosed.isNotEmpty) {
      availableChallenges.assignAll(remainingAvailable);
      for (final c in newlyClosed) {
        if (!completedChallenges.any((item) => item.id == c.id)) {
          completedChallenges.insert(0, c);
        }
      }
      sortAvailableChallenges();
      return;
    }

    // 2. Check if any scheduled challenge crossed into live (startsAt passed)
    for (final c in availableChallenges) {
      if (c.startsAt != null &&
          c.status == 'scheduled' &&
          !currentTime.isBefore(c.startsAt!)) {
        stateChanged = true;
        break;
      }
    }

    if (stateChanged) {
      sortAvailableChallenges();
      availableChallenges.refresh();
    }
  }

  void _startRealtime() {
    if (_realtimeChannel != null) {
      _sb.removeChannel(_realtimeChannel!);
    }
    // Listen to leaderboard_challenges changes with debouncing and change inspection
    _realtimeChannel = _sb
        .channel('public:leaderboard_challenges')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'leaderboard_challenges',
          callback: (payload) {
            // Ignore updates if key challenge display fields did not change
            if (payload.eventType == PostgresChangeEvent.update) {
              final oldRec = payload.oldRecord;
              final newRec = payload.newRecord;
              if (oldRec.isNotEmpty && newRec.isNotEmpty) {
                final statusSame = oldRec['status'] == newRec['status'];
                final titleSame = oldRec['title'] == newRec['title'];
                final startsSame = oldRec['starts_at'] == newRec['starts_at'];
                final endsSame = oldRec['ends_at'] == newRec['ends_at'];
                final isPremSame = oldRec['is_premium'] == newRec['is_premium'];
                if (statusSame &&
                    titleSame &&
                    startsSame &&
                    endsSame &&
                    isPremSame) {
                  return;
                }
              }
            }

            debugPrint('[Realtime] Challenge changed: ${payload.eventType}');
            _realtimeDebounceTimer?.cancel();
            _realtimeDebounceTimer = Timer(const Duration(seconds: 5), () {
              loadAllChallenges(showLoading: false);
            });
          },
        )
        .subscribe((status, [error]) {
          debugPrint('[Realtime] Challenges status: $status ${error ?? ''}');
        });
  }

  Future<void> _preloadLocalChallenges() async {
    await refreshAttemptStates(checkOnline: false);
    final cached = await _getCachedChallenges();
    final localCounts = await ChallengeCardController.loadLocalQuestionCounts(
      db: _db,
      practiceScores: practiceScores,
    );
    final local = await _loadLocalChallenges();
    if (local.isNotEmpty && completedChallenges.isEmpty) {
      completedChallenges.assignAll(
        ChallengeCardController.enrichQuestionCounts(
          local,
          localCounts: localCounts,
          fallbackChallenges: cached,
        ),
      );
      await refreshDownloadStates();
    }
  }

  /// Backfills missing (`<= 0`) `questionCount` entries on in-memory challenge
  /// lists from [refreshed] models and updates the persistent cache.
  void syncQuestionCounts(Iterable<LeaderboardChallengeModel> refreshed) {
    final countsById = <String, int>{};
    for (final c in refreshed) {
      if (c.questionCount <= 0) continue;
      if (c.id.isNotEmpty) countsById[c.id] = c.questionCount;
      if (c.setId.isNotEmpty) countsById[c.setId] = c.questionCount;
    }
    if (countsById.isEmpty) return;

    final nextAvail = ChallengeCardController.enrichQuestionCounts(
      availableChallenges,
      localCounts: countsById,
    );
    final nextClosed = ChallengeCardController.enrichQuestionCounts(
      completedChallenges,
      localCounts: countsById,
    );
    final availChanged = ChallengeCardController.questionCountsChanged(
      availableChallenges,
      nextAvail,
    );
    final closedChanged = ChallengeCardController.questionCountsChanged(
      completedChallenges,
      nextClosed,
    );
    if (!availChanged && !closedChanged) return;

    if (availChanged) availableChallenges.assignAll(nextAvail);
    if (closedChanged) completedChallenges.assignAll(nextClosed);
    unawaited(_saveCachedChallenges([...nextAvail, ...nextClosed]));
  }

  void _patchAndCacheQuestionCount({
    required String challengeId,
    String? setId,
    required int questionCount,
  }) {
    if (questionCount <= 0) return;
    final nextAvail = ChallengeCardController.patchQuestionCount(
      availableChallenges,
      challengeId: challengeId,
      setId: setId,
      questionCount: questionCount,
    );
    final nextClosed = ChallengeCardController.patchQuestionCount(
      completedChallenges,
      challengeId: challengeId,
      setId: setId,
      questionCount: questionCount,
    );
    final availChanged = ChallengeCardController.questionCountsChanged(
      availableChallenges,
      nextAvail,
    );
    final closedChanged = ChallengeCardController.questionCountsChanged(
      completedChallenges,
      nextClosed,
    );
    if (availChanged) availableChallenges.assignAll(nextAvail);
    if (closedChanged) completedChallenges.assignAll(nextClosed);
    if (availChanged || closedChanged) {
      unawaited(_saveCachedChallenges([...nextAvail, ...nextClosed]));
    }
  }

  Future<void> _saveCachedChallenges(
    List<LeaderboardChallengeModel> list,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final streamTag = userStream.toLowerCase().trim();
      final jsonList = list.map((c) => c.toJson()).toList();
      final encoded = jsonEncode(jsonList);
      await prefs.setString('cached_all_challenges', encoded);
      if (streamTag.isNotEmpty) {
        await prefs.setString('cached_all_challenges_$streamTag', encoded);
      }
      // Clean up legacy cache keys to prevent stale challenges from re-appearing
      await prefs.remove('cached_closed_challenges');
      if (streamTag.isNotEmpty) {
        await prefs.remove('cached_closed_challenges_$streamTag');
      }
    } catch (_) {}
  }

  Future<List<LeaderboardChallengeModel>> _getCachedChallenges() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final streamTag = userStream.toLowerCase().trim();
      String? str;
      if (streamTag.isNotEmpty) {
        str = prefs.getString('cached_all_challenges_$streamTag');
      }
      str ??= prefs.getString('cached_all_challenges');
      str ??= prefs.getString('cached_closed_challenges_$streamTag');
      str ??= prefs.getString('cached_closed_challenges');
      if (str == null || str.isEmpty) return [];
      final List decoded = jsonDecode(str);
      return decoded
          .map(
            (j) =>
                LeaderboardChallengeModel.fromJson(j as Map<String, dynamic>),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<LeaderboardChallengeModel>> _loadLocalChallenges() async {
    try {
      final subjectsList = Get.isRegistered<SubjectsController>()
          ? SubjectsController.instance.subjects
          : [];
      final streamTag = userStream.toLowerCase().trim();
      final isNatural = streamTag == 'natural';
      final Map<String, LeaderboardChallengeModel> challengeMap = {};

      final deleted = await _db.getDeletedChallengeIds();
      deletedChallengeIds.assignAll(deleted);

      // 1. Load previously cached challenges from SharedPreferences
      final cachedList = await _getCachedChallenges();
      for (final c in cachedList) {
        // Skip deleted challenges
        if (deleted.contains(c.id) ||
            (c.setId.isNotEmpty && deleted.contains(c.setId)))
          continue;
        // Only closed or archived challenges belong in completed/past challenges
        if (!c.isClosed && !c.isArchived) continue;

        final aud = c.audience.toLowerCase().trim();
        final matchesAud =
            streamTag.isEmpty ||
            aud == 'both' ||
            aud == streamTag ||
            aud.isEmpty;
        if (!matchesAud) continue;

        if (subjectsList.isNotEmpty && streamTag.isNotEmpty) {
          final subj = subjectsList.firstWhereOrNull(
            (s) => s.id == c.subjectId,
          );
          if (subj != null) {
            final matchesSubj =
                subj.isCommon || (isNatural ? subj.isNatural : !subj.isNatural);
            if (!matchesSubj) continue;
          }
        }
        final key = c.id.isNotEmpty ? c.id : c.setId;
        if (key.isNotEmpty) {
          challengeMap[key] = c;
        }
      }

      // 2. Load downloaded challenge sets from SQLite
      final rows = await _db.getDownloadedChallengeSets();
      for (final r in rows) {
        final cId = r['challenge_id']?.toString() ?? r['id']?.toString() ?? '';
        if (cId.isEmpty || deleted.contains(cId)) continue;

        int sId = (r['subject_id'] as num?)?.toInt() ?? 0;
        final title = r['title']?.toString() ?? 'Challenge Set';
        final aud = (r['audience']?.toString() ?? 'both').toLowerCase().trim();

        final matchesAud =
            streamTag.isEmpty ||
            aud == 'both' ||
            aud == streamTag ||
            aud.isEmpty;
        if (!matchesAud) continue;

        // If subject_id is missing from SQLite row, preserve subject_id from cached model
        if (sId == 0 && challengeMap.containsKey(cId)) {
          sId = challengeMap[cId]!.subjectId;
        }

        if (subjectsList.isNotEmpty && streamTag.isNotEmpty && sId != 0) {
          final subj = subjectsList.firstWhereOrNull((s) => s.id == sId);
          if (subj != null) {
            final matchesSubj =
                subj.isCommon || (isNatural ? subj.isNatural : !subj.isNatural);
            if (!matchesSubj) continue;
          }
        }

        final qRows = await _db.getDownloadedChallengeQuestions(cId);

        String? subjName;
        if (subjectsList.isNotEmpty && sId != 0) {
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
          subjectId: sId != 0 ? sId : (challengeMap[cId]?.subjectId ?? 0),
          subjectName: subjName ?? challengeMap[cId]?.subjectName ?? 'Subject',
          audience: aud,
          questionCount: qRows.isNotEmpty
              ? qRows.length
              : (challengeMap[cId]?.questionCount ?? 0),
          status: 'closed',
          createdAt: challengeMap[cId]?.createdAt ?? DateTime.now(),
          isPremium: isPrem,
        );
      }

      return challengeMap.values.toList();
    } catch (_) {
      return [];
    }
  }

  bool _isLoadingAllChallenges = false;

  Future<void> _applyOfflineFallback({
    bool preserveNonEmptyCompleted = false,
  }) async {
    isOffline.value = true;
    await refreshAttemptStates(checkOnline: false);
    final cached = await _getCachedChallenges();
    final localCounts = await ChallengeCardController.loadLocalQuestionCounts(
      db: _db,
      practiceScores: practiceScores,
    );
    if (availableChallenges.isEmpty && cached.isNotEmpty) {
      availableChallenges.assignAll(
        ChallengeCardController.enrichQuestionCounts(
          cached.where((c) => !c.isClosed && !c.isArchived),
          localCounts: localCounts,
        ),
      );
    } else if (availableChallenges.isNotEmpty) {
      final enrichedAvail = ChallengeCardController.enrichQuestionCounts(
        availableChallenges,
        localCounts: localCounts,
        fallbackChallenges: cached,
      );
      if (ChallengeCardController.questionCountsChanged(
        availableChallenges,
        enrichedAvail,
      )) {
        availableChallenges.assignAll(enrichedAvail);
      }
    }

    final local = ChallengeCardController.enrichQuestionCounts(
      await _loadLocalChallenges(),
      localCounts: localCounts,
      fallbackChallenges: cached,
    );
    if (!preserveNonEmptyCompleted ||
        local.isNotEmpty ||
        completedChallenges.isEmpty) {
      completedChallenges.assignAll(local);
    }
    await refreshDownloadStates();
  }

  Future<void> loadAllChallenges({
    bool showLoading = true,
    bool isManual = false,
  }) async {
    if (_isLoadingAllChallenges && !isManual) return;
    _isLoadingAllChallenges = true;

    if (showLoading && !isManual) {
      isLoading.value = true;
    }
    isRefreshing.value = true;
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
        await _applyOfflineFallback();

        if (isManual) {
          ToastHelper.warning('No internet connection. Showing offline data.');
        }
        return;
      }

      final streamTag = userStream.toLowerCase().trim();
      final isNatural = streamTag == 'natural';
      final subjectsList = Get.isRegistered<SubjectsController>()
          ? SubjectsController.instance.subjects
          : [];

      final isAdmin = UserController.instance.isAdmin.value;

      // Fetch challenges and user attempt states in parallel so completed rounds never flicker
      final challengesFuture = _repo
          .fetchAllChallenges(stream: userStream, isAdmin: isAdmin)
          .timeout(AppTimeouts.query);
      final attemptSnapFuture = ChallengeCardController.loadAttemptStates(
        db: _db,
        repo: _repo,
        checkOnline: true,
        userId: _currentUserId,
        existingAttempted: attemptedIds,
      );

      final allPublished = await challengesFuture;
      final attemptSnap = await attemptSnapFuture;
      final deleted = attemptSnap.deleted;

      final validFiltered = allPublished.where((c) {
        if (deleted.contains(c.id) ||
            (c.setId.isNotEmpty && deleted.contains(c.setId))) {
          return false;
        }
        final aud = c.audience.toLowerCase().trim();
        final matchesAudience =
            streamTag.isEmpty ||
            aud == 'both' ||
            aud == streamTag ||
            aud.isEmpty;
        if (!matchesAudience) return false;

        if (subjectsList.isNotEmpty && streamTag.isNotEmpty) {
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

      // Pre-compute downloaded IDs before committing lists to Rx listeners
      final downloaded = <String>{};
      for (final c in validFiltered) {
        if (await _db.isChallengeDownloaded(c.id, setId: c.setId)) {
          downloaded.add(c.id);
          if (c.setId.isNotEmpty) downloaded.add(c.setId);
        }
      }

      // Apply attempt & download states before updating visible challenge lists
      _applyAttemptSnapshot(attemptSnap);
      downloadedIds.assignAll(downloaded);
      downloadedIds.refresh();

      final cachedPrev = await _getCachedChallenges();
      final localCounts = await ChallengeCardController.loadLocalQuestionCounts(
        db: _db,
        practiceScores: attemptSnap.scores,
      );
      final enriched = ChallengeCardController.enrichQuestionCounts(
        validFiltered,
        localCounts: localCounts,
        fallbackChallenges: [
          ...availableChallenges,
          ...completedChallenges,
          ...cachedPrev,
        ],
      );

      // Partition into Available (live/scheduled) and Completed (closed/ended/archived)
      final available = <LeaderboardChallengeModel>[];
      final closed = <LeaderboardChallengeModel>[];

      for (final c in enriched) {
        if (c.isClosed || c.isArchived) {
          closed.add(c);
        } else {
          available.add(c);
        }
      }

      availableChallenges.assignAll(available);
      completedChallenges.assignAll(closed);
      sortAvailableChallenges();
      isOffline.value = false;

      // Cache all valid challenges for offline resilience
      _saveCachedChallenges(enriched);

      // Prune deleted/stale challenge sets from local SQLite storage
      final validServerIds = <String>{
        ...enriched.map((c) => c.id),
        ...enriched.map((c) => c.setId),
      };
      await _db.pruneDeletedChallengeSets(validServerIds);

      // Fetch real participant counts for all visible challenges
      try {
        final challengeIds = enriched.map((c) => c.id).toList();
        final counts = await _repo
            .fetchParticipantCounts(challengeIds: challengeIds)
            .timeout(AppTimeouts.query);
        participantCounts.assignAll(counts);
      } catch (_) {}

      if (isManual) {
        ToastHelper.success('Challenges refreshed!');
      }
    } catch (e) {
      if (isManual && stopwatch.elapsedMilliseconds < 500) {
        await Future.delayed(
          Duration(milliseconds: 500 - stopwatch.elapsedMilliseconds),
        );
      }
      await _applyOfflineFallback(preserveNonEmptyCompleted: true);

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
      isRefreshing.value = false;
      _isLoadingAllChallenges = false;
    }
  }

  /// Verifies and publishes a draft challenge to make it available (Admin only).
  Future<void> verifyAndPublishChallenge(String challengeId) async {
    try {
      isLoading.value = true;
      final ok = await _repo.verifyAndPublishChallenge(challengeId);
      if (ok) {
        ToastHelper.success('Challenge verified and published!');
        await loadAllChallenges(showLoading: true);
      }
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> refreshDownloadStates() async {
    final downloaded = <String>{};
    for (final c in [...availableChallenges, ...completedChallenges]) {
      final isDown = await _db.isChallengeDownloaded(c.id, setId: c.setId);
      if (isDown) {
        downloaded.add(c.id);
        if (c.setId.isNotEmpty) downloaded.add(c.setId);
      }
    }
    downloadedIds.assignAll(downloaded);
    downloadedIds.refresh();
  }

  bool isDownloaded(String challengeId, {String? setId}) {
    if (downloadedIds.contains(challengeId)) return true;
    if (setId != null && setId.isNotEmpty && downloadedIds.contains(setId)) {
      return true;
    }
    return false;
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

      ChallengeArchiveController.forEachActive((aCtrl) {
        aCtrl.downloadedIds.add(challenge.id);
        if (challenge.setId.isNotEmpty) {
          aCtrl.downloadedIds.add(challenge.setId);
        }
        aCtrl.downloadedIds.refresh();
      });
      ToastHelper.success('Downloaded for offline practice!');
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    } finally {
      isDownloading[challenge.id] = false;
      isDownloading.refresh();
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

      ChallengeArchiveController.forEachActive((aCtrl) {
        aCtrl.downloadedIds.remove(challenge.id);
        if (challenge.setId.isNotEmpty) {
          aCtrl.downloadedIds.remove(challenge.setId);
        }
        aCtrl.downloadedIds.refresh();
      });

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
          'Are you sure you want to remove "${challenge.title}" from your completed challenges list? Your official national leaderboard ranking will remain preserved.',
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

      // 3. Immediately remove from UI lists
      availableChallenges.removeWhere(
        (c) =>
            c.id == challenge.id ||
            c.setId == challenge.id ||
            (challenge.setId.isNotEmpty &&
                (c.id == challenge.setId || c.setId == challenge.setId)),
      );
      completedChallenges.removeWhere(
        (c) =>
            c.id == challenge.id ||
            c.setId == challenge.id ||
            (challenge.setId.isNotEmpty &&
                (c.id == challenge.setId || c.setId == challenge.setId)),
      );

      // 4. Update cached SharedPreferences
      final cached = await _getCachedChallenges();
      final updatedCache = cached
          .where(
            (c) =>
                c.id != challenge.id &&
                c.setId != challenge.id &&
                (challenge.setId.isEmpty ||
                    (c.id != challenge.setId && c.setId != challenge.setId)),
          )
          .toList();
      await _saveCachedChallenges(updatedCache);

      // 5. Update archive controller(s) if open
      ChallengeArchiveController.forEachActive((aCtrl) {
        aCtrl.deletedChallengeIds.add(challenge.id);
        if (challenge.setId.isNotEmpty) {
          aCtrl.deletedChallengeIds.add(challenge.setId);
        }
        aCtrl.downloadedIds.remove(challenge.id);
        aCtrl.downloadedIds.remove(challenge.setId);
        aCtrl.attemptedIds.remove(challenge.id);
        aCtrl.attemptedIds.remove(challenge.setId);
        aCtrl.inProgressIds.remove(challenge.id);
        aCtrl.inProgressIds.remove(challenge.setId);
        aCtrl.challenges.removeWhere(
          (c) =>
              c.id == challenge.id ||
              c.setId == challenge.id ||
              (challenge.setId.isNotEmpty &&
                  (c.id == challenge.setId || c.setId == challenge.setId)),
        );
      });

      ToastHelper.success('Challenge removed from completed list.');
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    }
  }

  String formatCountdown(DateTime target) =>
      ChallengeCardController.formatCountdown(target, now.value);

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
    sortAvailableChallenges();
    unawaited(
      ChallengeCardController.persistSubmittedId(_currentUserId, challengeId),
    );
  }

  bool isAttemptedOrPracticed(String challengeId, {String? setId}) {
    if (attemptedIds.contains(challengeId)) return true;
    if (setId != null && setId.isNotEmpty && attemptedIds.contains(setId)) {
      return true;
    }
    return false;
  }

  /// Determines whether the current user has completed/practiced this challenge
  /// or if the challenge has been placed into completed challenge history.
  bool isChallengeCompleted(LeaderboardChallengeModel challenge) {
    if (isAttemptedOrPracticed(challenge.id, setId: challenge.setId))
      return true;
    if (completedChallenges.any(
      (c) =>
          c.id == challenge.id ||
          (challenge.setId.isNotEmpty && c.setId == challenge.setId),
    )) {
      return true;
    }
    return false;
  }

  int _challengePriority(LeaderboardChallengeModel c) {
    final completed = isChallengeCompleted(c);
    if (c.isLive && !completed) {
      return 0; // Top: Live and not completed
    } else if (c.isScheduled) {
      return 1; // Second: Scheduled
    } else if (c.isLive && completed) {
      return 2; // Third: Live but already completed by user
    } else {
      return 3; // Other available (e.g. draft/verifying)
    }
  }

  /// Sorts available challenges:
  /// 1. Live and not completed challenges at the very top.
  /// 2. Scheduled challenges next.
  /// 3. Live challenges already completed by user.
  /// 4. Other available challenges.
  void sortAvailableChallenges() {
    if (availableChallenges.isEmpty) return;
    final items = List<LeaderboardChallengeModel>.from(availableChallenges);
    items.sort((a, b) {
      final pA = _challengePriority(a);
      final pB = _challengePriority(b);
      if (pA != pB) return pA.compareTo(pB);

      // Same priority tie-breakers:
      if (pA == 0) {
        // Live & uncompleted: closing sooner comes first
        if (a.endsAt != null && b.endsAt != null) {
          final cmp = a.endsAt!.compareTo(b.endsAt!);
          if (cmp != 0) return cmp;
        } else if (a.endsAt != null) {
          return -1;
        } else if (b.endsAt != null) {
          return 1;
        }
        if (a.startsAt != null && b.startsAt != null) {
          return a.startsAt!.compareTo(b.startsAt!);
        }
      } else if (pA == 1) {
        // Scheduled: starting sooner comes first
        if (a.startsAt != null && b.startsAt != null) {
          final cmp = a.startsAt!.compareTo(b.startsAt!);
          if (cmp != 0) return cmp;
        } else if (a.startsAt != null) {
          return -1;
        } else if (b.startsAt != null) {
          return 1;
        }
      } else if (pA == 2) {
        // Live & completed: closing sooner comes first
        if (a.endsAt != null && b.endsAt != null) {
          final cmp = a.endsAt!.compareTo(b.endsAt!);
          if (cmp != 0) return cmp;
        }
      }
      return 0;
    });
    availableChallenges.assignAll(items);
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
      sortAvailableChallenges();
    } catch (_) {}
  }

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
            // Save to local practice cache and SQLite bundle for instant future reviews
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
