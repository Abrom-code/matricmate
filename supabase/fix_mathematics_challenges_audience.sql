-- =====================================================================
-- Fix Mathematics Challenges Audience After Natural/Social Merge
--
-- Why needed:
--   After merge_mathematics_post_update.sql moved Social Maths (id = 7)
--   challenges into unified Mathematics (id = 3, is_common = true),
--   cleanup_duplicate_math_challenges.sql deleted repeated completed
--   'social' challenges and only promoted 'social' drafts to 'both'.
--   The remaining challenges kept `audience = 'natural'`, hiding them
--   from Social students in the app and blocking `rpc_start_attempt`.
--
-- What this does:
--   Updates `public.leaderboard_challenges` under unified Mathematics
--   (subject_id = 3) from 'natural' or 'social' to 'both' (Common),
--   UNLESS the challenge title explicitly targets a single stream
--   (contains whole-word 'natural' or 'social').
-- =====================================================================

BEGIN;

UPDATE public.leaderboard_challenges
SET
    audience = 'both',
    updated_at = NOW()
WHERE subject_id = 3
  AND LOWER(COALESCE(audience, '')) IN ('natural', 'social')
  AND title !~* '\mnatural\M'
  AND title !~* '\msocial\M';

COMMIT;

-- Verification summary: review resulting counts by status & audience
SELECT
    status,
    audience,
    COUNT(*) AS challenge_count
FROM public.leaderboard_challenges
WHERE subject_id = 3
GROUP BY status, audience
ORDER BY status, audience;
