-- =====================================================================
-- Rename Subject 'SAT' -> 'Aptitude'
--
-- Updates `public.subjects` so the Aptitude subject row uses the clean
-- canonical name 'Aptitude' instead of 'SAT'. Safe if already renamed.
-- =====================================================================

BEGIN;

UPDATE public.subjects
SET name = 'Aptitude'
WHERE LOWER(TRIM(name)) = 'sat'
  AND NOT EXISTS (
      SELECT 1
      FROM public.subjects existing
      WHERE LOWER(TRIM(existing.name)) = 'aptitude'
  );

COMMIT;

SELECT id, name, is_natural, is_common
FROM public.subjects
ORDER BY id;
