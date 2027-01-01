-- ==============================================================================
-- 0020_scheduled_notifications_and_unique_fcm_tokens.sql
--
-- 1. Scheduled notification support on `public.notifications`:
--    - Adds `scheduled_at` and `fcm_dispatched_at` columns
--    - Backfills existing rows cleanly (marking immediate/past rows dispatched)
--    - Updates student SELECT RLS so future-scheduled notifications remain hidden
--      until `scheduled_at <= now()`
-- 2. Unique FCM token binding on `public.users`:
--    - Clears older duplicate `fcm_token` copies (keeping most active row)
--    - Installs trigger `trg_users_claim_unique_fcm_token` so saving a device
--      token automatically detaches it from any previous user account on that device
-- ==============================================================================

BEGIN;

-- ── 1. Scheduled Notifications Columns & Indexing ────────────────────────────

ALTER TABLE public.notifications
  ADD COLUMN IF NOT EXISTS scheduled_at timestamptz,
  ADD COLUMN IF NOT EXISTS fcm_dispatched_at timestamptz;

UPDATE public.notifications
SET scheduled_at = (payload->>'scheduled_at')::timestamptz
WHERE scheduled_at IS NULL
  AND coalesce(trim(payload->>'scheduled_at'), '') ~ '^\d{4}-\d{2}-\d{2}';

-- Mark existing past or immediate notifications as already dispatched
UPDATE public.notifications
SET fcm_dispatched_at = COALESCE(scheduled_at, created_at, now())
WHERE fcm_dispatched_at IS NULL
  AND (scheduled_at IS NULL OR scheduled_at <= now());

CREATE INDEX IF NOT EXISTS idx_notifications_pending_schedule
  ON public.notifications (scheduled_at ASC)
  WHERE fcm_dispatched_at IS NULL AND scheduled_at IS NOT NULL;

-- ── 2. Update Student SELECT RLS to Hide Future-Scheduled Rows ───────────────

DROP POLICY IF EXISTS "Users can view targeted or broadcast notifications" ON public.notifications;
CREATE POLICY "Users can view targeted or broadcast notifications" ON public.notifications
  FOR SELECT USING (
    public.is_admin()
    OR (
      (scheduled_at IS NULL OR scheduled_at <= now())
      AND (
        auth.uid() = user_id
        OR (
          user_id IS NULL
          AND (
            coalesce(nullif(trim(target_status), ''), nullif(trim(payload->>'target_status'), '')) IS NULL
            OR EXISTS (
              SELECT 1
              FROM public.users u
              WHERE u.id = auth.uid()
                AND (
                  CASE
                    WHEN lower(coalesce(u.subscription_status, 'inactive')) = 'active'
                         AND (u.subscription_expires_at IS NULL OR u.subscription_expires_at > now())
                      THEN 'active'
                    WHEN lower(coalesce(u.subscription_status, 'inactive')) = 'pending'
                      THEN 'pending'
                    ELSE 'inactive'
                  END
                ) = lower(
                  coalesce(nullif(trim(target_status), ''), nullif(trim(payload->>'target_status'), ''))
                )
            )
          )
        )
      )
    )
  );

-- ── 3. Unique Device FCM Token Ownership on `public.users` ───────────────────

-- Clean up any existing duplicate fcm_token rows, keeping the latest active row
WITH ranked_tokens AS (
  SELECT
    id,
    fcm_token,
    ROW_NUMBER() OVER (
      PARTITION BY fcm_token
      ORDER BY last_active_at DESC NULLS LAST, created_at DESC NULLS LAST, id DESC
    ) AS rn
  FROM public.users
  WHERE fcm_token IS NOT NULL AND btrim(fcm_token) <> ''
)
UPDATE public.users u
SET fcm_token = NULL
FROM ranked_tokens rt
WHERE u.id = rt.id
  AND rt.rn > 1;

CREATE OR REPLACE FUNCTION public.claim_unique_fcm_token()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  UPDATE public.users
  SET fcm_token = NULL
  WHERE id <> NEW.id
    AND fcm_token = NEW.fcm_token;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_users_claim_unique_fcm_token ON public.users;
CREATE TRIGGER trg_users_claim_unique_fcm_token
  AFTER INSERT OR UPDATE OF fcm_token ON public.users
  FOR EACH ROW
  WHEN (NEW.fcm_token IS NOT NULL AND btrim(NEW.fcm_token) <> '')
  EXECUTE FUNCTION public.claim_unique_fcm_token();

COMMIT;
