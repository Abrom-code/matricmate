import 'dart:io';
import 'package:matricmate/data/database/database_service.dart';
import 'package:matricmate/features/notes/models/note_model.dart';
import 'package:matricmate/utils/constants/app_timeouts.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class NotesRepository {
  final DatabaseService _dbService = DatabaseService.instance;
  final SupabaseClient _supabase = Supabase.instance.client;

  /// Fetches notes for a given subject (and optionally a specific grade) from local SQLite.
  Future<List<NoteModel>> getLocalNotes(int subjectId, {int? grade}) async {
    try {
      final db = await _dbService.database;
      String query = 'SELECT * FROM notes WHERE subject_id = ?';
      final List<dynamic> args = [subjectId];

      if (grade != null) {
        query += ' AND grade = ?';
        args.add(grade);
      }

      query += ' ORDER BY chapter_number ASC, order_index ASC';

      final rows = await db.rawQuery(query, args);
      return rows.map((r) => NoteModel.fromMap(r)).toList();
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }

  /// Fetches notes for a specific chapter.
  Future<List<NoteModel>> getNotesByChapter(int chapterId) async {
    try {
      final db = await _dbService.database;
      final rows = await db.query(
        'notes',
        where: 'chapter_id = ?',
        whereArgs: [chapterId],
        orderBy: 'order_index ASC',
      );
      return rows.map((r) => NoteModel.fromMap(r)).toList();
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }

  /// Fetches a single note by ID.
  Future<NoteModel?> getNoteById(int noteId) async {
    try {
      final db = await _dbService.database;
      final rows = await db.query(
        'notes',
        where: 'id = ?',
        whereArgs: [noteId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return NoteModel.fromMap(rows.first);
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }

  /// Fetches all notes across all subjects from local SQLite.
  Future<List<NoteModel>> getAllLocalNotes() async {
    try {
      final db = await _dbService.database;
      final rows = await db.query(
        'notes',
        orderBy: 'subject_id ASC, chapter_number ASC, order_index ASC',
      );
      return rows.map((r) => NoteModel.fromMap(r)).toList();
    } catch (e) {
      return [];
    }
  }

  /// Fetches remote notes for a subject from Supabase.
  Future<List<Map<String, dynamic>>> fetchRemoteNotes(int subjectId) async {
    try {
      final response = await _supabase
          .from('notes')
          .select()
          .eq('subject_id', subjectId)
          .order('chapter_number', ascending: true)
          .timeout(AppTimeouts.sync);
      return List<Map<String, dynamic>>.from(response);
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }

  /// Fetches all remote notes across all subjects from Supabase.
  /// Notes metadata is compact (<20KB across all subjects), so we fetch all active notes
  /// to ensure newly added notes or updated file keys/titles are never skipped.
  Future<List<Map<String, dynamic>>> fetchAllRemoteNotes({DateTime? since}) async {
    try {
      final response = await _supabase
          .from('notes')
          .select()
          .order('chapter_number', ascending: true)
          .timeout(AppTimeouts.sync);
      return List<Map<String, dynamic>>.from(response);
    } catch (e) {
      return [];
    }
  }

  /// Calls the Supabase Edge Function `get-note-url` to get a temporary signed URL for R2.
  Future<String> getNoteSignedUrl(int noteId) async {
    try {
      final response = await _supabase.functions.invoke(
        'get-note-url',
        body: {'note_id': noteId},
      );

      final data = response.data;
      if (response.status == 200 && data is Map && data['url'] != null) {
        return data['url'].toString();
      }

      final errorMsg = data is Map && data['error'] != null
          ? data['error'].toString()
          : 'Unable to open this note right now. Please try again.';
      throw errorMsg;
    } on FunctionException catch (e) {
      if (e.status == 401) {
        throw 'You must be logged in to access this note.';
      } else if (e.status == 403) {
        final details = e.details;
        final errMsg = details is Map ? details['error']?.toString() ?? '' : '';
        if (errMsg.toLowerCase().contains('profile not found')) {
          throw 'Your profile is still syncing with the server. Please refresh and try again.';
        }
        throw 'Premium access is required to view this note.';
      } else if (e.status == 404) {
        throw 'Note or file not found.';
      }
      final details = e.details;
      if (details is Map && details['error'] != null) {
        throw details['error'].toString();
      }
      throw 'Unable to open this note right now. Please try again.';
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }

  /// Saves or updates a batch of notes in SQLite.
  /// Preserves existing `local_file_path` and `is_downloaded` flags.
  /// If remote file_key changed, invalidates stale local copy.
  /// If [pruneDeleted] is true, removes local notes that no longer exist in [notesData].
  Future<void> saveNotesBatch(
    List<Map<String, dynamic>> notesData, {
    int? subjectId,
    bool pruneDeleted = false,
  }) async {
    try {
      // CRITICAL: Never wipe or delete local notes if remote data is empty!
      // An empty list means network failed or remote returned nothing.
      if (notesData.isEmpty) return;

      int? parseInt(dynamic val) {
        if (val == null) return null;
        if (val is num) return val.toInt();
        return int.tryParse(val.toString());
      }

      final db = await _dbService.database;

      // Clean up notes deleted from remote ONLY when remote provided a non-empty list of IDs
      if (pruneDeleted) {
        final remoteIds = notesData
            .map((e) => parseInt(e['id']) ?? 0)
            .where((id) => id > 0)
            .toSet();

        if (remoteIds.isNotEmpty) {
          // Fetch only minimal columns to avoid loading large descriptions/URLs across SQLite bridge
          final List<Map<String, dynamic>> localNoteRows = await db.query(
            'notes',
            columns: ['id', 'is_downloaded', 'local_file_path'],
            where: subjectId != null ? 'subject_id = ?' : null,
            whereArgs: subjectId != null ? [subjectId] : null,
          );

          final idsToDelete = <int>[];
          for (final local in localNoteRows) {
            final isDownloaded = (local['is_downloaded'] as num?)?.toInt() == 1;
            final localFilePath = local['local_file_path'] as String?;
            // NEVER prune a note that the user has already downloaded to their device!
            if (isDownloaded && localFilePath != null && localFilePath.isNotEmpty) {
              continue;
            }
            final localId = (local['id'] as num?)?.toInt();
            if (localId != null && !remoteIds.contains(localId)) {
              idsToDelete.add(localId);
            }
          }

          if (idsToDelete.isNotEmpty) {
            final placeholders = idsToDelete.map((_) => '?').join(',');
            await db.delete(
              'notes',
              where: 'id IN ($placeholders)',
              whereArgs: idsToDelete,
            );
          }
        }
      }

      final batch = db.batch();

      for (final raw in notesData) {
        final id = parseInt(raw['id']) ?? 0;
        if (id == 0) continue;

        final map = Map<String, dynamic>.from(raw);
        // Normalize column names
        if (map.containsKey('file_size') && !map.containsKey('file_size_bytes')) {
          map['file_size_bytes'] = map['file_size'];
        }

        final rawKey = map['file_key']?.toString();
        final rawUrl = map['file_url']?.toString();
        final fileKey = (rawKey != null && rawKey.trim().isNotEmpty)
            ? rawKey.trim()
            : (rawUrl?.trim() ?? '');

        final resolvedSubjectId = parseInt(map['subject_id']) ?? subjectId ?? 0;
        if (resolvedSubjectId == 0) continue;

        // Check if existing record has download, completion and creation status
        final existing = await db.query(
          'notes',
          columns: [
            'is_downloaded',
            'local_file_path',
            'downloaded_at',
            'file_key',
            'is_completed',
            'completed_at',
            'created_at',
          ],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );

        if (existing.isNotEmpty) {
          final oldKey = existing.first['file_key']?.toString();
          final isKeyChanged = oldKey != null &&
              oldKey.isNotEmpty &&
              fileKey.isNotEmpty &&
              oldKey != fileKey;

          if (isKeyChanged) {
            // Remote file changed: delete old local file and invalidate
            final oldPath = existing.first['local_file_path']?.toString();
            if (oldPath != null) {
              final oldFile = File(oldPath);
              if (oldFile.existsSync()) {
                try {
                  oldFile.deleteSync();
                } catch (_) {}
              }
            }
            map['is_downloaded'] = 0;
            map['local_file_path'] = null;
            map['downloaded_at'] = null;
          } else {
            map['is_downloaded'] = existing.first['is_downloaded'];
            map['local_file_path'] = existing.first['local_file_path'];
            map['downloaded_at'] = existing.first['downloaded_at'];
          }
          map['is_completed'] = existing.first['is_completed'] ?? 0;
          map['completed_at'] = existing.first['completed_at'];
          map['user_rating'] = existing.first['user_rating'] ?? 0;
          map['created_at'] =
              map['created_at'] ?? existing.first['created_at'];
        } else {
          map['is_downloaded'] = 0;
          map['local_file_path'] = null;
          map['downloaded_at'] = null;
          map['is_completed'] = 0;
          map['completed_at'] = null;
          map['user_rating'] = 0;
          map['created_at'] =
              map['created_at'] ?? DateTime.now().toIso8601String();
        }

        batch.insert(
          'notes',
          {
            'id': id,
            'subject_id': resolvedSubjectId,
            'chapter_id': parseInt(map['chapter_id']),
            'grade': parseInt(map['grade']) ?? 9,
            'chapter_number': parseInt(map['chapter_number']) ?? 1,
            'title': map['title']?.toString() ?? '',
            'description': map['description']?.toString(),
            'file_key': fileKey,
            'file_url': map['file_url']?.toString() ?? fileKey,
            'file_type': map['file_type']?.toString() ?? 'pdf',
            'file_size_bytes': parseInt(map['file_size_bytes']) ?? 0,
            'page_count': parseInt(map['page_count']) ?? 0,
            'is_premium': (map['is_premium'] == null)
                ? 1
                : (map['is_premium'] == true ||
                        map['is_premium'] == 1 ||
                        map['is_premium'] == '1')
                    ? 1
                    : 0,
            'order_index': parseInt(map['order_index']) ?? 0,
            'local_file_path': map['local_file_path']?.toString(),
            'is_downloaded': parseInt(map['is_downloaded']) ?? 0,
            'downloaded_at': map['downloaded_at']?.toString(),
            'is_completed': parseInt(map['is_completed']) ?? 0,
            'completed_at': map['completed_at']?.toString(),
            'user_rating': parseInt(map['user_rating']) ?? 0,
            'created_at': map['created_at']?.toString(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      await batch.commit(noResult: true);
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }

  /// Records a rating (1 to 5) for a completed note in SQLite, and syncs to Supabase if authenticated.
  Future<void> rateNote(int noteId, int rating, {String? userId}) async {
    try {
      final db = await _dbService.database;
      await db.update(
        'notes',
        {'user_rating': rating},
        where: 'id = ?',
        whereArgs: [noteId],
      );

      final uid = userId ?? _supabase.auth.currentUser?.id;
      if (uid != null && uid.isNotEmpty) {
        try {
          await _supabase.from('note_ratings').upsert({
            'user_id': uid,
            'note_id': noteId,
            'rating': rating,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          }, onConflict: 'user_id,note_id');
        } catch (_) {}
      }
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }

  /// Syncs remote note ratings into local SQLite for the authenticated user.
  Future<void> syncRemoteUserRatings(String userId) async {
    if (userId.isEmpty) return;
    try {
      final rows = await _supabase
          .from('note_ratings')
          .select('note_id, rating')
          .eq('user_id', userId);
      if (rows.isNotEmpty) {
        final db = await _dbService.database;
        final batch = db.batch();
        for (final r in rows) {
          final noteId = (r['note_id'] as num?)?.toInt();
          final rating = (r['rating'] as num?)?.toInt();
          if (noteId != null && rating != null) {
            batch.update(
              'notes',
              {'user_rating': rating},
              where: 'id = ?',
              whereArgs: [noteId],
            );
          }
        }
        await batch.commit(noResult: true);
      }
    } catch (_) {}
  }

  /// Marks a note as completed (read) in SQLite.
  Future<void> markNoteCompleted(int noteId) async {
    try {
      final db = await _dbService.database;
      await db.update(
        'notes',
        {
          'is_completed': 1,
          'completed_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [noteId],
      );
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }

  /// Marks a note as downloaded in SQLite.
  Future<void> markNoteDownloaded(int noteId, String localPath) async {
    try {
      final db = await _dbService.database;
      final file = File(localPath);
      final size = file.existsSync() ? file.lengthSync() : 0;
      await db.update(
        'notes',
        {
          'is_downloaded': 1,
          'local_file_path': localPath,
          'downloaded_at': DateTime.now().toIso8601String(),
          if (size > 0) 'file_size_bytes': size,
        },
        where: 'id = ?',
        whereArgs: [noteId],
      );
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }

  /// Marks multiple notes as downloaded in a single SQLite transaction.
  /// Much faster than calling [markNoteDownloaded] per note during batch downloads.
  Future<void> markMultipleNotesDownloaded(
      List<({int noteId, String localPath})> entries) async {
    if (entries.isEmpty) return;
    try {
      final db = await _dbService.database;
      final now = DateTime.now().toIso8601String();
      await db.transaction((txn) async {
        for (final e in entries) {
          final file = File(e.localPath);
          final size = file.existsSync() ? file.lengthSync() : 0;
          await txn.update(
            'notes',
            {
              'is_downloaded': 1,
              'local_file_path': e.localPath,
              'downloaded_at': now,
              if (size > 0) 'file_size_bytes': size,
            },
            where: 'id = ?',
            whereArgs: [e.noteId],
          );
        }
      });
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }

  /// Removes downloaded file and updates database.
  Future<void> deleteNoteFile(int noteId) async {
    try {
      final note = await getNoteById(noteId);
      if (note != null) {
        if (note.localFilePath != null) {
          final file = File(note.localFilePath!);
          if (await file.exists()) {
            await file.delete();
          }
        }
        try {
          final tempDir = await getTemporaryDirectory();
          final cacheDir = Directory('${tempDir.path}/notes_cache');
          if (await cacheDir.exists()) {
            final files = cacheDir.listSync();
            for (final entity in files) {
              if (entity is File &&
                  (entity.path.contains('note_$noteId') ||
                      (note.fileKey.isNotEmpty &&
                          entity.path.contains(note.fileKey.split('/').last)))) {
                try {
                  entity.deleteSync();
                } catch (_) {}
              }
            }
          }
        } catch (_) {}
      }

      final db = await _dbService.database;
      await db.update(
        'notes',
        {
          'is_downloaded': 0,
          'local_file_path': null,
          'downloaded_at': null,
        },
        where: 'id = ?',
        whereArgs: [noteId],
      );
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }

  /// Deletes all downloaded note files for a subject.
  Future<void> deleteAllDownloadedNotesForSubject(int subjectId) async {
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final notesDir = Directory('${appDir.path}/notes/$subjectId');
      if (await notesDir.exists()) {
        await notesDir.delete(recursive: true);
      }

      final db = await _dbService.database;
      await db.update(
        'notes',
        {
          'is_downloaded': 0,
          'local_file_path': null,
          'downloaded_at': null,
        },
        where: 'subject_id = ?',
        whereArgs: [subjectId],
      );
    } catch (_) {}
  }

  /// Deletes all downloaded note files for a specific grade of a subject.
  Future<void> deleteAllDownloadedNotesForGrade(int subjectId, int grade) async {
    try {
      final db = await _dbService.database;
      final rows = await db.query(
        'notes',
        columns: ['id', 'local_file_path', 'file_key'],
        where: 'subject_id = ? AND grade = ? AND is_downloaded = 1',
        whereArgs: [subjectId, grade],
      );

      for (final r in rows) {
        final path = r['local_file_path'] as String?;
        if (path != null) {
          final file = File(path);
          if (await file.exists()) {
            await file.delete();
          }
        }
        try {
          final tempDir = await getTemporaryDirectory();
          final cacheDir = Directory('${tempDir.path}/notes_cache');
          if (await cacheDir.exists()) {
            final id = r['id'];
            final key = (r['file_key'] as String? ?? '').split('/').last;
            for (final entity in cacheDir.listSync()) {
              if (entity is File &&
                  (entity.path.contains('note_$id') ||
                      (key.isNotEmpty && entity.path.contains(key)))) {
                try {
                  entity.deleteSync();
                } catch (_) {}
              }
            }
          }
        } catch (_) {}
      }

      await db.update(
        'notes',
        {
          'is_downloaded': 0,
          'local_file_path': null,
          'downloaded_at': null,
        },
        where: 'subject_id = ? AND grade = ?',
        whereArgs: [subjectId, grade],
      );
    } catch (e) {
      throw AppExceptionHandler.handle(e);
    }
  }
}
