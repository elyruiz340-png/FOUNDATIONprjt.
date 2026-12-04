-- Add Food Costing & Recipe Management to the existing branch-settings permission namespace.
-- This migration changes permission validation only; it does not create costing data or alter inventory.
BEGIN;

DO $patch$
DECLARE
  v_def text;
  v_old text;
  v_new text;
BEGIN
  v_def := pg_get_functiondef(
    'public.edmel_admin_save_manager_branch_permissions(uuid,uuid,uuid,jsonb)'::regprocedure
  );

  v_old := $old$'business_profile','tax','service_charge','discounts_vouchers',
          'payment_methods','receipt_settings'$old$;
  v_new := $new$'business_profile','tax','service_charge','discounts_vouchers',
          'payment_methods','receipt_settings','food_costing'$new$;

  IF position(v_old IN v_def) = 0 THEN
    RAISE EXCEPTION 'Could not locate the expected branch settings permission allowlist';
  END IF;

  v_def := replace(v_def, v_old, v_new);

  IF position(v_new IN v_def) = 0 THEN
    RAISE EXCEPTION 'Could not safely extend the branch settings permission allowlist';
  END IF;

  EXECUTE v_def;
END;
$patch$;

COMMIT;
