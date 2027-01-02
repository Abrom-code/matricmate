-- ==============================================================================
-- 0021_prevent_duplicate_pending_receipts.sql
--
-- Prevents a student account from creating multiple simultaneous 'pending'
-- payment receipts or uploading a receipt while already active/premium:
-- 1. Marks stale duplicate 'pending' receipts per user as rejected (keeping
--    only the newest pending submission when the user is not already active).
-- 2. Marks leftover 'pending' receipts for already active (unexpired) users
--    as superseded so they no longer clutter the Pending queue.
-- 3. Syncs users.subscription_status = 'pending' when an open pending receipt
--    exists for an inactive user.
-- 4. Enforces at most one 'pending' receipt per user via partial unique index.
-- 5. Adds BEFORE INSERT guard trigger ('already_premium' / 'pending_receipt_exists')
--    and AFTER INSERT trigger atomically setting users.subscription_status = 'pending'.
-- ==============================================================================

BEGIN;

-- ── 1. Close Pending Receipts Belonging to Already Active (Unexpired) Users ─
UPDATE public.payment_receipts pr
SET status = 'rejected',
    reviewed_at = COALESCE(pr.reviewed_at, now()),
    rejection_reason = COALESCE(
      NULLIF(btrim(pr.rejection_reason), ''),
      'Superseded: account is already active'
    )
FROM public.users u
WHERE u.id::text = pr.user_id::text
  AND lower(coalesce(pr.status, '')) = 'pending'
  AND lower(coalesce(u.subscription_status, 'inactive')) = 'active'
  AND (u.subscription_expires_at IS NULL OR u.subscription_expires_at > now());

-- ── 2. Deduplicate Existing Multiple Pending Receipts Per User ────────────────
WITH ranked_pending AS (
  SELECT
    id,
    ROW_NUMBER() OVER (
      PARTITION BY user_id
      ORDER BY created_at DESC NULLS LAST, id DESC
    ) AS rn
  FROM public.payment_receipts
  WHERE lower(coalesce(status, '')) = 'pending'
)
UPDATE public.payment_receipts pr
SET status = 'rejected',
    reviewed_at = COALESCE(pr.reviewed_at, now()),
    rejection_reason = COALESCE(
      NULLIF(btrim(pr.rejection_reason), ''),
      'Superseded duplicate pending submission'
    )
FROM ranked_pending rp
WHERE pr.id = rp.id
  AND rp.rn > 1;

-- Normalize any mixed-case/whitespace pending status before indexing
UPDATE public.payment_receipts
SET status = 'pending'
WHERE lower(coalesce(status, '')) = 'pending'
  AND status <> 'pending';

-- ── 3. Sync Users Stuck on 'inactive' Despite Having an Open Pending Receipt ─
UPDATE public.users u
SET subscription_status = 'pending'
WHERE lower(coalesce(u.subscription_status, 'inactive')) = 'inactive'
  AND EXISTS (
    SELECT 1
    FROM public.payment_receipts pr
    WHERE pr.user_id::text = u.id::text
      AND pr.status = 'pending'
  );

-- ── 4. Enforce At Most One Pending Receipt Per User ───────────────────────────
CREATE UNIQUE INDEX IF NOT EXISTS uq_payment_receipts_one_pending_per_user
  ON public.payment_receipts (user_id)
  WHERE status = 'pending';

-- ── 5. Atomic BEFORE INSERT Guard Trigger ─────────────────────────────────────
CREATE OR REPLACE FUNCTION public.guard_payment_receipt_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_sub_status text;
  v_expires_at timestamptz;
  v_incoming_status text;
BEGIN
  v_incoming_status := COALESCE(NULLIF(lower(btrim(NEW.status)), ''), 'pending');

  IF v_incoming_status <> 'pending' THEN
    RETURN NEW;
  END IF;

  NEW.status := 'pending';

  -- Serialize concurrent inserts for the same student account
  SELECT lower(coalesce(u.subscription_status, 'inactive')),
         u.subscription_expires_at
    INTO v_sub_status, v_expires_at
    FROM public.users u
   WHERE u.id::text = NEW.user_id::text
   FOR UPDATE;

  IF v_sub_status = 'active'
     AND (v_expires_at IS NULL OR v_expires_at > now()) THEN
    RAISE EXCEPTION 'already_premium'
      USING ERRCODE = 'P0001',
            DETAIL = 'Account already has an active subscription.',
            HINT = 'Active subscribers cannot submit new payment receipts.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.payment_receipts pr
    WHERE pr.user_id::text = NEW.user_id::text
      AND pr.status = 'pending'
  ) THEN
    RAISE EXCEPTION 'pending_receipt_exists'
      USING ERRCODE = '23505',
            CONSTRAINT = 'uq_payment_receipts_one_pending_per_user',
            DETAIL = 'A pending payment receipt already exists for this user.';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_payment_receipt_insert ON public.payment_receipts;
CREATE TRIGGER trg_guard_payment_receipt_insert
  BEFORE INSERT ON public.payment_receipts
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_payment_receipt_insert();

-- ── 6. Atomic AFTER INSERT Sync of users.subscription_status ──────────────────
CREATE OR REPLACE FUNCTION public.sync_user_pending_on_receipt_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.status = 'pending' THEN
    UPDATE public.users u
       SET subscription_status = 'pending'
     WHERE u.id::text = NEW.user_id::text
       AND lower(coalesce(u.subscription_status, 'inactive')) <> 'pending'
       AND NOT (
         lower(coalesce(u.subscription_status, 'inactive')) = 'active'
         AND (u.subscription_expires_at IS NULL OR u.subscription_expires_at > now())
       );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_user_pending_on_receipt_insert ON public.payment_receipts;
CREATE TRIGGER trg_sync_user_pending_on_receipt_insert
  AFTER INSERT ON public.payment_receipts
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_user_pending_on_receipt_insert();

COMMIT;
