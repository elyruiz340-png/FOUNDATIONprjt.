-- Allow Manager view-only access to load the Food Costing settings workspace.
-- No recipe data, ingredient pricing, inventory movements, or change-request writes are enabled.
BEGIN;

DO $patch$
DECLARE
  v_def text;
  v_old text;
  v_new text;
BEGIN
  v_def := pg_get_functiondef(
    'public.edmel_has_branch_setting_permission(uuid,uuid,text,text)'::regprocedure
  );

  v_old := $old$or p_setting_group not in ('business_profile','tax','service_charge','discounts_vouchers','payment_methods','receipt_settings')$old$;
  v_new := $new$or p_setting_group not in ('business_profile','tax','service_charge','discounts_vouchers','payment_methods','receipt_settings','food_costing')$new$;

  IF position(v_old IN v_def) = 0 THEN
    RAISE EXCEPTION 'Could not locate the expected branch settings permission group allowlist';
  END IF;

  v_def := replace(v_def, v_old, v_new);
  EXECUTE v_def;

  v_def := pg_get_functiondef(
    'public.edmel_get_branch_setting_config(uuid,uuid,text)'::regprocedure
  );

  v_old := $old$    when 'receipt_settings' then
      select coalesce((
        select jsonb_build_object('settings',rs.settings,'logo_url',rs.logo_url)
        from public.restaurant_receipt_settings rs where rs.restaurant_id=p_restaurant_id
      ),'{}'::jsonb) into v_master;
    else
      raise exception 'Unsupported settings group' using errcode='22023';
$old$;
  v_new := $new$    when 'receipt_settings' then
      select coalesce((
        select jsonb_build_object('settings',rs.settings,'logo_url',rs.logo_url)
        from public.restaurant_receipt_settings rs where rs.restaurant_id=p_restaurant_id
      ),'{}'::jsonb) into v_master;
    when 'food_costing' then
      v_master := jsonb_build_object('status','not_configured');
    else
      raise exception 'Unsupported settings group' using errcode='22023';
$new$;

  IF position(v_old IN v_def) = 0 THEN
    RAISE EXCEPTION 'Could not locate the expected branch settings configuration case';
  END IF;

  v_def := replace(v_def, v_old, v_new);
  EXECUTE v_def;
END;
$patch$;

COMMIT;
