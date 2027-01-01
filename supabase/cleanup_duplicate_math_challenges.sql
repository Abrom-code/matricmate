-- =====================================================================
-- Cleanup Repeated Mathematics Challenges (subject_id = 3)
--
-- Applies the post-merge policy for unified Mathematics challenges:
--   1. Drafts: change 'social' audience -> 'both' (Common).
--   2. Completed (closed / archived / ended): delete ONLY repeated
--      'social' Mathematics challenges that share the same title as a
--      published 'natural' or 'both' Mathematics challenge, along with
--      their questions, attempts, answers, reports, and orphan sets.
-- =====================================================================

BEGIN;

-- ── 1. Update draft Social Mathematics challenges to 'both' (Common) ─
UPDATE public.leaderboard_challenges
SET audience = 'both'
WHERE subject_id = 3
  AND LOWER(COALESCE(status, '')) = 'draft'
  AND LOWER(COALESCE(audience, '')) = 'social';

-- ── 2. Collect repeated completed Social Mathematics challenges ──────
CREATE TEMP TABLE _dup_social_math_challenges (
    id uuid PRIMARY KEY,
    set_id uuid
) ON COMMIT DROP;

INSERT INTO _dup_social_math_challenges (id, set_id)
SELECT lc.id, lc.set_id
FROM public.leaderboard_challenges lc
WHERE lc.subject_id = 3
  AND LOWER(COALESCE(lc.audience, '')) = 'social'
  AND (
      LOWER(COALESCE(lc.status, '')) IN ('closed', 'archived', 'completed')
      OR (
          LOWER(COALESCE(lc.status, '')) <> 'draft'
          AND lc.ends_at IS NOT NULL
          AND lc.ends_at <= NOW()
      )
  )
  AND EXISTS (
      SELECT 1
      FROM public.leaderboard_challenges lc_keep
      WHERE lc_keep.id <> lc.id
        AND lc_keep.subject_id = 3
        AND LOWER(COALESCE(lc_keep.status, '')) <> 'draft'
        AND LOWER(COALESCE(lc_keep.audience, '')) IN ('natural', 'both')
        AND LOWER(TRIM(lc_keep.title)) = LOWER(TRIM(lc.title))
  );

-- Collect question sets only used by those removed duplicate challenges
CREATE TEMP TABLE _orphan_math_challenge_sets (
    id uuid PRIMARY KEY
) ON COMMIT DROP;

INSERT INTO _orphan_math_challenge_sets (id)
SELECT DISTINCT d.set_id
FROM _dup_social_math_challenges d
WHERE d.set_id IS NOT NULL
  AND NOT EXISTS (
      SELECT 1
      FROM public.leaderboard_challenges keep_lc
      WHERE keep_lc.set_id = d.set_id
        AND keep_lc.id NOT IN (SELECT id FROM _dup_social_math_challenges)
  );

-- ── 3. Delete dependent challenge data & duplicate challenges ─────────
DELETE FROM public.challenge_answers
WHERE attempt_id IN (
    SELECT id FROM public.challenge_attempts
    WHERE challenge_id IN (SELECT id FROM _dup_social_math_challenges)
)
   OR question_id IN (
    SELECT id FROM public.challenge_questions
    WHERE challenge_id IN (SELECT id FROM _dup_social_math_challenges)
       OR set_id IN (SELECT id FROM _orphan_math_challenge_sets)
);

DELETE FROM public.challenge_attempts
WHERE challenge_id IN (SELECT id FROM _dup_social_math_challenges);

DELETE FROM public.question_reports
WHERE challenge_question_id IN (
    SELECT id FROM public.challenge_questions
    WHERE challenge_id IN (SELECT id FROM _dup_social_math_challenges)
       OR set_id IN (SELECT id FROM _orphan_math_challenge_sets)
);

DELETE FROM public.challenge_questions
WHERE challenge_id IN (SELECT id FROM _dup_social_math_challenges)
   OR set_id IN (SELECT id FROM _orphan_math_challenge_sets);

DELETE FROM public.leaderboard_challenges
WHERE id IN (SELECT id FROM _dup_social_math_challenges);

DELETE FROM public.challenge_question_sets
WHERE id IN (SELECT id FROM _orphan_math_challenge_sets);

COMMIT;
