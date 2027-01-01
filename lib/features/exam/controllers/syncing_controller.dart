import 'package:get/get.dart';
import 'package:matricmate/data/database/database_service.dart';
import 'package:matricmate/data/repositories/exam/subject_repository.dart';
import 'package:matricmate/data/repositories/exam/sync_repository.dart';
import 'package:matricmate/data/repositories/notes/notes_repository.dart';
import 'package:matricmate/features/exam/controllers/chapter_controller.dart';
import 'package:matricmate/features/exam/controllers/entrance_exams_controller.dart';
import 'package:matricmate/features/exam/controllers/subjects_controller.dart';
import 'package:matricmate/features/exam/models/chapter_model.dart';
import 'package:matricmate/features/exam/models/passage_model.dart';
import 'package:matricmate/features/exam/models/question_model.dart';
import 'package:matricmate/features/exam/models/subject_model.dart';
import 'package:matricmate/features/exam/models/test_model.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/helpers/helper_functions.dart';
import 'package:matricmate/utils/helpers/test_access_helper.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';
import 'package:matricmate/utils/local_storage/sync_prefs.dart';
import 'package:matricmate/utils/network_manager/network_manager.dart';
import 'package:sqflite/sqflite.dart';

class SyncingController extends GetxController {
  static SyncingController get instance => Get.find();

  final SubjectRepository _subjectRepo = SubjectRepository();
  final SyncRepository _syncRepository = SyncRepository();

  final refreshing = false.obs;
  final entranceSyncing = false.obs;

  /// Tracks active subject IDs during per-subject syncs for granular UI feedback
  final RxSet<int> syncingSubjectIds = <int>{}.obs;

  bool isSyncingSubject(int subjectId) => syncingSubjectIds.contains(subjectId);

  /// Coalescing in-flight syncs to prevent concurrent duplicate network runs.
  Future<bool>? _inFlightSyncAll;
  Future<void>? _inFlightEntranceSync;

  /// Cooldown window between full remote roundtrips during pull-to-refresh.
  static const Duration _syncCooldown = Duration(seconds: 30);
  DateTime? _lastSyncAllCompletedAt;
  DateTime? _lastEntranceSyncCompletedAt;

  // ── Single Subject Sync (granular on-demand sync) ─────────────────────────

  Future<bool> syncSingleSubject(
    int subjectId, {
    String? subjectName,
    bool showUiLoading = true,
  }) async {
    if (syncingSubjectIds.contains(subjectId)) return true;

    ChapterController? activeChapterCtrl;
    if (Get.isRegistered<ChapterController>()) {
      final ctrl = ChapterController.instance;
      if (ctrl.subjectId == subjectId) {
        activeChapterCtrl = ctrl;
        activeChapterCtrl.isSyncing.value = true;
      }
    }

    try {
      syncingSubjectIds.add(subjectId);

      final isConnected = await NetworkManager.instance.isConnected();
      if (!isConnected) {
        if (showUiLoading) {
          ToastHelper.warning('No Internet connection!');
        }
        return false;
      }

      final syncStarted = DateTime.now().toUtc();
      final since = await SyncPrefs.lastSubjectSync(subjectId);

      // 1. Sync chapter & grade tests, questions, and passages for this subject
      await _syncChapterContent([subjectId.toString()], since: since);

      // 2. Save sync timestamp
      await SyncPrefs.saveSubjectSync(subjectId, syncStarted);

      // 3. Reload ChapterController if active for this subject
      if (activeChapterCtrl != null) {
        await activeChapterCtrl.loadSubjectChapters(subjectId);
      } else if (Get.isRegistered<ChapterController>()) {
        final chapterCtrl = ChapterController.instance;
        if (chapterCtrl.subjectId == subjectId) {
          await chapterCtrl.loadSubjectChapters(subjectId);
        }
      }

      // 4. Reload SubjectsController local subjects
      await SubjectsController.instance.loadLocalSubjects();

      if (showUiLoading) {
        final name = subjectName ?? 'Subject';
        ToastHelper.success('$name updated successfully!');
      }

      return true;
    } catch (e) {
      if (showUiLoading) {
        AppExceptionHandler.handleResponse(e);
      }
      return false;
    } finally {
      activeChapterCtrl?.isSyncing.value = false;
      syncingSubjectIds.remove(subjectId);
    }
  }

  // ── Entrance & Model Exams Sync for a Single Subject ─────────────────────

  Future<bool> syncEntranceExamsForSubject(
    int subjectId, {
    String? subjectName,
    bool showUiLoading = true,
  }) async {
    if (syncingSubjectIds.contains(subjectId)) return true;

    EntranceExamsController? activeEntranceCtrl;
    if (Get.isRegistered<EntranceExamsController>()) {
      final ctrl = EntranceExamsController.instance;
      if (ctrl.subjectId == subjectId) {
        activeEntranceCtrl = ctrl;
        activeEntranceCtrl.isSyncing.value = true;
      }
    }

    try {
      syncingSubjectIds.add(subjectId);

      final isConnected = await NetworkManager.instance.isConnected();
      if (!isConnected) {
        if (showUiLoading) {
          ToastHelper.warning('No Internet connection!');
        }
        return false;
      }

      final syncStarted = DateTime.now().toUtc();
      final since = await SyncPrefs.lastSubjectEntranceSync(subjectId);

      // Download/delta-sync entrance and model tests for this subject
      await _syncRepository.downloadEntranceTests([subjectId], since: since);

      // Mark subject as entrance downloaded in SQLite
      final db = await DatabaseService.instance.database;
      await db.update(
        'subjects',
        {'is_entrance_downloaded': 1},
        where: 'id = ?',
        whereArgs: [subjectId],
      );

      // Save timestamp
      await SyncPrefs.saveSubjectEntranceSync(subjectId, syncStarted);

      // Refresh remote counts and reload local subjects
      await SubjectsController.instance.refreshEntranceCountsFromRemote();
      await SubjectsController.instance.loadLocalSubjects();

      // Reload EntranceExamsController if currently active for this subject
      if (activeEntranceCtrl != null) {
        await activeEntranceCtrl.loadAllExams(subjectId);
      } else if (Get.isRegistered<EntranceExamsController>()) {
        final entranceCtrl = EntranceExamsController.instance;
        if (entranceCtrl.subjectId == subjectId) {
          await entranceCtrl.loadAllExams(subjectId);
        }
      }

      if (showUiLoading) {
        final name = subjectName ?? 'Subject';
        ToastHelper.success('$name exams updated!');
      }

      return true;
    } catch (e) {
      if (showUiLoading) {
        AppExceptionHandler.handleResponse(e);
      }
      return false;
    } finally {
      activeEntranceCtrl?.isSyncing.value = false;
      syncingSubjectIds.remove(subjectId);
    }
  }

  // ── Entrance-only sync (from entrance screen button) ─────────────────────

  Future<void> syncEntranceExams({bool force = false}) async {
    // If a sync is already running, wait for it rather than launching a duplicate
    if (_inFlightEntranceSync != null) {
      return _inFlightEntranceSync!;
    }

    // Pull-to-refresh cooldown: if completed recently and not forced, reload SQLite state
    if (!force && _lastEntranceSyncCompletedAt != null) {
      final elapsed = DateTime.now().difference(_lastEntranceSyncCompletedAt!);
      if (elapsed < _syncCooldown) {
        await SubjectsController.instance.loadLocalSubjects();
        return;
      }
    }

    final future = _performSyncEntranceExams();
    _inFlightEntranceSync = future;
    try {
      await future;
      _lastEntranceSyncCompletedAt = DateTime.now();
    } finally {
      _inFlightEntranceSync = null;
    }
  }

  Future<void> _performSyncEntranceExams() async {
    try {
      entranceSyncing.value = true;

      final isConnected = await NetworkManager.instance.isConnected();
      if (!isConnected) {
        ToastHelper.warning('No Internet!');
        entranceSyncing.value = false;
        return;
      }

      // Don't run while a per-subject entrance download is already in progress
      if (SubjectsController.instance.entranceDownloadStep.isNotEmpty) {
        ToastHelper.warning('A download is already in progress. Please wait.');
        entranceSyncing.value = false;
        return;
      }

      final localSubjects = await _subjectRepo.getLocalSubjects();

      if (localSubjects.isEmpty) {
        ToastHelper.warning('No subjects found. Sync from home first.');
        return;
      }

      final syncStarted = DateTime.now().toUtc();
      final since = await SyncPrefs.lastEntranceSync();

      // Sync content only for subjects the user has downloaded
      final downloadedIds = localSubjects
          .where((s) => (s['is_downloaded'] ?? 0) == 1 || (s['is_entrance_downloaded'] ?? 0) == 1)
          .map((s) => s['id'] as int)
          .toList();

      if (downloadedIds.isNotEmpty) {
        await _syncRepository.downloadEntranceTests(
          downloadedIds,
          since: since,
        );

        // Mark subjects that now have entrance tests as downloaded
        final db = await DatabaseService.instance.database;
        final entranceSubjectRows = await db.rawQuery(
          'SELECT DISTINCT subject_id FROM tests WHERE subject_id IN (${downloadedIds.map((_) => '?').join(',')}) AND type IN (\'entrance\', \'model\')',
          downloadedIds,
        );
        for (final row in entranceSubjectRows) {
          await db.update(
            'subjects',
            {'is_entrance_downloaded': 1},
            where: 'id = ?',
            whereArgs: [row['subject_id']],
          );
        }

        await SyncPrefs.saveEntranceSync(syncStarted);
      }

      // Refresh entrance counts from remote and reload subjects
      await SubjectsController.instance.refreshEntranceCountsFromRemote();
      await SubjectsController.instance.loadLocalSubjects();

      ToastHelper.success(
        downloadedIds.isNotEmpty
            ? (since == null
                  ? 'Entrance exams loaded!'
                  : 'Entrance exams updated!')
            : 'Exam counts refreshed!',
      );
    } catch (e) {
      AppExceptionHandler.handleResponse(e);
    } finally {
      entranceSyncing.value = false;
    }
  }

  // ── Full sync (from home screen button) ──────────────────────────────────

  Future<bool> syncAll({bool showUiLoading = true, bool force = false}) async {
    // 1. If another syncAll is already in progress, coalesce and wait for it.
    if (_inFlightSyncAll != null) {
      return _inFlightSyncAll!;
    }

    // 2. Pull-to-refresh cooldown: if sync completed recently and not forced,
    // quickly ensure local SQLite data is loaded in state without hitting remote network.
    if (!force && _lastSyncAllCompletedAt != null) {
      final elapsed = DateTime.now().difference(_lastSyncAllCompletedAt!);
      if (elapsed < _syncCooldown) {
        await SubjectsController.instance.loadLocalSubjects();
        return true;
      }
    }

    final future = _performSyncAll(showUiLoading: showUiLoading);
    _inFlightSyncAll = future;
    try {
      final success = await future;
      if (success) {
        _lastSyncAllCompletedAt = DateTime.now();
      }
      return success;
    } finally {
      _inFlightSyncAll = null;
    }
  }

  Future<bool> _performSyncAll({bool showUiLoading = true}) async {
    try {
      if (showUiLoading) {
        refreshing.value = true;
      }

      final isConnected = await NetworkManager.instance.isConnected();
      if (!isConnected) {
        if (showUiLoading) {
          ToastHelper.warning('No Internet!');
          refreshing.value = false;
        }
        return false;
      }

      // Capture all timestamps BEFORE any network call
      final syncStarted = DateTime.now().toUtc();
      final results = await Future.wait([
        SyncPrefs.lastSubjectsSync(),
        SyncPrefs.lastChaptersSync(),
        SyncPrefs.lastNotesSync(),
        UserController.instance.fetchUserRecord(),
      ]);

      final sinceSubjects = results[0] as DateTime?;
      final sinceChapters = results[1] as DateTime?;
      final sinceNotes = results[2] as DateTime?;
      final isValidUser = results[3] as bool;

      // Sync subjects (delta)
      await syncSubjects(since: sinceSubjects);
      await SyncPrefs.saveSubjectsSync(syncStarted);

      // Sync notes metadata for all active subjects (lightweight delta sync)
      await _syncNotesMetadata(since: sinceNotes);
      await SyncPrefs.saveNotesSync(syncStarted);

      final localSubjects = await _subjectRepo.getLocalSubjects();
      final chapterDownloadedIds = localSubjects
          .where((s) => (s['is_downloaded'] ?? 0) == 1)
          .map((s) => s['id'].toString())
          .toList();

      if (isValidUser && chapterDownloadedIds.isNotEmpty) {
        await _syncChapterContent(chapterDownloadedIds, since: sinceChapters);
        await SyncPrefs.saveChaptersSync(syncStarted);
      }

      final entranceDownloadedIds = localSubjects
          .where((s) => (s['is_entrance_downloaded'] ?? 0) == 1)
          .map((s) => s['id'] as int)
          .toList();

      if (isValidUser && entranceDownloadedIds.isNotEmpty) {
        final sinceEntrance = await SyncPrefs.lastEntranceSync();
        await _syncRepository.downloadEntranceTests(
          entranceDownloadedIds,
          since: sinceEntrance,
        );
        await SyncPrefs.saveEntranceSync(syncStarted);
      }

      // Refresh entrance and model exam counts for all subjects from remote
      await SubjectsController.instance.refreshEntranceCountsFromRemote();

      // Reload subjects from SQLite to reflect any flag or count changes
      await SubjectsController.instance.loadLocalSubjects();
      return true;
    } catch (e) {
      rethrow;
    } finally {
      refreshing.value = false;
    }
  }

  // ── Notes metadata sync ───────────────────────────────────────────────────

  Future<void> _syncNotesMetadata({DateTime? since}) async {
    try {
      final notesRepo = NotesRepository();
      final remoteNotes = await notesRepo.fetchAllRemoteNotes(since: since);
      if (remoteNotes.isNotEmpty) {
        await notesRepo.saveNotesBatch(
          remoteNotes,
          pruneDeleted: false,
        );
      }
    } catch (_) {
      // Non-fatal — best effort so syncAll proceeds smoothly
    }
  }

  // ── Chapter content delta sync ────────────────────────────────────────────

  Future<void> _syncChapterContent(
    List<String> downloadedIds, {
    DateTime? since,
  }) async {
    // Sync chapters for newly added content
    final fetchChapters = since == null;

    // 1. Fetch tests FIRST so we know which IDs are new.
    //    Running questions in parallel would miss new test IDs because they
    //    haven't been committed to SQLite yet (race condition).
    final testsData = await _syncRepository.getBySubjectId(
      'tests',
      downloadedIds,
      since: since,
      typeFilter: ['chapter', 'grade'],
    );

    final tests = (testsData as List)
        .map((e) => TestModel.fromJson(e))
        .toList();

    final isPremium = TestAccessHelper.isCurrentUserPremium;
    final allowedNewTests = isPremium
        ? tests
        : tests.where((t) => !t.isPremium).toList();
    final newTestIds = allowedNewTests.map((t) => t.id).toList();

    // 2. Fetch questions (aware of newTestIds) + chapters in parallel
    final futures = <Future>[
      _syncRepository.getQuestionsForSync(
        downloadedIds,
        newTestIds: newTestIds,
        since: since,
      ),
    ];
    if (fetchChapters) {
      futures.add(_syncRepository.getBySubjectId('chapters', downloadedIds));
    }

    final fetched = await Future.wait(futures);

    final rawQuestions = fetched[0] as List;
    final chapters = fetchChapters
        ? (fetched[1] as List).map((e) => ChapterModel.fromJson(e)).toList()
        : <ChapterModel>[];

    // If nothing changed, bail early
    if (tests.isEmpty && rawQuestions.isEmpty && chapters.isEmpty) return;

    final Set<int> passageIds = {};
    final Set<String> imageUrls = {};
    final questions = rawQuestions.map((q) {
      final model = QuestionModel.fromJson(q);
      if (model.passageId != null) passageIds.add(model.passageId!);
      if (model.imageUrl != null && model.imageUrl!.isNotEmpty) {
        imageUrls.add(model.imageUrl!);
      }
      if (model.explanationImageUrl != null &&
          model.explanationImageUrl!.isNotEmpty) {
        imageUrls.add(model.explanationImageUrl!);
      }
      return model;
    }).toList();

    // Fetch only passages that are new or changed
    final passageFuture = passageIds.isNotEmpty
        ? syncPassages(passageIds.toList())
        : Future.value();

    final db = await DatabaseService.instance.database;
    final batch = db.batch();

    for (final c in chapters) {
      batch.insert(
        'chapters',
        c.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    for (final t in tests) {
      batch.insert(
        'tests',
        SyncRepository.sanitizeTest(t.toMap()),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    for (final q in questions) {
      batch.insert(
        'questions',
        q.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }

    await Future.wait([
      batch.commit(noResult: true),
      passageFuture,
      if (imageUrls.isNotEmpty) AppHelperFunctions.downloadImages(imageUrls),
    ]);
  }

  // ── Subject sync (delta when updated_at is available) ────────────────────

  Future<void> syncSubjects({DateTime? since}) async {
    final localSubjects = await _subjectRepo.getLocalSubjects();
    final remoteData = await _subjectRepo.getSupabaseSubjects(since: since);

    final remote = (remoteData as List)
        .map((e) => SubjectModel.fromJson(e))
        .toList();

    // Remove locally-cached subjects that no longer appear in the remote
    // response (deleted or deactivated). getSupabaseSubjects always returns
    // all active subjects regardless of `since`, so this is safe every time.
    final remoteIds = remote.map((e) => e.id).toSet();
    for (final local in localSubjects) {
      if (!remoteIds.contains(local['id'])) {
        final removedId = (local['id'] as num?)?.toInt();
        if (removedId != null) {
          try {
            await NotesRepository().deleteAllDownloadedNotesForSubject(
              removedId,
            );
            await _subjectRepo.deleteSubject(
              removedId,
              deleteNotesMetadata: true,
              resetSyncPrefs: false,
            );
          } catch (_) {}
        }
        await _syncRepository.deleteBatch(local);
      }
    }

    for (final s in remote) {
      final local = localSubjects.firstWhereOrNull((sub) => sub['id'] == s.id);
      if (local == null) {
        final map = s.toMap();
        map['is_downloaded'] = 0;
        map['is_entrance_downloaded'] = 0;
        map['entrance_count'] = 0;
        map['model_count'] = 0;
        await _syncRepository.insertBatch('subjects', map);
      } else {
        await _syncRepository.updateBatch(
          s,
          local['is_downloaded'] ?? 0,
          localEntranceDownloaded: local['is_entrance_downloaded'] ?? 0,
          // Preserve persisted remote counts so syncSubjects never wipes them
          localEntranceCount: local['entrance_count'] as int? ?? 0,
          localModelCount: local['model_count'] as int? ?? 0,
        );
      }
    }

    await _syncRepository.commitBatch();
    await SubjectsController.instance.loadLocalSubjects();
  }

  // ── Passages (fetched by ID — no subject filter available) ───────────────

  Future<void> syncPassages(List<int> passageIds) async {
    final remoteData = await _syncRepository.getPassages(passageIds);

    final remote = (remoteData as List)
        .map((e) => PassageModel.fromMap(e))
        .toList();

    if (remote.isEmpty) return;

    final db = await DatabaseService.instance.database;
    final batch = db.batch();
    for (final p in remote) {
      batch.insert(
        'passages',
        SyncRepository.sanitizePassage(p.toMap()),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// Call this on sign-out so the next login does a full sync.
  Future<void> clearSyncTimestamps() => SyncPrefs.clearAll();
}
