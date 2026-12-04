-- Restrict Manager PIN verification to Manager accounts configured for PIN.
-- Cashier and Dispatcher PIN verification behavior remains unchanged.
CREATE OR REPLACE FUNCTION public.edmel_verify_staff_login_credentials_global(
  p_username text,
  p_pin text,
  p_expected_position text
)
RETURNS TABLE(
  cashier_user_id uuid,
  restaurant_user_id uuid,
  restaurant_id uuid,
  restaurant_slug text,
  role text,
  staff_position text,
  permissions jsonb
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid;
  v_restaurant_user_id uuid;
  v_restaurant_id uuid;
  v_restaurant_slug text;
  v_role text;
  v_position text;
  v_permissions jsonb;
  v_pin_hash text;
  v_failed_attempts integer;
  v_locked_at timestamptz;
BEGIN
  IF p_username IS NULL
     OR length(btrim(p_username)) = 0
     OR length(btrim(p_username)) > 80
     OR p_pin IS NULL
     OR p_pin !~ '^[0-9]{6}$'
     OR lower(btrim(coalesce(p_expected_position, ''))) NOT IN ('cashier','manager','dispatcher') THEN
    RETURN;
  END IF;

  SELECT
    ru.id,
    ru.user_id,
    ru.restaurant_id,
    r.slug,
    ru.role,
    ru.position,
    ru.permissions,
    cc.pin_hash,
    cc.failed_attempts,
    cc.locked_at
  INTO
    v_restaurant_user_id,
    v_user_id,
    v_restaurant_id,
    v_restaurant_slug,
    v_role,
    v_position,
    v_permissions,
    v_pin_hash,
    v_failed_attempts,
    v_locked_at
  FROM public.restaurant_users ru
  JOIN public.restaurants r
    ON r.id = ru.restaurant_id
  JOIN public.cashier_credentials cc
    ON cc.restaurant_user_id = ru.id
  WHERE lower(btrim(ru.cashier_username)) = lower(btrim(p_username))
    AND lower(coalesce(ru.role, '')) = 'staff'
    AND ru.is_active = true
    AND (
      (lower(btrim(p_expected_position)) = 'cashier'
        AND lower(btrim(coalesce(ru.position, 'cashier'))) = 'cashier')
      OR (lower(btrim(p_expected_position)) = 'manager'
        AND lower(btrim(coalesce(ru.position, ''))) = 'manager')
      OR (lower(btrim(p_expected_position)) = 'dispatcher'
        AND lower(btrim(coalesce(ru.position, ''))) = 'dispatcher'
        AND coalesce(ru.permissions, '{}'::jsonb)->>'dispatcher' = 'true')
    )
    AND (
      lower(btrim(p_expected_position)) <> 'manager'
      OR coalesce(ru.manager_auth_method, 'pin') = 'pin'
    )
    AND EXISTS (
      SELECT 1
      FROM public.staff_branch_access sba
      JOIN public.restaurant_branches b
        ON b.id = sba.branch_id
       AND b.restaurant_id = sba.restaurant_id
      WHERE sba.restaurant_user_id = ru.id
        AND sba.restaurant_id = ru.restaurant_id
        AND sba.is_active = true
        AND b.is_active = true
    )
  LIMIT 1
  FOR UPDATE OF cc;

  IF NOT FOUND OR v_locked_at IS NOT NULL OR v_pin_hash IS NULL THEN
    RETURN;
  END IF;

  IF extensions.crypt(p_pin, v_pin_hash) = v_pin_hash THEN
    UPDATE public.cashier_credentials AS cc
    SET failed_attempts = 0,
        locked_at = NULL,
        updated_at = now()
    WHERE cc.restaurant_user_id = v_restaurant_user_id;

    RETURN QUERY
    SELECT v_user_id, v_restaurant_user_id, v_restaurant_id,
           v_restaurant_slug, v_role, v_position, v_permissions;
    RETURN;
  END IF;

  UPDATE public.cashier_credentials AS cc
  SET failed_attempts = least(coalesce(v_failed_attempts, 0) + 1, 5),
      locked_at = CASE
        WHEN coalesce(v_failed_attempts, 0) + 1 >= 5 THEN now()
        ELSE NULL
      END,
      updated_at = now()
  WHERE cc.restaurant_user_id = v_restaurant_user_id;

  RETURN;
END;
$function$;
