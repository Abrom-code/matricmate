import 'package:sqflite/sqflite.dart';

class DBschema {
  static Future<void> create(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');

    await db.execute('''
      CREATE TABLE user(
        id TEXT PRIMARY KEY,
        first_name TEXT NOT NULL,
        last_name TEXT,
        email TEXT NOT NULL,
        stream TEXT,
        subscription_status TEXT DEFAULT 'inactive',
        created_at TEXT,
        receipt_upload_count INTEGER DEFAULT 0,
        subscription_plan TEXT,
        subscription_expires_at TEXT
      );
    ''');

    await db.execute('''
      CREATE TABLE subjects (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL UNIQUE,
        is_natural INTEGER NOT NULL,
        is_common INTEGER DEFAULT 0,
        is_downloaded INTEGER DEFAULT 0,
        is_entrance_downloaded INTEGER DEFAULT 0,
        entrance_count INTEGER DEFAULT 0,
        model_count INTEGER DEFAULT 0
      );
    ''');

    await db.execute('''
      CREATE TABLE chapters (
        id INTEGER PRIMARY KEY,
        subject_id INTEGER NOT NULL,
        grade INTEGER NOT NULL,
        chapter_number INTEGER NOT NULL,
        title TEXT NOT NULL,
        FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE
      );
    ''');

    await db.execute('''
      CREATE TABLE passages (
        id INTEGER PRIMARY KEY,
        content TEXT NOT NULL,
        title TEXT,
        image_url TEXT
      );
    ''');

    await db.execute('''
      CREATE TABLE tests (
        id INTEGER PRIMARY KEY,
        subject_id INTEGER NOT NULL,
        grade INTEGER,
        time INT DEFAULT -1,
        chapter_id INTEGER,
        title TEXT NOT NULL,
        type TEXT NOT NULL DEFAULT 'chapter',
        question_count INTEGER NOT NULL,
        description TEXT,
        created_at TEXT NOT NULL,
        is_premium INTEGER DEFAULT 1,
        status TEXT DEFAULT 'published',
        FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE,
        FOREIGN KEY(chapter_id) REFERENCES chapters(id) ON DELETE CASCADE
      );
    ''');

    await db.execute('''
      CREATE TABLE questions (
        id INTEGER PRIMARY KEY,
        subject_id INTEGER NOT NULL,
        grade INTEGER,
        chapter_id INTEGER,
        test_id INTEGER NOT NULL,
        passage_id INTEGER,
        question_text TEXT NOT NULL,
        image_url TEXT,
        options TEXT NOT NULL,
        correct_option_index INTEGER NOT NULL,
        explanation_en TEXT,
        explanation_am TEXT,
        explanation_image_url TEXT,
        question_order INTEGER DEFAULT 1,
        section_id INTEGER,
        section_title TEXT,

        FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE,
        FOREIGN KEY(chapter_id) REFERENCES chapters(id) ON DELETE SET NULL,
        FOREIGN KEY(test_id) REFERENCES tests(id) ON DELETE CASCADE,
        FOREIGN KEY(passage_id) REFERENCES passages(id) ON DELETE SET NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE results (
        user_id TEXT NOT NULL,
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        test_id INTEGER NOT NULL,
        testQuestions TEXT,
        selectedAnswers TEXT,
        correctAnswers INTEGER,
        isCompleted INTEGER DEFAULT 1,
        checkedQuestions TEXT,
        remainingSeconds INTEGER DEFAULT 0,
        completed_at TEXT,
        UNIQUE(user_id, test_id)
      );
    ''');
    await db.execute('''
      CREATE TABLE bookmarks (
        user_id TEXT NOT NULL,
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        question_id INTEGER UNIQUE,
        saved_at INTEGER NOT NULL
        );
''');

    await db.execute(
      'CREATE INDEX idx_questions_subject_grade ON questions(subject_id, grade)',
    );

    await db.execute(
      'CREATE INDEX idx_questions_chapter ON questions(chapter_id)',
    );

    await db.execute('CREATE INDEX idx_questions_test ON questions(test_id)');

    await db.execute(
      'CREATE INDEX idx_questions_passage ON questions(passage_id)',
    );

    await db.execute(
      'CREATE INDEX idx_tests_subject_grade_chapter ON tests(subject_id, grade, chapter_id)',
    );

    await db.execute('''
      CREATE TABLE notifications (
        id INTEGER PRIMARY KEY,
        user_id TEXT NOT NULL,
        title TEXT NOT NULL,
        body TEXT NOT NULL,
        type TEXT NOT NULL DEFAULT 'announcement',
        payload TEXT,
        target_stream TEXT,
        target_status TEXT,
        is_read INTEGER DEFAULT 0,
        created_at TEXT NOT NULL
      );
    ''');

    await db.execute(
      'CREATE INDEX idx_notifications_user ON notifications(user_id, created_at)',
    );

    // Tracks dismissed notifications to prevent re-insertion on remote sync.
    await db.execute('''
      CREATE TABLE notification_dismissals (
        notification_id INTEGER NOT NULL,
        user_id TEXT NOT NULL,
        dismissed_at TEXT NOT NULL DEFAULT (datetime('now')),
        PRIMARY KEY (notification_id, user_id)
      );
    ''');

    await db.execute(
      'CREATE INDEX idx_dismissals_user ON notification_dismissals(user_id)',
    );

    // ── Local Challenge Store (for offline practice of closed challenges) ────
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_challenge_sets (
        id TEXT PRIMARY KEY,
        challenge_id TEXT NOT NULL,
        subject_id INTEGER NOT NULL,
        title TEXT NOT NULL,
        audience TEXT DEFAULT 'both',
        is_premium INTEGER DEFAULT 1,
        downloaded_at TEXT NOT NULL
      );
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
        image_url TEXT,
        FOREIGN KEY(set_id) REFERENCES local_challenge_sets(id) ON DELETE CASCADE
      );
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_challenge_questions_set ON local_challenge_questions(set_id, order_index)',
    );

    // ── Notes Table (for chapter & grade notes) ──────────────────────────────
    await db.execute('''
      CREATE TABLE IF NOT EXISTS notes (
        id INTEGER PRIMARY KEY,
        subject_id INTEGER NOT NULL,
        chapter_id INTEGER,
        grade INTEGER NOT NULL,
        chapter_number INTEGER NOT NULL,
        title TEXT NOT NULL,
        description TEXT,
        file_key TEXT,
        file_url TEXT,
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
        user_rating INTEGER DEFAULT 0,
        created_at TEXT,
        FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE,
        FOREIGN KEY(chapter_id) REFERENCES chapters(id) ON DELETE SET NULL
      );
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_notes_subject_grade ON notes(subject_id, grade)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_notes_chapter ON notes(chapter_id)',
    );

    // ── Pilot Exams Tables ──────────────────────────────────────────────────
    await db.execute('''
      CREATE TABLE IF NOT EXISTS pilot_exams (
        id INTEGER PRIMARY KEY,
        title TEXT NOT NULL,
        description TEXT,
        edition TEXT DEFAULT '2019 E.C.',
        is_premium INTEGER DEFAULT 1,
        is_active INTEGER DEFAULT 1,
        status TEXT DEFAULT 'published',
        created_at TEXT
      );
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
      );
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pilot_subjects ON pilot_exam_subjects(pilot_exam_id, stream)',
    );

    // ── Tips & News Tables ──────────────────────────────────────────────────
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
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS tips_news_reads (
        item_id INTEGER PRIMARY KEY,
        read_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS tips_news_user_pins (
        item_id INTEGER PRIMARY KEY,
        pinned_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS tips_news_deletions (
        item_id INTEGER PRIMARY KEY,
        deleted_at TEXT NOT NULL
      );
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_tips_news_created ON tips_and_news(created_at DESC)',
    );
  }
}
