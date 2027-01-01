import 'dart:convert';
import 'package:get/get.dart';
import 'package:matricmate/data/database/local_db_schema.dart';
import 'package:matricmate/features/exam/models/bookmark_model.dart';
import 'package:matricmate/features/exam/models/passage_model.dart';
import 'package:matricmate/features/exam/models/result_model.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

class DatabaseService extends GetxController {
  static Database? _db;
  static DatabaseService get instance => Get.find();

  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _initDB();
    return _db!;
  }

  Future<Database> _initDB() async {
    final databaseDirPath = await getDatabasesPath();
    final databasePath = join(databaseDirPath, 'matricmate.db');

    return await openDatabase(
      databasePath,
      version: 24,
      onCreate: (db, version) async {
        await DBschema.create(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 3) {
          for (final sql in [
            'ALTER TABLE questions ADD COLUMN section_id INTEGER',
            'ALTER TABLE questions ADD COLUMN section_title TEXT',
          ]) {
            try {
              await db.execute(sql);
            } catch (_) {}
          }
        }
        if (oldVersion < 4) {
          try {
            await db.execute(
              'ALTER TABLE subjects ADD COLUMN is_entrance_downloaded INTEGER DEFAULT 0',
            );
          } catch (_) {}
        }
        if (oldVersion < 5) {
          try {
            await db.execute(
              'ALTER TABLE questions ADD COLUMN explanation_image_url TEXT',
            );
          } catch (_) {}
        }
        if (oldVersion < 6) {
          try {
            await db.execute(
              'ALTER TABLE results ADD COLUMN isCompleted INTEGER DEFAULT 1',
            );
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE results ADD COLUMN checkedQuestions TEXT',
            );
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE results ADD COLUMN remainingSeconds INTEGER DEFAULT 0',
            );
          } catch (_) {}
        }
        if (oldVersion < 7) {
          try {
            await db.execute(
              'ALTER TABLE subjects ADD COLUMN entrance_count INTEGER DEFAULT 0',
            );
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE subjects ADD COLUMN model_count INTEGER DEFAULT 0',
            );
          } catch (_) {}
        }
        if (oldVersion < 8) {
          // Recreate results table with composite UNIQUE(user_id, test_id)
          await db.transaction((txn) async {
            await txn.execute('''
              CREATE TABLE results_new (
                user_id TEXT NOT NULL,
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                test_id INTEGER NOT NULL,
                testQuestions TEXT,
                selectedAnswers TEXT,
                correctAnswers INTEGER,
                isCompleted INTEGER DEFAULT 1,
                checkedQuestions TEXT,
                remainingSeconds INTEGER DEFAULT 0,
                UNIQUE(user_id, test_id)
              )
            ''');
            // Copy existing rows; keep only most recent per (user_id, test_id)
            await txn.execute('''
              INSERT OR IGNORE INTO results_new
                (user_id, test_id, testQuestions, selectedAnswers,
                 correctAnswers, isCompleted, checkedQuestions, remainingSeconds)
              SELECT user_id, test_id, testQuestions, selectedAnswers,
                     correctAnswers, isCompleted, checkedQuestions, remainingSeconds
              FROM results
              ORDER BY id DESC
            ''');
            await txn.execute('DROP TABLE results');
            await txn.execute('ALTER TABLE results_new RENAME TO results');
          });
        }
        if (oldVersion < 9) {
          // Add notifications table for users upgrading from DB v1–8
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS notifications (
                id INTEGER PRIMARY KEY,
                user_id TEXT NOT NULL,
                title TEXT NOT NULL,
                body TEXT NOT NULL,
                type TEXT NOT NULL DEFAULT 'announcement',
                payload TEXT,
                target_stream TEXT,
                is_read INTEGER DEFAULT 0,
                created_at TEXT NOT NULL
              )
            ''');
            await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_notifications_user '
              'ON notifications(user_id, created_at)',
            );
          } catch (_) {}
        }
        if (oldVersion < 10) {
          // Add created_at to user table for notification filtering
          try {
            await db.execute('ALTER TABLE user ADD COLUMN created_at TEXT');
          } catch (_) {}
          // Track dismissed notifications to avoid re-inserting during sync
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS notification_dismissals (
                notification_id INTEGER NOT NULL,
                user_id TEXT NOT NULL,
                dismissed_at TEXT NOT NULL DEFAULT (datetime('now')),
                PRIMARY KEY (notification_id, user_id)
              )
            ''');
            await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_dismissals_user '
              'ON notification_dismissals(user_id)',
            );
          } catch (_) {}
        }
        if (oldVersion < 11) {
          // Add target_stream column if upgrading from v9/10
          try {
            await db.execute(
              'ALTER TABLE notifications ADD COLUMN target_stream TEXT',
            );
          } catch (_) {}
        }
        if (oldVersion < 12) {
          // Add receipt_upload_count to user table
          try {
            await db.execute(
              'ALTER TABLE user ADD COLUMN receipt_upload_count INTEGER DEFAULT 0',
            );
          } catch (_) {}
        }
        if (oldVersion < 13) {
          // Add subscription_plan and subscription_expires_at to user table
          try {
            await db.execute('ALTER TABLE user ADD COLUMN subscription_plan TEXT');
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE user ADD COLUMN subscription_expires_at TEXT',
            );
          } catch (_) {}
        }
        if (oldVersion < 14) {
          // Add local challenge tables for offline practice
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS local_challenge_sets (
                id TEXT PRIMARY KEY,
                challenge_id TEXT NOT NULL,
                subject_id INTEGER NOT NULL,
                title TEXT NOT NULL,
                audience TEXT DEFAULT 'both',
                downloaded_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS local_challenge_questions (
                id TEXT PRIMARY KEY,
                set_id TEXT NOT NULL,
                order_index INTEGER NOT NULL,
                question_text TEXT NOT NULL,
                choices TEXT NOT NULL,
                correct_choice TEXT NOT NULL,
                explanation TEXT,
                image_url TEXT,
                FOREIGN KEY(set_id) REFERENCES local_challenge_sets(id) ON DELETE CASCADE
              )
            ''');
            await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_local_challenge_questions_set '
              'ON local_challenge_questions(set_id, order_index)',
            );
          } catch (_) {}
        }
        if (oldVersion < 15) {
          try {
            await db.execute('ALTER TABLE tests ADD COLUMN description TEXT');
          } catch (_) {}
        }
        if (oldVersion < 16) {
          try {
            await db.execute(
              'ALTER TABLE tests ADD COLUMN is_premium INTEGER DEFAULT 1',
            );
          } catch (_) {}
        }
        if (oldVersion < 17) {
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS notes (
                id INTEGER PRIMARY KEY,
                subject_id INTEGER NOT NULL,
                chapter_id INTEGER,
                grade INTEGER NOT NULL,
                chapter_number INTEGER NOT NULL,
                title TEXT NOT NULL,
                description TEXT,
                file_url TEXT NOT NULL,
                file_type TEXT NOT NULL DEFAULT 'pdf',
                file_size_bytes INTEGER DEFAULT 0,
                page_count INTEGER DEFAULT 0,
                is_premium INTEGER DEFAULT 1,
                order_index INTEGER DEFAULT 0,
                local_file_path TEXT,
                is_downloaded INTEGER DEFAULT 0,
                downloaded_at TEXT,
                FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE,
                FOREIGN KEY(chapter_id) REFERENCES chapters(id) ON DELETE SET NULL
              )
            ''');
            await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_notes_subject_grade ON notes(subject_id, grade)',
            );
            await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_notes_chapter ON notes(chapter_id)',
            );
          } catch (_) {}
        }
        if (oldVersion < 18) {
          try {
            await db.execute('ALTER TABLE notes ADD COLUMN file_key TEXT');
          } catch (_) {}
        }
        if (oldVersion < 19) {
          try {
            await db.execute(
              'ALTER TABLE local_challenge_sets ADD COLUMN is_premium INTEGER DEFAULT 1',
            );
          } catch (_) {}
        }
        if (oldVersion < 20) {
          try {
            await db.execute(
              'ALTER TABLE tests ADD COLUMN status TEXT DEFAULT "published"',
            );
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE pilot_exams ADD COLUMN status TEXT DEFAULT "published"',
            );
          } catch (_) {}
        }
        if (oldVersion < 21) {
          try {
            await db.execute(
              'ALTER TABLE notes ADD COLUMN user_rating INTEGER DEFAULT 0',
            );
          } catch (_) {}
        }
        if (oldVersion < 22) {
          try {
            await db.execute(
              'ALTER TABLE results ADD COLUMN completed_at TEXT',
            );
          } catch (_) {}
        }
        if (oldVersion < 23) {
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS tips_and_news (
                id INTEGER PRIMARY KEY,
                title TEXT NOT NULL,
                content TEXT NOT NULL,
                category TEXT NOT NULL,
                image_url TEXT,
                author TEXT,
                audience TEXT,
                is_pinned INTEGER DEFAULT 0,
                created_at TEXT NOT NULL,
                is_read INTEGER DEFAULT 0
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS tips_news_reads (
                item_id INTEGER PRIMARY KEY,
                read_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS tips_news_user_pins (
                item_id INTEGER PRIMARY KEY,
                pinned_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS tips_news_deletions (
                item_id INTEGER PRIMARY KEY,
                deleted_at TEXT NOT NULL
              )
            ''');
            await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_tips_news_created ON tips_and_news(created_at DESC)',
            );
          } catch (_) {}
        }
        if (oldVersion < 24) {
          try {
            await db.execute(
              'ALTER TABLE notifications ADD COLUMN target_status TEXT',
            );
          } catch (_) {}
        }
      },
      onOpen: (db) async {
        try {
          await db.execute(
            'ALTER TABLE notifications ADD COLUMN target_status TEXT',
          );
        } catch (_) {}
        try {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS local_challenge_sets (
              id TEXT PRIMARY KEY,
              challenge_id TEXT NOT NULL,
              subject_id INTEGER NOT NULL,
              title TEXT NOT NULL,
              audience TEXT DEFAULT 'both',
              is_premium INTEGER DEFAULT 1,
              downloaded_at TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS local_challenge_questions (
              id TEXT PRIMARY KEY,
              set_id TEXT NOT NULL,
              order_index INTEGER NOT NULL,
              question_text TEXT NOT NULL,
              choices TEXT NOT NULL,
              correct_choice TEXT NOT NULL,
              explanation TEXT,
              explanation_en TEXT,
              explanation_am TEXT,
              image_url TEXT
            )
          ''');
          try {
            await db.execute(
              'ALTER TABLE local_challenge_questions ADD COLUMN explanation_en TEXT',
            );
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE local_challenge_questions ADD COLUMN explanation_am TEXT',
            );
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE local_challenge_questions ADD COLUMN passage_id TEXT',
            );
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE local_challenge_questions ADD COLUMN passage_title TEXT',
            );
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE local_challenge_questions ADD COLUMN passage_content TEXT',
            );
          } catch (_) {}
          await db.execute('''
            CREATE TABLE IF NOT EXISTS user_deleted_challenges (
              challenge_id TEXT PRIMARY KEY,
              deleted_at TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS notes (
              id INTEGER PRIMARY KEY,
              subject_id INTEGER NOT NULL,
              chapter_id INTEGER,
              grade INTEGER NOT NULL,
              chapter_number INTEGER NOT NULL,
              title TEXT NOT NULL,
              description TEXT,
              file_url TEXT NOT NULL,
              file_type TEXT NOT NULL DEFAULT 'pdf',
              file_size_bytes INTEGER DEFAULT 0,
              page_count INTEGER DEFAULT 0,
              is_premium INTEGER DEFAULT 1,
              order_index INTEGER DEFAULT 0,
              local_file_path TEXT,
              is_downloaded INTEGER DEFAULT 0,
              downloaded_at TEXT,
              is_completed INTEGER DEFAULT 0,
              completed_at TEXT,
              FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE,
              FOREIGN KEY(chapter_id) REFERENCES chapters(id) ON DELETE SET NULL
            )
          ''');
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_notes_subject_grade ON notes(subject_id, grade)',
          );
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_notes_chapter ON notes(chapter_id)',
          );
          try {
            await db.execute(
              'ALTER TABLE notes ADD COLUMN is_completed INTEGER DEFAULT 0',
            );
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE notes ADD COLUMN completed_at TEXT',
            );
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE notes ADD COLUMN created_at TEXT',
            );
          } catch (_) {}

          // ── Pilot Exams tables ──────────────────────────────────────────
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS pilot_exams (
                id INTEGER PRIMARY KEY,
                title TEXT NOT NULL,
                description TEXT,
                edition TEXT DEFAULT '2019 E.C.',
                is_premium INTEGER DEFAULT 1,
                is_active INTEGER DEFAULT 1,
                created_at TEXT
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS pilot_exam_subjects (
                id INTEGER PRIMARY KEY,
                pilot_exam_id INTEGER NOT NULL,
                subject_id INTEGER NOT NULL,
                subject_name TEXT NOT NULL,
                stream TEXT NOT NULL,
                test_id INTEGER NOT NULL,
                order_index INTEGER DEFAULT 1,
                question_count INTEGER DEFAULT 60,
                time_minutes INTEGER DEFAULT 90,
                FOREIGN KEY(pilot_exam_id) REFERENCES pilot_exams(id) ON DELETE CASCADE
              )
            ''');
            await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_pilot_subjects ON pilot_exam_subjects(pilot_exam_id, stream)',
            );
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE local_challenge_sets ADD COLUMN is_premium INTEGER DEFAULT 1',
            );
          } catch (_) {}
          try {
            await db.execute(
              'ALTER TABLE results ADD COLUMN completed_at TEXT',
            );
          } catch (_) {}
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS tips_and_news (
                id INTEGER PRIMARY KEY,
                title TEXT NOT NULL,
                content TEXT NOT NULL,
                category TEXT NOT NULL,
                image_url TEXT,
                author TEXT,
                audience TEXT,
                is_pinned INTEGER DEFAULT 0,
                created_at TEXT NOT NULL,
                is_read INTEGER DEFAULT 0
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS tips_news_reads (
                item_id INTEGER PRIMARY KEY,
                read_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS tips_news_user_pins (
                item_id INTEGER PRIMARY KEY,
                pinned_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS tips_news_deletions (
                item_id INTEGER PRIMARY KEY,
                deleted_at TEXT NOT NULL
              )
            ''');
          } catch (_) {}
        } catch (_) {}
      },
    );
  }

  Future<List<Map<String, dynamic>>> getUser() async {
    try {
      final db = await database;
      return await db.query('user');
    } catch (e) {
      rethrow;
    }
  }

  // Get subjects
  Future<List<Map<String, dynamic>>> getSubjects() async {
    try {
      final db = await database;
      return await db.query('subjects');
    } catch (e) {
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> getChapters() async {
    try {
      final db = await database;
      return await db.query('chapters');
    } catch (e) {
      rethrow;
    }
  }

  @Deprecated('Use getQuestionsByIds or getQuestionsByTest to prevent OOM')
  Future<List<Map<String, dynamic>>> getQuestions({int limit = 100}) async {
    try {
      final db = await database;
      return await db.query('questions', limit: limit);
    } catch (e) {
      rethrow;
    }
  }

  /// Returns only questions matching the given [ids], preventing OOM from full-table dumps.
  Future<List<Map<String, dynamic>>> getQuestionsByIds(List<int> ids) async {
    if (ids.isEmpty) return [];
    try {
      final db = await database;
      final placeholders = ids.map((_) => '?').join(',');
      return await db.query(
        'questions',
        where: 'id IN ($placeholders)',
        whereArgs: ids,
      );
    } catch (e) {
      rethrow;
    }
  }

  /// Returns only bookmarked questions for [userId] via SQL JOIN,
  /// avoiding loading thousands of unbookmarked questions into memory.
  Future<List<Map<String, dynamic>>> getBookmarkedQuestions(String userId) async {
    try {
      final db = await database;
      return await db.rawQuery('''
        SELECT q.* FROM questions q
        INNER JOIN bookmarks b ON q.id = b.question_id
        WHERE b.user_id = ?
        ORDER BY b.saved_at DESC
      ''', [userId]);
    } catch (e) {
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> getDownloadedSubjects() async {
    try {
      final db = await database;
      return await db.rawQuery(
        'SELECT * FROM subjects WHERE is_downloaded = 1',
      );
    } catch (e) {
      rethrow;
    }
  }

  // Get subject chapters
  Future<List<Map<String, dynamic>>> getSubjectChapters(int subjectId) async {
    try {
      final db = await database;
      return await db.rawQuery('SELECT * FROM chapters WHERE subject_id =?', [
        subjectId,
      ]);
    } catch (e) {
      rethrow;
    }
  }

  // Get Subject tests
  Future<List<Map<String, dynamic>>> getTests({
    required int subjectId,
    int? grade,
    String? type,
    int? chapterId,
  }) async {
    try {
      final db = await database;

      String query = 'SELECT * FROM tests WHERE subject_id = ?';
      final List<dynamic> args = [subjectId];

      if (type != null) {
        query += ' AND type = ?';
        args.add(type);
      }

      if (grade != null) {
        query += ' AND grade = ?';
        args.add(grade);
      }

      if (chapterId != null) {
        query += ' AND chapter_id = ?';
        args.add(chapterId);
      }

      return await db.rawQuery(query, args);
    } catch (e) {
      rethrow;
    }
  }

  // Get subject questions
  @Deprecated('Use getQuestionsByTest to prevent OOM from loading thousands of questions')
  Future<List<Map<String, dynamic>>> getAllSubjectQuestions(
    String subject, {
    int limit = 100,
  }) async {
    try {
      final db = await database;
      return await db.rawQuery(
        'SELECT * FROM questions WHERE subject_id = (SELECT id FROM subjects WHERE name = ?) LIMIT ?',
        [subject, limit],
      );
    } catch (e) {
      rethrow;
    }
  }

  // Get tests by subject
  Future<List<Map<String, dynamic>>> getTestsBySubject(int subjectId) async {
    try {
      final db = await database;

      return await db.query(
        'tests',
        where: 'subject_id = ?',
        whereArgs: [subjectId],
      );
    } catch (e) {
      rethrow;
    }
  }

  // load questions for test
  Future<List<Map<String, dynamic>>> getQuestionsByTest(int testId) async {
    try {
      final db = await database;

      return await db.query(
        'questions',
        where: 'test_id = ?',
        whereArgs: [testId],
        orderBy: 'question_order ASC',
      );
    } catch (e) {
      rethrow;
    }
  }

  Future<bool> hasTests(int chapterId) async {
    try {
      final db = await database;

      final result = await db.query(
        'tests',
        where: 'chapter_id = ?',
        whereArgs: [chapterId],
        limit: 1,
      );
      return result.isNotEmpty;
    } catch (e) {
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> getChapterProgress(int subjectId) async {
    try {
      final db = await database;
      final userId = UserController.instance.user.value.id;

      return await db.rawQuery('''
        SELECT 
          c.id AS chapter_id,
          c.grade AS grade,
          COUNT(t.id) AS total_tests,
          COUNT(CASE WHEN t.is_premium = 0 THEN 1 END) AS free_tests,
          COUNT(CASE WHEN r.isCompleted = 1 THEN 1 END) AS completed_tests,
          COUNT(CASE WHEN r.isCompleted = 0 THEN 1 END) AS in_progress_tests,
          AVG(CASE WHEN r.isCompleted = 1 AND r.correctAnswers IS NOT NULL THEN (CAST(r.correctAnswers AS REAL) / MAX(1, t.question_count)) * 100 END) AS avg_score
        FROM chapters c
        LEFT JOIN tests t ON t.chapter_id = c.id
        LEFT JOIN results r ON r.test_id = t.id AND r.user_id = ?
        WHERE c.subject_id = ?
        GROUP BY c.id
      ''', [userId, subjectId]);
    } catch (e) {
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> getGradeTestProgress(int subjectId) async {
    try {
      final db = await database;
      final userId = UserController.instance.user.value.id;

      return await db.rawQuery('''
        SELECT 
          t.grade AS grade,
          COUNT(t.id) AS total_tests,
          COUNT(CASE WHEN t.is_premium = 0 THEN 1 END) AS free_tests,
          COUNT(CASE WHEN r.isCompleted = 1 THEN 1 END) AS completed_tests,
          COUNT(CASE WHEN r.isCompleted = 0 THEN 1 END) AS in_progress_tests,
          AVG(CASE WHEN r.isCompleted = 1 AND r.correctAnswers IS NOT NULL THEN (CAST(r.correctAnswers AS REAL) / MAX(1, t.question_count)) * 100 END) AS avg_score
        FROM tests t
        LEFT JOIN results r ON r.test_id = t.id AND r.user_id = ?
        WHERE t.subject_id = ? AND t.type = 'grade'
        GROUP BY t.grade
      ''', [userId, subjectId]);
    } catch (e) {
      rethrow;
    }
  }

  Future<bool> hasQuestions(int testId) async {
    try {
      final db = await database;

      final result = await db.query(
        'questions',
        where: 'test_id = ?',
        whereArgs: [testId],
        limit: 1,
      );
      return result.isNotEmpty;
    } catch (e) {
      rethrow;
    }
  }

  Future<ResultModel?> loadSavedTestResult(int testId) async {
    try {
      final db = await database;
      final userId = UserController.instance.user.value.id;
      final result = await db.query(
        'results',
        where: 'test_id = ? AND user_id = ?',
        whereArgs: [testId, userId],
        limit: 1,
      );
      if (result.isEmpty) return null;

      return ResultModel.fromMap(result.first);
    } catch (e) {
      rethrow;
    }
  }

  /// Returns most recent in-progress draft for the current user.
  Future<Map<String, dynamic>?> loadMostRecentInProgressResult({
    List<String>? types,
  }) async {
    try {
      final db = await database;
      final userId = UserController.instance.user.value.id;

      String typeFilter = '';
      List<Object?> args = [userId];

      if (types != null && types.isNotEmpty) {
        final placeholders = types.map((_) => '?').join(', ');
        typeFilter = 'AND t.type IN ($placeholders)';
        args = [userId, ...types];
      }

      final rows = await db.rawQuery('''
        SELECT r.*, t.title AS test_title, t.time AS test_time, t.id AS t_id
        FROM results r
        JOIN tests t ON r.test_id = t.id
        WHERE r.user_id = ? AND r.isCompleted = 0
        $typeFilter
        ORDER BY r.rowid DESC
        LIMIT 1
        ''', args);
      if (rows.isEmpty) return null;
      return rows.first;
    } catch (e) {
      rethrow;
    }
  }

  Future<List<BookmarkModel>> loadBookmarkedQuestions(String userId) async {
    try {
      final db = await database;
      final result = await db.query(
        'bookmarks',
        where: 'user_id = ?',
        whereArgs: [userId],
        orderBy: 'saved_at DESC',
      );

      return result.map((res) => BookmarkModel.fromMap(res)).toList();
    } catch (e) {
      rethrow;
    }
  }

  Future<int> getCompletedTests() async {
    try {
      final db = await database;
      final userId = UserController.instance.user.value.id;
      final result = await db.rawQuery(
        'SELECT COUNT(*) as cnt FROM results WHERE user_id = ?',
        [userId],
      );
      return result.first['cnt'] as int? ?? 0;
    } catch (e) {
      rethrow;
    }
  }

  Future<int> getETestNumbers(int subjectId, String type) async {
    try {
      final db = await database;
      final result = await db.rawQuery(
        'SELECT COUNT(*) as cnt FROM tests WHERE type = ? AND subject_id = ?',
        [type, subjectId],
      );
      return result.first['cnt'] as int? ?? 0;
    } catch (e) {
      rethrow;
    }
  }

  Future<PassageModel> getPassage(int? pId) async {
    try {
      final db = await database;

      if (pId == null) {
        return PassageModel(id: -1, content: '', title: '');
      }

      final result = await db.query(
        'passages',
        where: 'id = ?',
        whereArgs: [pId],
        limit: 1,
      );

      if (result.isEmpty) {
        return PassageModel(
          id: -1,
          content: 'No passage found',
          title: 'Missing',
        );
      }

      return PassageModel.fromMap(result.first);
    } catch (e) {
      rethrow;
    }
  }

  Future<void> clearAllData() async {
    try {
      final db = await instance.database;

      await db.transaction((txn) async {
        await txn.delete('notes');
        await txn.delete('bookmarks');
        await txn.delete('notifications');
        await txn.delete('notification_dismissals');
        await txn.delete('results');
        await txn.delete('questions');
        await txn.delete('passages');
        await txn.delete('tests');
        await txn.delete('chapters');
        await txn.delete('subjects');
        await txn.delete('user');
        await _clearTipsAndNewsTables(txn);
      });
    } catch (e) {
      rethrow;
    }
  }

  Future<void> _clearTipsAndNewsTables(DatabaseExecutor txn) async {
    await txn.delete('tips_and_news');
    await txn.delete('tips_news_reads');
    await txn.delete('tips_news_user_pins');
    await txn.delete('tips_news_deletions');
  }

  /// Clears user-scoped Tips & News cache, reads, pins, and deletion tombstones
  /// on logout so another account signing in on the same device fetches cleanly.
  Future<void> clearTipsAndNewsData() async {
    try {
      final db = await instance.database;
      await db.transaction((txn) async {
        await _clearTipsAndNewsTables(txn);
      });
    } catch (_) {}
  }

  Future<void> insetData(String table, Map<String, dynamic> value) async {
    try {
      final db = await instance.database;
      await db.insert(
        table,
        value,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e) {
      rethrow;
    }
  }

  /// Upserts a test result row, matching on (user_id, test_id).
  Future<void> saveResult(ResultModel result) async {
    try {
      final db = await instance.database;
      await db.insert(
        'results',
        result.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e) {
      rethrow;
    }
  }

  /// Deletes a test result row matching on (user_id, test_id).
  Future<int> deleteResult(int testId, String userId) async {
    try {
      final db = await database;
      return await db.delete(
        'results',
        where: 'test_id = ? AND user_id = ?',
        whereArgs: [testId, userId],
      );
    } catch (e) {
      rethrow;
    }
  }

  /// Returns all in-progress drafts for the current user with test/subject info.
  Future<List<Map<String, dynamic>>> loadAllInProgressResults() async {
    try {
      final db = await database;
      final userId = UserController.instance.user.value.id;

      return await db.rawQuery(
        '''
        SELECT r.*, t.title AS test_title, t.time AS test_time,
               t.type AS test_type, t.description AS test_description,
               s.name AS subject_name,
               s.is_natural AS subject_is_natural, s.is_common AS subject_is_common
        FROM results r
        JOIN tests t ON r.test_id = t.id
        LEFT JOIN subjects s ON t.subject_id = s.id
        WHERE r.user_id = ? AND r.isCompleted = 0
        ORDER BY r.rowid DESC
        ''',
        [userId],
      );
    } catch (e) {
      rethrow;
    }
  }

  // ── Offline Challenge Bundle Helpers ─────────────────────────────────────

  Future<void> insertDownloadedChallengeBundle(Map<String, dynamic> bundle) async {
    final db = await database;
    try {
      await db.execute('ALTER TABLE local_challenge_questions ADD COLUMN explanation_en TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE local_challenge_questions ADD COLUMN explanation_am TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE local_challenge_questions ADD COLUMN passage_id TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE local_challenge_questions ADD COLUMN passage_title TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE local_challenge_questions ADD COLUMN passage_content TEXT');
    } catch (_) {}

    await db.transaction((txn) async {
      final challengeId = bundle['challenge_id']?.toString() ?? bundle['id']?.toString() ?? '';
      final subjectId = (bundle['subject_id'] as num?)?.toInt() ?? 0;
      final title = bundle['title']?.toString() ?? 'Challenge Set';
      final audience = bundle['audience']?.toString() ?? 'both';

      final rawPremium = bundle['is_premium'];
      final isPremium = rawPremium == null
          ? 1
          : ((rawPremium == 0 || rawPremium == false || rawPremium == '0' || rawPremium == 'false') ? 0 : 1);

      await txn.insert(
        'local_challenge_sets',
        {
          'id': challengeId,
          'challenge_id': challengeId,
          'subject_id': subjectId,
          'title': title,
          'audience': audience,
          'is_premium': isPremium,
          'downloaded_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      final questions = bundle['questions'];
      if (questions is List) {
        for (final q in questions) {
          final choices = q['choices'];
          String choicesStr = '[]';
          if (choices is List) {
            choicesStr = jsonEncode(choices);
          } else if (choices is String) {
            choicesStr = choices;
          }

          final explEn = q['explanation_en']?.toString() ?? q['explanation']?.toString() ?? '';
          final explAm = q['explanation_am']?.toString() ?? '';

          String? passageId = q['passage_id']?.toString();
          String? passageTitle;
          String? passageContent;
          if (q['passage'] is Map) {
            final pMap = q['passage'] as Map;
            passageTitle = pMap['title']?.toString();
            passageContent = pMap['content']?.toString();
            passageId ??= pMap['id']?.toString();
          } else {
            passageTitle = q['passage_title']?.toString();
            passageContent = q['passage_content']?.toString();
          }

          await txn.insert(
            'local_challenge_questions',
            {
              'id': q['id']?.toString() ?? '',
              'set_id': challengeId,
              'order_index': (q['order_index'] as num?)?.toInt() ?? 1,
              'question_text': q['question_text']?.toString() ?? '',
              'choices': choicesStr,
              'correct_choice': q['correct_choice']?.toString() ?? '',
              'explanation': explEn,
              'explanation_en': explEn,
              'explanation_am': explAm,
              'image_url': q['image_url']?.toString(),
              'passage_id': passageId,
              'passage_title': passageTitle,
              'passage_content': passageContent,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    });
  }

  Future<List<Map<String, dynamic>>> getDownloadedChallengeSets({int? subjectId}) async {
    final db = await database;
    if (subjectId != null) {
      return await db.query(
        'local_challenge_sets',
        where: 'subject_id = ?',
        whereArgs: [subjectId],
        orderBy: 'downloaded_at DESC',
      );
    }
    return await db.query('local_challenge_sets', orderBy: 'downloaded_at DESC');
  }

  Future<List<Map<String, dynamic>>> getDownloadedChallengeQuestions(String challengeId, {String? setId}) async {
    final db = await database;
    final ids = {challengeId, if (setId != null && setId.isNotEmpty) setId};
    final placeholders = List.filled(ids.length, '?').join(',');
    return await db.query(
      'local_challenge_questions',
      where: 'set_id IN ($placeholders) OR id IN ($placeholders)',
      whereArgs: [...ids, ...ids],
      orderBy: 'order_index ASC',
    );
  }

  Future<Map<String, int>> getDownloadedChallengeQuestionCounts() async {
    final db = await database;
    try {
      final rows = await db.rawQuery(
        'SELECT set_id, COUNT(*) AS cnt FROM local_challenge_questions GROUP BY set_id',
      );
      final counts = <String, int>{};
      for (final r in rows) {
        final sid = r['set_id']?.toString() ?? '';
        final cnt = (r['cnt'] as num?)?.toInt() ?? 0;
        if (sid.isNotEmpty && cnt > 0) {
          counts[sid] = cnt;
        }
      }
      return counts;
    } catch (_) {
      return {};
    }
  }

  Future<bool> isChallengeDownloaded(String challengeId, {String? setId}) async {
    final db = await database;
    final ids = [challengeId, if (setId != null && setId.isNotEmpty) setId];
    final placeholders = List.filled(ids.length, '?').join(',');
    final res = await db.query(
      'local_challenge_sets',
      where: 'challenge_id IN ($placeholders) OR id IN ($placeholders)',
      whereArgs: [...ids, ...ids],
      limit: 1,
    );
    return res.isNotEmpty;
  }

  Future<void> deleteDownloadedChallenge(
    String challengeId, {
    String? setId,
    bool keepPracticeResult = false,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      if (!keepPracticeResult) {
        try {
          await txn.delete(
            'local_challenge_practice',
            where: 'challenge_id = ?',
            whereArgs: [challengeId],
          );
        } catch (_) {}
      }
      final ids = {challengeId, if (setId != null && setId.isNotEmpty) setId};
      for (final id in ids) {
        await txn.delete(
          'local_challenge_questions',
          where: 'set_id = ? OR id = ?',
          whereArgs: [id, id],
        );
        await txn.delete(
          'local_challenge_sets',
          where: 'id = ? OR challenge_id = ?',
          whereArgs: [id, id],
        );
      }
    });
  }

  Future<void> pruneDeletedChallengeSets(Set<String> validChallengeIds) async {
    try {
      final db = await database;
      final sets = await db.query('local_challenge_sets', columns: ['id', 'challenge_id']);
      final toDelete = <String>{};
      for (final s in sets) {
        final id = s['id']?.toString();
        final cId = s['challenge_id']?.toString();
        final isIdValid = id != null && id.isNotEmpty && validChallengeIds.contains(id);
        final isCIdValid = cId != null && cId.isNotEmpty && validChallengeIds.contains(cId);
        if (!isIdValid && !isCIdValid) {
          if (id != null && id.isNotEmpty) toDelete.add(id);
          if (cId != null && cId.isNotEmpty) toDelete.add(cId);
        }
      }
      for (final id in toDelete) {
        await deleteDownloadedChallenge(id);
      }
    } catch (_) {}
  }

  // ── Practice results persistence ──────────────────────────────────────────
  Future<void> saveChallengePracticeResult({
    required String challengeId,
    required int score,
    required int totalQuestions,
    required Map<String, String> userAnswers,
    int? timeSpentSeconds,
  }) async {
    final db = await database;
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS local_challenge_practice (
          challenge_id TEXT PRIMARY KEY,
          score INTEGER NOT NULL,
          total_questions INTEGER NOT NULL,
          time_spent_seconds INTEGER,
          user_answers TEXT NOT NULL,
          completed_at TEXT NOT NULL
        )
      ''');
    } catch (_) {}

    await db.insert(
      'local_challenge_practice',
      {
        'challenge_id': challengeId,
        'score': score,
        'total_questions': totalQuestions,
        'time_spent_seconds': timeSpentSeconds ?? 0,
        'user_answers': jsonEncode(userAnswers),
        'completed_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, dynamic>?> getChallengePracticeResult(String challengeId, {String? setId}) async {
    final db = await database;
    try {
      final ids = {challengeId, if (setId != null && setId.isNotEmpty) setId};
      final placeholders = List.filled(ids.length, '?').join(',');
      final res = await db.query(
        'local_challenge_practice',
        where: 'challenge_id IN ($placeholders)',
        whereArgs: [...ids],
        orderBy: 'completed_at DESC',
        limit: 1,
      );
      if (res.isNotEmpty) {
        return res.first;
      }
    } catch (_) {}
    return null;
  }

  Future<void> deleteChallengePracticeResult(String challengeId, {String? setId}) async {
    final db = await database;
    try {
      final ids = {challengeId, if (setId != null && setId.isNotEmpty) setId};
      final placeholders = List.filled(ids.length, '?').join(',');
      await db.delete(
        'local_challenge_practice',
        where: 'challenge_id IN ($placeholders)',
        whereArgs: [...ids],
      );
    } catch (_) {}
  }

  Future<Set<String>> getCompletedPracticeChallengeIds() async {
    final db = await database;
    try {
      final res = await db.query(
        'local_challenge_practice',
        columns: ['challenge_id'],
      );
      return res.map((r) => r['challenge_id']?.toString() ?? '').where((id) => id.isNotEmpty).toSet();
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, Map<String, int>>> getChallengePracticeScores() async {
    final db = await database;
    try {
      final res = await db.query(
        'local_challenge_practice',
        columns: ['challenge_id', 'score', 'total_questions'],
      );
      final map = <String, Map<String, int>>{};
      for (final r in res) {
        final id = r['challenge_id']?.toString() ?? '';
        if (id.isNotEmpty) {
          map[id] = {
            'score': (r['score'] as num?)?.toInt() ?? 0,
            'total_questions': (r['total_questions'] as num?)?.toInt() ?? 0,
          };
        }
      }
      return map;
    } catch (_) {
      return {};
    }
  }

  /// Marks a challenge and/or set ID as deleted by the user on this device.
  Future<void> markChallengeAsDeleted(String challengeId, {String? setId}) async {
    final db = await database;
    try {
      final now = DateTime.now().toIso8601String();
      final ids = {challengeId, if (setId != null && setId.isNotEmpty) setId};
      for (final id in ids) {
        await db.insert(
          'user_deleted_challenges',
          {
            'challenge_id': id,
            'deleted_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await deleteDownloadedChallenge(challengeId, setId: setId);
      await deleteChallengePracticeResult(challengeId, setId: setId);
    } catch (_) {}
  }

  /// Returns the set of all challenge IDs deleted by the user.
  Future<Set<String>> getDeletedChallengeIds() async {
    final db = await database;
    try {
      final res = await db.query('user_deleted_challenges', columns: ['challenge_id']);
      return res.map((r) => r['challenge_id']?.toString() ?? '').where((id) => id.isNotEmpty).toSet();
    } catch (_) {
      return {};
    }
  }

  /// Unmarks a challenge as deleted if the user re-downloads or re-attempts it.
  Future<void> unmarkChallengeAsDeleted(String challengeId, {String? setId}) async {
    final db = await database;
    try {
      final ids = {challengeId, if (setId != null && setId.isNotEmpty) setId};
      final placeholders = List.filled(ids.length, '?').join(',');
      await db.delete(
        'user_deleted_challenges',
        where: 'challenge_id IN ($placeholders)',
        whereArgs: [...ids],
      );
    } catch (_) {}
  }

  // ── Tips & News Helpers ───────────────────────────────────────────────────

  /// Upserts remote tips and news items into local SQLite cache.
  /// Preserves existing local `is_read` status without relying on SQLite >= 3.24 UPSERT syntax.
  /// Skips any items deleted locally by the user so remote sync never re-inserts them.
  Future<void> saveTipsAndNews(
    List<Map<String, dynamic>> items, {
    bool pruneMissing = false,
  }) async {
    if (items.isEmpty) return;
    final db = await database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tips_and_news (
        id INTEGER PRIMARY KEY,
        title TEXT NOT NULL,
        content TEXT NOT NULL,
        category TEXT NOT NULL,
        image_url TEXT,
        author TEXT,
        audience TEXT,
        is_pinned INTEGER DEFAULT 0,
        created_at TEXT NOT NULL,
        is_read INTEGER DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tips_news_deletions (
        item_id INTEGER PRIMARY KEY,
        deleted_at TEXT NOT NULL
      )
    ''');

    final deletedRows = await db.query(
      'tips_news_deletions',
      columns: ['item_id'],
    );
    final deletedSet = deletedRows
        .map((r) => (r['item_id'] as num?)?.toInt())
        .whereType<int>()
        .toSet();

    final existingRows = await db.query(
      'tips_and_news',
      columns: ['id', 'is_read'],
    );
    final localReadSet = <int>{};
    for (final row in existingRows) {
      final id = (row['id'] as num?)?.toInt();
      final isRead = (row['is_read'] as num?)?.toInt() == 1;
      if (id != null && isRead) {
        localReadSet.add(id);
      }
    }

    final remoteIds = <int>{};
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final item in items) {
        final rawId = (item['id'] as num?)?.toInt();
        if (rawId == null) continue;
        remoteIds.add(rawId);
        if (deletedSet.contains(rawId)) {
          continue; // Skip items previously deleted by the user!
        }

        final remoteRead =
            item['is_read'] == true || item['is_read'] == 1;
        final isRead = (localReadSet.contains(rawId) || remoteRead) ? 1 : 0;

        batch.insert(
          'tips_and_news',
          {
            'id': rawId,
            'title': item['title']?.toString() ?? '',
            'content': item['content']?.toString() ?? '',
            'category': item['category']?.toString() ?? 'news',
            'image_url': item['image_url']?.toString(),
            'author': item['author']?.toString() ?? 'MatricMate Team',
            'audience': item['audience']?.toString() ?? 'both',
            'is_pinned':
                (item['is_pinned'] == true || item['is_pinned'] == 1) ? 1 : 0,
            'created_at':
                item['created_at']?.toString() ??
                DateTime.now().toIso8601String(),
            'is_read': isRead,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      if (pruneMissing && remoteIds.isNotEmpty) {
        final placeholders = remoteIds.map((_) => '?').join(',');
        batch.delete(
          'tips_and_news',
          where: 'id NOT IN ($placeholders)',
          whereArgs: remoteIds.toList(),
        );
      }
      await batch.commit(noResult: true);
    });
  }

  /// Retrieves cached tips and news joined with local read and user-pinned status.
  /// Excludes any items deleted locally by the user.
  Future<List<Map<String, dynamic>>> getTipsAndNews({
    String? category,
    int limit = 100,
  }) async {
    final db = await database;
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS tips_news_reads (
          item_id INTEGER PRIMARY KEY,
          read_at TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS tips_news_user_pins (
          item_id INTEGER PRIMARY KEY,
          pinned_at TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS tips_news_deletions (
          item_id INTEGER PRIMARY KEY,
          deleted_at TEXT NOT NULL
        )
      ''');
      String query = '''
        SELECT 
          t.id, t.title, t.content, t.category, t.image_url, 
          t.author, t.audience, t.is_pinned, t.created_at,
          CASE WHEN r.item_id IS NOT NULL OR t.is_read = 1 THEN 1 ELSE 0 END AS is_read,
          CASE WHEN up.item_id IS NOT NULL THEN 1 ELSE 0 END AS is_user_pinned
        FROM tips_and_news t
        LEFT JOIN tips_news_reads r ON t.id = r.item_id
        LEFT JOIN tips_news_user_pins up ON t.id = up.item_id
        WHERE t.id NOT IN (SELECT item_id FROM tips_news_deletions)
      ''';
      final List<dynamic> args = [];
      if (category != null && category.isNotEmpty && category.toLowerCase() != 'all') {
        query += ' AND LOWER(t.category) = ? ';
        args.add(category.toLowerCase());
      }
      query += ' ORDER BY (CASE WHEN t.is_pinned = 1 OR up.item_id IS NOT NULL THEN 1 ELSE 0 END) DESC, t.created_at DESC';
      query += ' LIMIT ?';
      args.add(limit);

      return await db.rawQuery(query, args);
    } catch (_) {
      rethrow;
    }
  }

  /// Deletes tips or news items locally and persists tombstones so remote refresh never re-inserts them.
  Future<void> deleteTipsAndNews(List<int> ids) async {
    if (ids.isEmpty) return;
    final db = await database;
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS tips_news_deletions (
          item_id INTEGER PRIMARY KEY,
          deleted_at TEXT NOT NULL
        )
      ''');
      final now = DateTime.now().toIso8601String();
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final id in ids) {
          batch.insert(
            'tips_news_deletions',
            {'item_id': id, 'deleted_at': now},
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          batch.delete(
            'tips_and_news',
            where: 'id = ?',
            whereArgs: [id],
          );
          batch.delete(
            'tips_news_reads',
            where: 'item_id = ?',
            whereArgs: [id],
          );
          batch.delete(
            'tips_news_user_pins',
            where: 'item_id = ?',
            whereArgs: [id],
          );
        }
        await batch.commit(noResult: true);
      });
    } catch (_) {}
  }

  /// Toggles personal pin status for a tip or news item (0ms, 100% local SQLite).
  /// Returns the new pinned state (true = pinned, false = unpinned).
  Future<bool> toggleTipOrNewsUserPin(int id) async {
    final db = await database;
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS tips_news_user_pins (
          item_id INTEGER PRIMARY KEY,
          pinned_at TEXT NOT NULL
        )
      ''');
      final existing = await db.query(
        'tips_news_user_pins',
        where: 'item_id = ?',
        whereArgs: [id],
      );
      if (existing.isNotEmpty) {
        await db.delete(
          'tips_news_user_pins',
          where: 'item_id = ?',
          whereArgs: [id],
        );
        return false;
      } else {
        await db.insert('tips_news_user_pins', {
          'item_id': id,
          'pinned_at': DateTime.now().toIso8601String(),
        });
        return true;
      }
    } catch (_) {
      return false;
    }
  }

  /// Marks a specific tip or news article as read locally (0ms, 0 network).
  Future<void> markTipOrNewsRead(int id) async {
    final db = await database;
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS tips_news_reads (
          item_id INTEGER PRIMARY KEY,
          read_at TEXT NOT NULL
        )
      ''');
      final now = DateTime.now().toIso8601String();
      await db.transaction((txn) async {
        await txn.insert(
          'tips_news_reads',
          {'item_id': id, 'read_at': now},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await txn.update(
          'tips_and_news',
          {'is_read': 1},
          where: 'id = ?',
          whereArgs: [id],
        );
      });
    } catch (_) {}
  }

  /// Marks all tips and news as read locally.
  Future<void> markAllTipsAndNewsRead() async {
    final db = await database;
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS tips_news_reads (
          item_id INTEGER PRIMARY KEY,
          read_at TEXT NOT NULL
        )
      ''');
      final rows = await db.query('tips_and_news', columns: ['id']);
      final now = DateTime.now().toIso8601String();
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final r in rows) {
          final id = r['id'];
          if (id != null) {
            batch.insert(
              'tips_news_reads',
              {'item_id': id, 'read_at': now},
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
        batch.update('tips_and_news', {'is_read': 1});
        await batch.commit(noResult: true);
      });
    } catch (_) {}
  }

  /// Returns count of unread tips and news items.
  Future<int> getUnreadTipsAndNewsCount() async {
    final db = await database;
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS tips_news_reads (
          item_id INTEGER PRIMARY KEY,
          read_at TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS tips_news_deletions (
          item_id INTEGER PRIMARY KEY,
          deleted_at TEXT NOT NULL
        )
      ''');
      final res = await db.rawQuery('''
        SELECT COUNT(*) as count 
        FROM tips_and_news t
        WHERE t.id NOT IN (SELECT item_id FROM tips_news_reads)
          AND t.id NOT IN (SELECT item_id FROM tips_news_deletions)
          AND (t.is_read IS NULL OR t.is_read = 0)
      ''');
      if (res.isNotEmpty && res.first['count'] != null) {
        return (res.first['count'] as num).toInt();
      }
      return 0;
    } catch (_) {
      return 0;
    }
  }
}
