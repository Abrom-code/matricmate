import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:matricmate/utils/constants/app_timeouts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:matricmate/data/database/database_service.dart';
import 'package:matricmate/features/challenges/models/challenge_attempt_model.dart';
import 'package:matricmate/features/challenges/models/challenge_leaderboard_entry.dart';
import 'package:matricmate/features/challenges/models/challenge_model.dart';
import 'package:matricmate/features/challenges/models/challenge_question_model.dart';
import 'package:matricmate/features/exam/models/passage_model.dart';
import 'package:matricmate/utils/exceptions/app_failure_model.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/network_manager/network_manager.dart';

class ChallengeRepository {
  late final _sb = Supabase.instance.client;

  Future<void> _checkConnectivity() async {
    final hasInterface = await NetworkManager.instance.hasNetworkInterface();
    if (!hasInterface) {
      throw const AppFailure(
        title: 'No Connection',
        message: 'Challenges require an active internet connection.',
      );
    }
  }

  // ── Fetch Visible Challenges for Student ───────────────────────────────────

  /// Fetches all published challenges (live, scheduled, closed, archived).
  /// If [isAdmin] is true, includes 'draft' and 'verification' challenges for testing.
  Future<List<LeaderboardChallengeModel>> fetchAllChallenges({
    String? stream,
    bool isAdmin = false,
  }) async {
    await _checkConnectivity();

    final allowedStatuses = isAdmin
        ? ['draft', 'verification', 'live', 'scheduled', 'closed', 'archived']
        : ['live', 'scheduled', 'closed', 'archived'];

    dynamic rows;
    try {
      rows = await _sb
          .from('leaderboard_challenges')
          .select(
            '*, subjects(name), challenge_questions(count), challenge_question_sets(*, challenge_questions(count)), challenge_attempts(count)',
          )
          .inFilter('status', allowedStatuses)
          .order('created_at', ascending: false)
          .timeout(AppTimeouts.query);
    } on PostgrestException catch (_) {
      try {
        rows = await _sb
            .from('leaderboard_challenges')
            .select('*, subjects(name), challenge_questions(id), challenge_attempts(count)')
            .inFilter('status', allowedStatuses)
            .order('created_at', ascending: false)
            .timeout(AppTimeouts.query);
      } on PostgrestException catch (_) {
        rows = await _sb
            .from('leaderboard_challenges')
            .select('*, subjects(name), challenge_questions(id)')
            .inFilter('status', allowedStatuses)
            .order('created_at', ascending: false)
            .timeout(AppTimeouts.query);
      }
    }

    final list = (rows as List)
        .map((r) => LeaderboardChallengeModel.fromJson(r as Map<String, dynamic>))
        .toList();

    if (stream != null && stream.isNotEmpty) {
      final s = stream.toLowerCase().trim();
      return list.where((c) {
        final aud = c.audience.toLowerCase().trim();
        return aud == 'both' || aud == s || aud.isEmpty;
      }).toList();
    }
    return list;
  }

  /// Fetches a single challenge by ID regardless of status (`live`, `scheduled`,
  /// `closed`, `archived`, or `draft`). Returns `null` if no record exists.
  Future<LeaderboardChallengeModel?> fetchChallengeById(
    String challengeId,
  ) async {
    final cleanId = challengeId.trim();
    if (cleanId.isEmpty) return null;
    await _checkConnectivity();

    dynamic row;
    try {
      row = await _sb
          .from('leaderboard_challenges')
          .select(
            '*, subjects(name), challenge_questions(count), challenge_question_sets(*, challenge_questions(count)), challenge_attempts(count)',
          )
          .eq('id', cleanId)
          .maybeSingle()
          .timeout(AppTimeouts.query);
    } on PostgrestException catch (_) {
      try {
        row = await _sb
            .from('leaderboard_challenges')
            .select('*, subjects(name), challenge_questions(id), challenge_attempts(count)')
            .eq('id', cleanId)
            .maybeSingle()
            .timeout(AppTimeouts.query);
      } on PostgrestException catch (_) {
        try {
          row = await _sb
              .from('leaderboard_challenges')
              .select('*, subjects(name), challenge_questions(id)')
              .eq('id', cleanId)
              .maybeSingle()
              .timeout(AppTimeouts.query);
        } on PostgrestException catch (_) {
          row = await _sb
              .from('leaderboard_challenges')
              .select('*, subjects(name)')
              .eq('id', cleanId)
              .maybeSingle()
              .timeout(AppTimeouts.query);
        }
      }
    }

    if (row == null) return null;
    return LeaderboardChallengeModel.fromJson(row as Map<String, dynamic>);
  }

  /// Verifies and publishes a draft challenge (Admin only).
  Future<bool> verifyAndPublishChallenge(String challengeId) async {
    try {
      final res = await _sb.rpc(
        'verify_and_publish_challenge',
        params: {'p_challenge_id': challengeId},
      );
      return res == true;
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }

  /// Fetches real participant counts from challenge_attempts (live standings & attempts).
  Future<Map<String, int>> fetchParticipantCounts({List<String>? challengeIds}) async {
    try {
      await _checkConnectivity();

      // 1. Try server-side aggregation RPC (fast and lightweight)
      try {
        final rpcRes = await _sb.rpc('rpc_get_challenge_participant_counts', params: {
          if (challengeIds != null && challengeIds.isNotEmpty)
            'p_challenge_ids': challengeIds,
        }).timeout(AppTimeouts.query);

        if (rpcRes is List) {
          final Map<String, int> counts = {};
          for (final r in rpcRes) {
            final id = r['challenge_id']?.toString() ?? '';
            final count = (r['participant_count'] as num?)?.toInt() ?? 0;
            if (id.isNotEmpty) {
              counts[id] = count;
            }
          }
          return counts;
        }
      } catch (_) {}

      // 2. Fallback: direct query (only for requested challenge IDs)
      if (challengeIds == null || challengeIds.isEmpty) {
        return {};
      }
      final rows = await _sb
          .from('challenge_attempts')
          .select('challenge_id')
          .inFilter('challenge_id', challengeIds)
          .timeout(AppTimeouts.query);
      final Map<String, int> counts = {};
      for (final r in (rows as List)) {
        final id = r['challenge_id']?.toString() ?? '';
        if (id.isNotEmpty) {
          counts[id] = (counts[id] ?? 0) + 1;
        }
      }
      return counts;
    } catch (_) {
      return {};
    }
  }

  /// Fetches challenges that are live or scheduled.
  Future<List<LeaderboardChallengeModel>> fetchVisibleChallenges({
    String? stream,
  }) async {
    await _checkConnectivity();

    // Query active and scheduled rounds
    final query = _sb
        .from('leaderboard_challenges')
        .select('*, subjects(name), challenge_questions(id)')
        .inFilter('status', ['live', 'scheduled'])
        .order('starts_at', ascending: true);

    final rows = await query.timeout(AppTimeouts.sync);
    final list = (rows as List)
        .map((r) => LeaderboardChallengeModel.fromJson(r as Map<String, dynamic>))
        .toList();

    // Filter by stream locally if needed
    if (stream != null && stream.isNotEmpty) {
      final s = stream.toLowerCase();
      return list.where((c) => c.audience.toLowerCase().trim() == 'both' || c.audience.toLowerCase().trim() == s.toLowerCase().trim()).toList();
    }
    return list;
  }

  // ── Attempt Flow ──────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> startAttempt({
    required String challengeId,
    required String userId,
  }) async {
    await _checkConnectivity();

    dynamic res;
    try {
      res = await _sb.rpc('rpc_start_challenge_attempt', params: {
        'p_challenge_id': challengeId,
        'p_user_id': userId,
      }).timeout(AppTimeouts.rpc);
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (e is PostgrestException &&
              (e.code == '42883' ||
                  e.code == 'PGRST202' ||
                  e.message.contains('does not exist') ||
                  e.message.contains('not found')) ||
          msg.contains('not_found')) {
        res = await _sb.rpc('rpc_start_attempt', params: {
          'p_challenge_id': challengeId,
          'p_user_id': userId,
        }).timeout(AppTimeouts.rpc);
      } else {
        rethrow;
      }
    }

    if (res is Map<String, dynamic>) {
      final rawQuestions = res['questions'];
      final List<ChallengeQuestionModel> questions = [];
      final dynamic rawList =
          rawQuestions is String ? jsonDecode(rawQuestions) : rawQuestions;
      if (rawList is List) {
        final parsed = <ChallengeQuestionModel>[];
        final neededPassageIds = <dynamic>{};

        for (final item in rawList) {
          if (item is Map<String, dynamic>) {
            final q = ChallengeQuestionModel.fromJson(item);
            parsed.add(q);
            if (q.passageId != null && q.passage == null) {
              neededPassageIds.add(q.passageId);
            }
          }
        }

        // Fetch unique passages in parallel
        if (neededPassageIds.isNotEmpty) {
          await Future.wait(neededPassageIds.map((id) => getPassage(id)));
        }

        for (final q in parsed) {
          if (q.passageId != null && q.passage == null) {
            questions.add(q.copyWith(passage: _passageCache[q.passageId.toString()]));
          } else {
            questions.add(q);
          }
        }
      }

      // Fallback: If questions are empty from attempt RPC, fetch via review questions query
      if (questions.isEmpty && challengeId.isNotEmpty) {
        try {
          final fallback = await fetchQuestionsForReview(challengeId);
          if (fallback.isNotEmpty) {
            questions.addAll(fallback);
          }
        } catch (_) {}
      }

      return {
        'attempt_id': res['attempt_id']?.toString() ?? '',
        'challenge_id': res['challenge_id']?.toString() ?? '',
        'title': res['title']?.toString() ?? '',
        'duration_seconds': (res['duration_seconds'] as num?)?.toInt() ?? 3600,
        'started_at': res['started_at'] != null
            ? DateTime.tryParse(res['started_at'].toString())?.toLocal()
            : DateTime.now(),
        'ends_at': res['ends_at'] != null
            ? DateTime.tryParse(res['ends_at'].toString())?.toLocal()
            : null,
        'questions': questions,
      };
    }

    throw const AppFailure(
      title: 'Error',
      message: 'Failed to start challenge attempt',
    );
  }

  Future<void> submitAnswer({
    required String attemptId,
    required String questionId,
    required String selectedChoice,
  }) async {
    await _checkConnectivity();

    await _sb.rpc('rpc_submit_answer', params: {
      'p_attempt_id': attemptId,
      'p_question_id': questionId,
      'p_selected_choice': selectedChoice,
    }).timeout(AppTimeouts.rpc);
  }

  /// Batch syncs all local user answers to ensure nothing is missed before final submission.
  Future<void> batchSubmitAnswers({
    required String attemptId,
    required Map<String, String> answers,
  }) async {
    if (answers.isEmpty) return;
    try {
      await _checkConnectivity();

      // 1. Try single batch RPC (1 HTTP request instead of N)
      try {
        await _sb.rpc('rpc_batch_submit_answers', params: {
          'p_attempt_id': attemptId,
          'p_answers': answers,
        }).timeout(AppTimeouts.rpc);
        return;
      } catch (_) {
        // Fall back to individual submission calls if RPC not yet deployed
      }

      // 2. Fallback: concurrent individual calls
      final futures = answers.entries.map((entry) {
        return _sb.rpc('rpc_submit_answer', params: {
          'p_attempt_id': attemptId,
          'p_question_id': entry.key,
          'p_selected_choice': entry.value,
        }).catchError((_) {});
      });
      await Future.wait(futures).timeout(AppTimeouts.sync);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> submitAttempt({
    required String attemptId,
    int? totalTimeSeconds,
  }) async {
    await _checkConnectivity();

    final res = await _sb.rpc('rpc_submit_attempt', params: {
      'p_attempt_id': attemptId,
      if (totalTimeSeconds != null) 'p_total_time_seconds': totalTimeSeconds,
    }).timeout(AppTimeouts.rpc);

    if (res is Map<String, dynamic>) {
      return res;
    }
    return {'success': true};
  }

  Future<List<ChallengeQuestionModel>> fetchQuestionsForReview(
    String challengeId, {
    String? setId,
  }) async {
    await _checkConnectivity();

    List<dynamic> rows = [];

    Future<List<dynamic>> runQuery(PostgrestFilterBuilder builder) async {
      try {
        return await builder.order('order_index', ascending: true).timeout(AppTimeouts.sync);
      } catch (_) {
        return await builder.timeout(AppTimeouts.sync);
      }
    }

    final validSetId = (setId != null &&
            setId.isNotEmpty &&
            setId.toLowerCase() != 'null' &&
            setId != challengeId)
        ? setId
        : null;

    // 1. If we have a distinct set_id, try OR query across challenge_id and set_id
    if (validSetId != null) {
      try {
        rows = await runQuery(
          _sb.from('challenge_questions').select('*').or('challenge_id.eq.$challengeId,set_id.eq.$validSetId'),
        );
      } catch (e) {
        debugPrint('[ChallengeRepo] .or(challenge_id, set_id) failed: $e');
      }
    }

    // 2. Try by set_id directly if available (common in set-based challenge schemas)
    if (rows.isEmpty && validSetId != null) {
      try {
        rows = await runQuery(
          _sb.from('challenge_questions').select('*').eq('set_id', validSetId),
        );
      } catch (e) {
        debugPrint('[ChallengeRepo] .eq(set_id) failed: $e');
      }
    }

    // 3. Try by challenge_id directly
    if (rows.isEmpty && challengeId.isNotEmpty) {
      try {
        rows = await runQuery(
          _sb.from('challenge_questions').select('*').eq('challenge_id', challengeId),
        );
      } catch (e) {
        debugPrint('[ChallengeRepo] .eq(challenge_id) failed: $e');
      }
    }

    // 4. If still empty, check if leaderboard_challenges has set_id
    if (rows.isEmpty && validSetId == null && challengeId.isNotEmpty) {
      try {
        final ch = await _sb
            .from('leaderboard_challenges')
            .select('set_id')
            .eq('id', challengeId)
            .maybeSingle()
            .timeout(AppTimeouts.query);
        final resolvedSetId = ch?['set_id']?.toString();
        if (resolvedSetId != null &&
            resolvedSetId.isNotEmpty &&
            resolvedSetId.toLowerCase() != 'null' &&
            resolvedSetId != challengeId) {
          rows = await runQuery(
            _sb.from('challenge_questions').select('*').eq('set_id', resolvedSetId),
          );
        }
      } catch (e) {
        debugPrint('[ChallengeRepo] set_id lookup fallback failed: $e');
      }
    }

    // 5. Final fallback: challengeId used as set_id
    if (rows.isEmpty && challengeId.isNotEmpty) {
      try {
        rows = await runQuery(
          _sb.from('challenge_questions').select('*').eq('set_id', challengeId),
        );
      } catch (_) {}
    }

    final list = <ChallengeQuestionModel>[];
    final parsed = <ChallengeQuestionModel>[];
    final neededPassageIds = <dynamic>{};

    for (final r in rows) {
      final q = ChallengeQuestionModel.fromJson(r as Map<String, dynamic>);
      parsed.add(q);
      if (q.passageId != null && q.passage == null) {
        neededPassageIds.add(q.passageId);
      }
    }

    if (neededPassageIds.isNotEmpty) {
      await Future.wait(neededPassageIds.map((id) => getPassage(id)));
    }

    for (final q in parsed) {
      if (q.passageId != null && q.passage == null) {
        list.add(q.copyWith(passage: _passageCache[q.passageId.toString()]));
      } else {
        list.add(q);
      }
    }
    return list;
  }

  Future<Map<String, dynamic>?> fetchUserAttempt({
    required String challengeId,
    required String userId,
  }) async {
    try {
      await _checkConnectivity();

      final attemptRow = await _sb
          .from('challenge_attempts')
          .select('*')
          .eq('challenge_id', challengeId)
          .eq('user_id', userId)
          .maybeSingle()
          .timeout(AppTimeouts.query);

      if (attemptRow == null) return null;

      final attemptId = attemptRow['id']?.toString() ?? '';
      final answersRows = await _sb
          .from('challenge_answers')
          .select('question_id, selected_choice, is_correct')
          .eq('attempt_id', attemptId)
          .timeout(AppTimeouts.query);

      final Map<String, String> userAnswers = {};
      for (final a in answersRows) {
        final qId = a['question_id']?.toString() ?? '';
        final choice = a['selected_choice']?.toString() ?? '';
        if (qId.isNotEmpty) {
          userAnswers[qId] = choice;
        }
      }

      return {
        'attempt': ChallengeAttemptModel.fromJson(attemptRow),
        'user_answers': userAnswers,
      };
    } catch (_) {
      return null;
    }
  }

  // ── Leaderboards ──────────────────────────────────────────────────────────

  Future<List<ChallengeLeaderboardEntry>> fetchLeaderboard({
    required String challengeId,
    String? stream,
    int limit = 10,
  }) async {
    await _checkConnectivity();

    try {
      final res = await _sb.rpc('rpc_get_leaderboard', params: {
        'p_challenge_id': challengeId,
        if (stream != null && stream.isNotEmpty && stream != 'all' && stream != 'both')
          'p_stream': stream,
        'p_limit': limit,
      }).timeout(AppTimeouts.sync);

      if (res is List) {
        return res
            .map((r) => ChallengeLeaderboardEntry.fromJson(r as Map<String, dynamic>))
            .toList();
      }
    } catch (e) {
      debugPrint('[ChallengeRepo] rpc_get_leaderboard failed: $e');
      // Fallback: direct query on challenge_attempts
    }

    try {
      var query = _sb
          .from('challenge_attempts')
          .select('*, users(first_name, last_name)')
          .eq('challenge_id', challengeId)
          .eq('status', 'submitted');

      if (stream != null && stream.isNotEmpty && stream != 'all' && stream != 'both') {
        query = query.ilike('stream', stream);
      }

      final rows = await query
          .order('score', ascending: false)
          .order('total_time_seconds', ascending: true)
          .order('submitted_at', ascending: true)
          .limit(limit)
          .timeout(AppTimeouts.sync);

      final list = <ChallengeLeaderboardEntry>[];
      for (int i = 0; i < rows.length; i++) {
        final r = rows[i];
        final user = r['users'] as Map<String, dynamic>? ?? {};
        final sc = (r['score'] as num?)?.toInt() ?? 0;
        list.add(ChallengeLeaderboardEntry(
          rank: i + 1,
          userId: r['user_id']?.toString() ?? '',
          firstName: user['first_name']?.toString() ?? 'Student',
          lastName: user['last_name']?.toString() ?? '',
          stream: r['stream']?.toString() ?? '',
          score: sc,
          totalTimeSeconds: (r['total_time_seconds'] as num?)?.toInt() ?? 0,
          correctCount: sc,
          incorrectCount: (r['incorrect_count'] as num?)?.toInt() ?? 0,
          notDoneCount: (r['not_done_count'] as num?)?.toInt() ?? 0,
          challengesTaken: 1,
        ));
      }
      return list;
    } catch (e) {
      debugPrint('[ChallengeRepo] fetchLeaderboard fallback failed: $e');
    }

    return [];
  }

  /// Fetches the current user's personal standing and rank when not in Top 10.
  Future<ChallengeLeaderboardEntry?> fetchUserChallengeStanding({
    required String challengeId,
    required String userId,
    String? stream,
  }) async {
    try {
      await _checkConnectivity();

      final userAttempt = await _sb
          .from('challenge_attempts')
          .select('*, users(first_name, last_name)')
          .eq('challenge_id', challengeId)
          .eq('user_id', userId)
          .eq('status', 'submitted')
          .maybeSingle()
          .timeout(AppTimeouts.query);

      if (userAttempt == null) return null;

      final score = (userAttempt['score'] as num?)?.toInt() ?? 0;
      final time = (userAttempt['total_time_seconds'] as num?)?.toInt() ??
          (userAttempt['time_spent_seconds'] as num?)?.toInt() ??
          0;

      // Count how many participants placed higher
      var countQuery = _sb
          .from('challenge_attempts')
          .count(CountOption.exact)
          .eq('challenge_id', challengeId)
          .eq('status', 'submitted');

      if (stream != null && stream.isNotEmpty && stream != 'all' && stream != 'both') {
        countQuery = countQuery.ilike('stream', stream);
      }

      final higherRes = await countQuery
          .or('score.gt.$score,and(score.eq.$score,total_time_seconds.lt.$time)')
          .timeout(AppTimeouts.query);

      final rank = higherRes + 1;
      final user = userAttempt['users'] as Map<String, dynamic>? ?? {};

      return ChallengeLeaderboardEntry(
        rank: rank,
        userId: userId,
        firstName: user['first_name']?.toString() ?? 'Student',
        lastName: user['last_name']?.toString() ?? '',
        stream: userAttempt['stream']?.toString() ?? '',
        score: score,
        totalTimeSeconds: time,
        correctCount: score,
        incorrectCount: (userAttempt['incorrect_count'] as num?)?.toInt() ?? 0,
        notDoneCount: (userAttempt['not_done_count'] as num?)?.toInt() ?? 0,
        challengesTaken: 1,
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<ChallengeLeaderboardEntry>> fetchPeriodLeaderboard({
    required String stream,
    required String period, // 'week', 'month', or 'year'
    DateTime? periodStart,
    int limit = 10,
  }) async {
    await _checkConnectivity();

    // 1. Try RPC first
    try {
      final res = await _sb.rpc('rpc_get_period_leaderboard', params: {
        'p_stream': (stream.isEmpty || stream == 'all' || stream == 'both') ? 'all' : stream,
        'p_period': period,
        if (periodStart != null)
          'p_period_start': periodStart.toIso8601String().split('T').first,
        'p_limit': limit,
      }).timeout(AppTimeouts.sync);

      if (res is List && res.isNotEmpty) {
        return res
            .map((r) => ChallengeLeaderboardEntry.fromJson(r as Map<String, dynamic>))
            .toList();
      }
    } catch (e) {
      debugPrint('[ChallengeRepo] rpc_get_period_leaderboard failed: $e');
    }

    // 2. Direct aggregation from challenge_attempts (100% resilient fallback)
    try {
      final now = DateTime.now();
      DateTime startDate;
      if (periodStart != null) {
        startDate = periodStart;
      } else if (period == 'week') {
        final daysFromMon = (now.weekday - 1);
        startDate = DateTime(now.year, now.month, now.day - daysFromMon);
      } else if (period == 'year') {
        startDate = DateTime(now.year, 1, 1);
      } else {
        startDate = DateTime(now.year, now.month, 1);
      }

      var query = _sb
          .from('challenge_attempts')
          .select('*, users(first_name, last_name)')
          .eq('status', 'submitted')
          .gte('submitted_at', startDate.toIso8601String());

      if (stream.isNotEmpty && stream != 'all' && stream != 'both') {
        query = query.ilike('stream', stream);
      }

      final rows = await query
          .order('submitted_at', ascending: false)
          .limit(500)
          .timeout(AppTimeouts.sync);

      final userMap = <String, Map<String, dynamic>>{};
      for (final r in rows) {
        final userId = r['user_id']?.toString() ?? '';
        if (userId.isEmpty) continue;

        final user = r['users'] as Map<String, dynamic>? ?? {};
        final score = (r['score'] as num?)?.toInt() ?? 0;
        final timeSec = (r['total_time_seconds'] as num?)?.toInt() ?? 0;
        final st = r['stream']?.toString() ?? stream;

        if (!userMap.containsKey(userId)) {
          userMap[userId] = {
            'user_id': userId,
            'first_name': user['first_name']?.toString() ?? 'Student',
            'last_name': user['last_name']?.toString() ?? '',
            'stream': st,
            'total_score': score,
            'total_time_seconds': timeSec,
            'challenges_taken': 1,
          };
        } else {
          final existing = userMap[userId]!;
          existing['total_score'] = (existing['total_score'] as int) + score;
          existing['total_time_seconds'] = (existing['total_time_seconds'] as int) + timeSec;
          existing['challenges_taken'] = (existing['challenges_taken'] as int) + 1;
        }
      }

      // If userMap is empty, include all submitted attempts to display available records
      if (userMap.isEmpty && rows.isNotEmpty) {
        for (final r in rows) {
          final userId = r['user_id']?.toString() ?? '';
          if (userId.isEmpty) continue;

          final user = r['users'] as Map<String, dynamic>? ?? {};
          final score = (r['score'] as num?)?.toInt() ?? 0;
          final timeSec = (r['total_time_seconds'] as num?)?.toInt() ?? 0;
          final st = r['stream']?.toString() ?? stream;

          if (!userMap.containsKey(userId)) {
            userMap[userId] = {
              'user_id': userId,
              'first_name': user['first_name']?.toString() ?? 'Student',
              'last_name': user['last_name']?.toString() ?? '',
              'stream': st,
              'total_score': score,
              'total_time_seconds': timeSec,
              'challenges_taken': 1,
            };
          } else {
            final existing = userMap[userId]!;
            existing['total_score'] = (existing['total_score'] as int) + score;
            existing['total_time_seconds'] = (existing['total_time_seconds'] as int) + timeSec;
            existing['challenges_taken'] = (existing['challenges_taken'] as int) + 1;
          }
        }
      }

      final sortedList = userMap.values.toList()
        ..sort((a, b) {
          final scoreComp = (b['total_score'] as int).compareTo(a['total_score'] as int);
          if (scoreComp != 0) return scoreComp;
          return (a['total_time_seconds'] as int).compareTo(b['total_time_seconds'] as int);
        });

      final result = <ChallengeLeaderboardEntry>[];
      for (int i = 0; i < sortedList.length && i < limit; i++) {
        final item = sortedList[i];
        result.add(ChallengeLeaderboardEntry(
          rank: i + 1,
          userId: item['user_id'] as String,
          firstName: item['first_name'] as String,
          lastName: item['last_name'] as String,
          stream: item['stream'] as String,
          score: item['total_score'] as int,
          totalTimeSeconds: item['total_time_seconds'] as int,
          correctCount: item['total_score'] as int,
          challengesTaken: item['challenges_taken'] as int,
          periodStart: startDate.toIso8601String().split('T').first,
        ));
      }

      return result;
    } catch (_) {}

    return [];
  }

  // ── Archive & Offline Bundle ──────────────────────────────────────────────

  Future<List<LeaderboardChallengeModel>> fetchClosedChallenges({
    int? subjectId,
    String? stream,
  }) async {
    await _checkConnectivity();

    var query = _sb
        .from('leaderboard_challenges')
        .select('*, subjects(name), challenge_questions(id)')
        .inFilter('status', ['closed', 'archived']);

    if (subjectId != null) {
      query = query.eq('subject_id', subjectId);
    }

    final rows = await query.order('ends_at', ascending: false).timeout(AppTimeouts.sync);
    final list = (rows as List)
        .map((r) => LeaderboardChallengeModel.fromJson(r as Map<String, dynamic>))
        .toList();

    if (stream != null && stream.isNotEmpty) {
      final s = stream.toLowerCase();
      return list.where((c) => c.audience.toLowerCase().trim() == 'both' || c.audience.toLowerCase().trim() == s.toLowerCase().trim()).toList();
    }
    return list;
  }

  /// Fetches challenges of ALL statuses across all subjects or a specific subject (used by archive/list screen).
  Future<List<LeaderboardChallengeModel>> fetchAllSubjectChallenges({
    int? subjectId,
    String? stream,
  }) async {
    await _checkConnectivity();

    dynamic rows;
    try {
      var query = _sb
          .from('leaderboard_challenges')
          .select(
            '*, subjects(name), challenge_questions(count), challenge_question_sets(*, challenge_questions(count)), challenge_attempts(count)',
          )
          .inFilter('status', ['live', 'scheduled', 'closed', 'archived']);
      if (subjectId != null) {
        query = query.eq('subject_id', subjectId);
      }
      rows = await query.order('created_at', ascending: false).timeout(AppTimeouts.query);
    } on PostgrestException catch (_) {
      var query = _sb
          .from('leaderboard_challenges')
          .select('*, subjects(name), challenge_questions(id)')
          .inFilter('status', ['live', 'scheduled', 'closed', 'archived']);
      if (subjectId != null) {
        query = query.eq('subject_id', subjectId);
      }
      rows = await query.order('created_at', ascending: false).timeout(AppTimeouts.query);
    }
    final list = (rows as List)
        .map((r) => LeaderboardChallengeModel.fromJson(r as Map<String, dynamic>))
        .toList();

    if (stream != null && stream.isNotEmpty) {
      final s = stream.toLowerCase();
      return list.where((c) => c.audience.toLowerCase().trim() == 'both' || c.audience.toLowerCase().trim() == s.toLowerCase().trim()).toList();
    }
    return list;
  }

  /// Fetches challenges of ALL statuses for a specific subject (used by archive/list screen).
  Future<List<LeaderboardChallengeModel>> fetchSubjectChallenges({
    required int subjectId,
    String? stream,
  }) => fetchAllSubjectChallenges(subjectId: subjectId, stream: stream);

  final Map<String, PassageModel> _passageCache = {};

  Future<PassageModel?> getPassage(dynamic passageId) async {
    if (passageId == null) return null;
    final pidStr = passageId.toString().trim();
    if (pidStr.isEmpty || pidStr == 'null') return null;

    if (_passageCache.containsKey(pidStr)) return _passageCache[pidStr];

    final numericId = int.tryParse(pidStr);

    // 1. Try local SQLite (if numeric ID, check local passages table)
    if (numericId != null) {
      try {
        final local = await DatabaseService.instance.getPassage(numericId);
        if (local.id != -1 && local.content.isNotEmpty && local.content != 'No passage found') {
          _passageCache[pidStr] = local;
          return local;
        }
      } catch (_) {}
    }

    // 2. Try Supabase challenge_passages table (primary for challenges)
    try {
      final row = await _sb
          .from('challenge_passages')
          .select()
          .eq('id', pidStr)
          .maybeSingle()
          .timeout(AppTimeouts.query);
      if (row != null) {
        final p = PassageModel(
          id: numericId ?? -1,
          title: row['title']?.toString(),
          content: row['content']?.toString() ?? '',
          imageUrl: row['image_url']?.toString(),
        );
        _passageCache[pidStr] = p;
        return p;
      }
    } catch (_) {}

    // 3. Try Supabase regular passages table if numeric
    if (numericId != null) {
      try {
        final row = await _sb.from('passages').select().eq('id', numericId).maybeSingle().timeout(AppTimeouts.query);
        if (row != null) {
          final p = PassageModel.fromJson(row);
          _passageCache[pidStr] = p;
          try {
            await DatabaseService.instance.insetData('passages', p.toMap());
          } catch (_) {}
          return p;
        }
      } catch (_) {}
    }

    return null;
  }

  Future<Map<String, dynamic>> fetchChallengeBundle({
    required String challengeId,
    required String userId,
  }) async {
    await _checkConnectivity();

    Map<String, dynamic>? chRow;
    try {
      chRow = await _sb
          .from('leaderboard_challenges')
          .select('*, subjects(name)')
          .eq('id', challengeId)
          .single()
          .timeout(AppTimeouts.sync);
    } catch (_) {
      chRow = await _sb
          .from('leaderboard_challenges')
          .select('*')
          .eq('id', challengeId)
          .single()
          .timeout(AppTimeouts.sync);
    }

    final rawSetId = chRow['set_id']?.toString();
    final setId = (rawSetId != null && rawSetId.isNotEmpty && rawSetId.toLowerCase() != 'null')
        ? rawSetId
        : null;

    final questions = await fetchQuestionsForReview(challengeId, setId: setId);

    if (questions.isEmpty) {
      throw const AppFailure(
        title: 'Download Unavailable',
        message: 'Questions for this challenge are not available for offline download.',
      );
    }

    final effectiveSetId = setId ?? challengeId;
    final questionsList = questions.map((q) => {
      'id': q.id,
      'set_id': q.setId.isNotEmpty ? q.setId : effectiveSetId,
      'order_index': q.orderIndex,
      'question_text': q.questionText,
      'choices': q.choices,
      'correct_choice': q.correctChoice,
      'explanation': q.explanation,
      'explanation_en': q.explanationEn,
      'explanation_am': q.explanationAm,
      'image_url': q.imageUrl,
      'passage_id': q.passageId,
      if (q.passage != null) 'passage': q.passage!.toMap(),
    }).toList();

    final rawPrem = chRow['is_premium'];
    final isPrem = rawPrem == null
        ? 1
        : ((rawPrem == false || rawPrem == 0 || rawPrem == '0' || rawPrem == 'false') ? 0 : 1);

    return {
      'id': chRow['id']?.toString() ?? '',
      'challenge_id': chRow['id']?.toString() ?? '',
      'set_id': effectiveSetId,
      'subject_id': (chRow['subject_id'] as num?)?.toInt() ?? 0,
      'title': chRow['title']?.toString() ?? 'Challenge',
      'audience': chRow['audience']?.toString() ?? 'both',
      'is_premium': isPrem,
      'questions': questionsList,
    };
  }

  /// Single combined query to fetch both submitted and in-progress attempts in 1 HTTP request.
  Future<Map<String, Set<String>>> fetchUserChallengeAttemptIds(String userId) async {
    try {
      final rows = await _sb
          .from('challenge_attempts')
          .select('challenge_id, status')
          .eq('user_id', userId)
          .timeout(AppTimeouts.query);

      final Set<String> submitted = {};
      final Set<String> inProgress = {};

      for (final r in rows) {
        final cid = r['challenge_id']?.toString() ?? '';
        if (cid.isEmpty) continue;
        final status = r['status']?.toString();
        if (status == 'in_progress') {
          inProgress.add(cid);
        } else {
          submitted.add(cid);
        }
      }
      return {
        'submitted': submitted,
        'inProgress': inProgress,
      };
    } catch (_) {
      return {'submitted': <String>{}, 'inProgress': <String>{}};
    }
  }

  Future<Set<String>> fetchUserSubmittedChallengeIds(String userId) async {
    final result = await fetchUserChallengeAttemptIds(userId);
    return result['submitted'] ?? {};
  }

  Future<Set<String>> fetchUserInProgressChallengeIds(String userId) async {
    final result = await fetchUserChallengeAttemptIds(userId);
    return result['inProgress'] ?? {};
  }

  /// Fetches the user's aggregate standing for a weekly/monthly/yearly period when not in Top 10.
  Future<ChallengeLeaderboardEntry?> fetchUserPeriodStanding({
    required String stream,
    required String period,
    required String userId,
    DateTime? periodStart,
  }) async {
    try {
      await _checkConnectivity();
      final now = DateTime.now();
      DateTime startDate;
      if (periodStart != null) {
        startDate = periodStart;
      } else if (period == 'week') {
        final daysFromMon = (now.weekday - 1);
        startDate = DateTime(now.year, now.month, now.day - daysFromMon);
      } else if (period == 'year') {
        startDate = DateTime(now.year, 1, 1);
      } else {
        startDate = DateTime(now.year, now.month, 1);
      }

      // 1. Try RPC with a large limit to obtain exact dense rank
      try {
        final pStream =
            (stream.isEmpty || stream == 'all' || stream == 'both') ? 'all' : stream;
        final res = await _sb.rpc('rpc_get_period_leaderboard', params: {
          'p_stream': pStream,
          'p_period': period,
          if (periodStart != null)
            'p_period_start': periodStart.toIso8601String().split('T').first,
          'p_limit': 1000,
        }).timeout(AppTimeouts.sync);

        if (res is List && res.isNotEmpty) {
          for (final item in res) {
            if (item is Map<String, dynamic> &&
                item['user_id']?.toString() == userId) {
              return ChallengeLeaderboardEntry.fromJson(item);
            }
          }
        }
      } catch (e) {
        debugPrint(
            '[ChallengeRepo] rpc_get_period_leaderboard user standing check: $e');
      }

      // 2. Direct aggregation fallback
      final userRows = await _sb
          .from('challenge_attempts')
          .select(
              'score, total_time_seconds, time_spent_seconds, users(first_name, last_name)')
          .eq('user_id', userId)
          .eq('status', 'submitted')
          .gte('submitted_at', startDate.toIso8601String())
          .timeout(AppTimeouts.query);

      if (userRows.isEmpty) return null;

      int userScore = 0;
      int userTime = 0;
      for (final r in userRows) {
        userScore += (r['score'] as num?)?.toInt() ?? 0;
        final t = (r['total_time_seconds'] as num?)?.toInt() ??
            (r['time_spent_seconds'] as num?)?.toInt() ??
            0;
        userTime += t;
      }

      // Compute rank among participants in the period
      int computedRank = 1;
      try {
        var query = _sb
            .from('challenge_attempts')
            .select('user_id, score, total_time_seconds, time_spent_seconds')
            .eq('status', 'submitted')
            .gte('submitted_at', startDate.toIso8601String());

        if (stream.isNotEmpty && stream != 'all' && stream != 'both') {
          query = query.ilike('stream', stream);
        }

        final allRows =
            await query.limit(1000).timeout(AppTimeouts.sync);

        final userAggregates = <String, Map<String, int>>{};
        for (final r in allRows) {
          final uid = r['user_id']?.toString() ?? '';
          if (uid.isEmpty) continue;
          final s = (r['score'] as num?)?.toInt() ?? 0;
          final t = (r['total_time_seconds'] as num?)?.toInt() ??
              (r['time_spent_seconds'] as num?)?.toInt() ??
              0;

          if (!userAggregates.containsKey(uid)) {
            userAggregates[uid] = {'score': s, 'time': t};
          } else {
            final existing = userAggregates[uid]!;
            existing['score'] = (existing['score'] ?? 0) + s;
            existing['time'] = (existing['time'] ?? 0) + t;
          }
        }

        int higherCount = 0;
        for (final entry in userAggregates.entries) {
          if (entry.key != userId) {
            final otherScore = entry.value['score'] ?? 0;
            final otherTime = entry.value['time'] ?? 0;
            if (otherScore > userScore ||
                (otherScore == userScore && otherTime < userTime)) {
              higherCount++;
            }
          }
        }
        computedRank = higherCount + 1;
      } catch (e) {
        debugPrint(
            '[ChallengeRepo] compute user period rank fallback error: $e');
      }

      final user = (userRows.first['users'] as Map<String, dynamic>?) ?? {};

      return ChallengeLeaderboardEntry(
        rank: computedRank,
        userId: userId,
        firstName: user['first_name']?.toString() ?? 'Student',
        lastName: user['last_name']?.toString() ?? '',
        stream: stream,
        score: userScore,
        totalTimeSeconds: userTime,
        correctCount: userScore,
        challengesTaken: userRows.length,
        periodStart: startDate.toIso8601String().split('T').first,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> deleteChallengeAttempt({
    required String challengeId,
    required String userId,
  }) async {
    try {
      await _sb
          .from('challenge_attempts')
          .delete()
          .eq('challenge_id', challengeId)
          .eq('user_id', userId)
          .timeout(AppTimeouts.bestEffort);
    } catch (_) {
      // Best-effort if offline or RLS restrictions
    }
  }
}
