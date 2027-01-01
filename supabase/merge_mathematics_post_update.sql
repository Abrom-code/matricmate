-- =====================================================================
-- Post-Update Migration: Merge Natural Maths (3) + Social Maths (7)
-- into unified "Mathematics" (id = 3, is_common = true)
--
-- IMPORTANT — TIMING:
--   Run this script in the Supabase SQL Editor ONLY AFTER the updated
--   Student App (supporting Grade 9-12 tabs when is_common = true and
--   'Mathematics' subject icon matching) is live on Play Store.
--
--   Policy applied per user spec:
--   - Subject id = 3 renamed to 'Mathematics' (is_common = true)
--   - Entrance & Model exams: Natural rounds labeled '(Natural)',
--     Social entrance exams (730-734) labeled '(Social)' and moved to id = 3
--   - Grade 9 & 10 tests: keep Natural (id = 3), drop Social (id = 7)
--   - Grade 11 & 12 chapters/tests: unified New Curriculum textbooks
--     already match Natural (id = 3); drop duplicate Social rows (id = 7)
--   - Notes: preserve non-zero chapter_number metadata onto Natural notes
--     (130-136) and drop duplicate Social notes (153-159)
--   - Pilot exams, challenges, attempts, bookmarks, and reports remapped
--     from id = 7 to id = 3 before removing subject id = 7
-- =====================================================================

BEGIN;

-- 0. Safety check: ensure both subjects exist before modifying
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.subjects WHERE id = 3) THEN
        RAISE EXCEPTION 'Subject id=3 (Natural Maths) not found; aborting merge.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.subjects WHERE id = 7) THEN
        RAISE EXCEPTION 'Subject id=7 (Social Maths) not found; already merged?';
    END IF;
END $$;

-- ── 1. Label Entrance & Model exams cleanly ───────────────────────────
-- Review note: if any Model (802-806) or 2018 Round (1044, 1049) exams
-- are shared by both streams, remove them from this filter or replace
-- '(Natural)' with '(Both Streams)'.
UPDATE public.tests
SET
    title = TRIM(title) || ' (Natural)',
    updated_at = NOW()
WHERE subject_id = 3
  AND type IN ('entrance', 'model')
  AND title !~* '\bnatural\b';

UPDATE public.tests
SET
    title = CASE
        WHEN title !~* '\bsocial\b' THEN TRIM(title) || ' (Social)'
        ELSE TRIM(title)
    END,
    updated_at = NOW()
WHERE subject_id = 7
  AND type IN ('entrance', 'model');

-- ── 2. Move Social Entrance & Model exams (and their questions) to id = 3 ─
UPDATE public.questions q
SET
    subject_id = 3,
    updated_at = NOW()
FROM public.tests t
WHERE q.test_id = t.id
  AND t.subject_id = 7
  AND t.type IN ('entrance', 'model')
  AND q.subject_id IS DISTINCT FROM 3;

UPDATE public.tests
SET
    subject_id = 3,
    updated_at = NOW()
WHERE subject_id = 7
  AND type IN ('entrance', 'model');

-- ── 3. Preserve non-zero chapter numbers on Natural notes, drop Social notes ─
UPDATE public.notes SET chapter_number = 1 WHERE id = 131 AND subject_id = 3 AND COALESCE(chapter_number, 0) = 0;
UPDATE public.notes SET chapter_number = 4 WHERE id = 132 AND subject_id = 3 AND COALESCE(chapter_number, 0) = 0;
UPDATE public.notes SET chapter_number = 5 WHERE id = 133 AND subject_id = 3 AND COALESCE(chapter_number, 0) = 0;
UPDATE public.notes SET chapter_number = 1 WHERE id = 135 AND subject_id = 3 AND COALESCE(chapter_number, 0) = 0;

-- Preserve user note_ratings on duplicate Social notes before deleting them
DO $$
BEGIN
    IF to_regclass('public.note_ratings') IS NOT NULL THEN
        EXECUTE $sql$
            INSERT INTO public.note_ratings (user_id, note_id, rating, created_at, updated_at)
            SELECT nr.user_id, n3.id, nr.rating, nr.created_at, nr.updated_at
            FROM public.note_ratings nr
            JOIN public.notes n7 ON nr.note_id = n7.id AND n7.subject_id = 7
            JOIN public.notes n3
              ON n3.subject_id = 3
             AND n3.grade = n7.grade
             AND TRIM(COALESCE(n3.file_key, '')) = TRIM(COALESCE(n7.file_key, ''))
            ON CONFLICT (user_id, note_id) DO NOTHING
        $sql$;
    END IF;
END $$;

DELETE FROM public.notes
WHERE subject_id = 7;

-- ── 4. Remap Pilot Exams, Challenges & Question Sets to subject_id = 3 ─
UPDATE public.pilot_exam_subjects
SET
    subject_id = 3,
    subject_name = CASE
        WHEN LOWER(COALESCE(stream, '')) = 'social' THEN 'Mathematics (Social)'
        ELSE subject_name
    END
WHERE subject_id = 7;

UPDATE public.pilot_exam_subjects
SET subject_name = 'Mathematics (Natural)'
WHERE subject_id = 3
  AND LOWER(COALESCE(stream, '')) = 'natural';

UPDATE public.leaderboard_challenges
SET subject_id = 3
WHERE subject_id = 7;

UPDATE public.challenge_question_sets
SET subject_id = 3
WHERE subject_id = 7;

-- ── 5. Preserve user activity on duplicate chapter/grade tests before delete ─
-- Map remaining Social chapter/grade test_ids to their kept Natural Maths
-- test_id (matching grade, chapter_number, type, and title).
CREATE TEMP TABLE _test_remap (
    old_test_id integer PRIMARY KEY,
    new_test_id integer NOT NULL
) ON COMMIT DROP;

INSERT INTO _test_remap (old_test_id, new_test_id)
SELECT DISTINCT ON (t7.id) t7.id, t3.id
FROM public.tests t7
LEFT JOIN public.chapters c7 ON t7.chapter_id = c7.id
JOIN public.tests t3 ON t3.subject_id = 3 AND t3.type = t7.type
LEFT JOIN public.chapters c3 ON t3.chapter_id = c3.id
WHERE t7.subject_id = 7
  AND t7.type IN ('chapter', 'grade')
  AND LOWER(TRIM(t3.title)) = LOWER(TRIM(t7.title))
  AND COALESCE(c3.grade, t3.grade) = COALESCE(c7.grade, t7.grade)
  AND (
      t7.type = 'grade'
      OR c3.chapter_number = c7.chapter_number
  )
ORDER BY t7.id, t3.id;

-- Remap test_attempts onto kept Natural test_id (when table exists remotely)
DO $$
BEGIN
    IF to_regclass('public.test_attempts') IS NOT NULL THEN
        EXECUTE $sql$
            UPDATE public.test_attempts ta
            SET test_id = m.new_test_id
            FROM _test_remap m
            WHERE ta.test_id = m.old_test_id
        $sql$;
    END IF;
END $$;

-- Remap question_reports (both question_id and test_id) where a direct match exists
CREATE TEMP TABLE _question_remap (
    old_question_id integer PRIMARY KEY,
    new_question_id integer NOT NULL
) ON COMMIT DROP;

INSERT INTO _question_remap (old_question_id, new_question_id)
SELECT DISTINCT ON (q7.id) q7.id, q3.id
FROM public.questions q7
JOIN _test_remap m ON q7.test_id = m.old_test_id
JOIN public.questions q3
  ON q3.test_id = m.new_test_id
 AND TRIM(q3.question_text) = TRIM(q7.question_text)
ORDER BY q7.id, q3.id;

-- Copy bookmarks to mapped questions cleanly (when table exists remotely)
DO $$
BEGIN
    IF to_regclass('public.bookmarks') IS NOT NULL THEN
        EXECUTE $sql$
            INSERT INTO public.bookmarks (user_id, question_id, created_at)
            SELECT b.user_id, qm.new_question_id, b.created_at
            FROM public.bookmarks b
            JOIN _question_remap qm ON b.question_id = qm.old_question_id
            ON CONFLICT (user_id, question_id) DO NOTHING
        $sql$;
    END IF;
END $$;

UPDATE public.question_reports qr
SET question_id = qm.new_question_id
FROM _question_remap qm
WHERE qr.question_id = qm.old_question_id;

UPDATE public.question_reports qr
SET test_id = tm.new_test_id
FROM _test_remap tm
WHERE qr.test_id = tm.old_test_id;

-- ── 6. Delete Social Maths duplicate questions, tests, chapters & subject 7 ─
DELETE FROM public.questions
WHERE test_id IN (
    SELECT id FROM public.tests WHERE subject_id = 7
);

DELETE FROM public.tests
WHERE subject_id = 7;

DELETE FROM public.chapters
WHERE subject_id = 7;

-- Update subject id = 3 to unified "Mathematics" visible to both streams
UPDATE public.subjects
SET
    name = 'Mathematics',
    is_common = true,
    is_natural = false,
    updated_at = NOW()
WHERE id = 3;

-- Remove old Social Maths subject row
DELETE FROM public.subjects
WHERE id = 7;

COMMIT;
