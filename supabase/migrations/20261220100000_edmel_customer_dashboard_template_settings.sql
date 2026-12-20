-- Adds a branch-scoped, versioned Customer Ordering presentation configuration.
-- Existing ordering, QR, cart, checkout, and payment data paths are not changed.

ALTER TABLE private.restaurant_branch_setting_overrides
  DROP CONSTRAINT restaurant_branch_setting_overrides_setting_group_check,
  ADD CONSTRAINT restaurant_branch_setting_overrides_setting_group_check
  CHECK (setting_group = ANY (ARRAY[
    'business_profile','tax','service_charge','discounts_vouchers',
    'payment_methods','receipt_settings','printer_configuration','customer_dashboard'
  ]));

ALTER TABLE private.restaurant_branch_setting_policies
  DROP CONSTRAINT restaurant_branch_setting_policies_setting_group_check,
  ADD CONSTRAINT restaurant_branch_setting_policies_setting_group_check
  CHECK (setting_group = ANY (ARRAY[
    'business_profile','tax','service_charge','discounts_vouchers',
    'payment_methods','receipt_settings','printer_configuration','customer_dashboard'
  ]));

ALTER TABLE private.restaurant_branch_setting_requests
  DROP CONSTRAINT restaurant_branch_setting_requests_setting_group_check,
  ADD CONSTRAINT restaurant_branch_setting_requests_setting_group_check
  CHECK (setting_group = ANY (ARRAY[
    'business_profile','tax','service_charge','discounts_vouchers',
    'payment_methods','receipt_settings','printer_configuration','customer_dashboard'
  ]));

ALTER TABLE private.restaurant_branch_setting_revisions
  DROP CONSTRAINT restaurant_branch_setting_revisions_setting_group_check,
  ADD CONSTRAINT restaurant_branch_setting_revisions_setting_group_check
  CHECK (setting_group = ANY (ARRAY[
    'business_profile','tax','service_charge','discounts_vouchers',
    'payment_methods','receipt_settings','printer_configuration','customer_dashboard'
  ]));

DO $migration$
DECLARE
  v_def text;
  v_old text;
  v_new text;
BEGIN
  v_def := pg_get_functiondef('public.edmel_has_branch_setting_permission(uuid,uuid,text,text)'::regprocedure);
  v_old := 'p_setting_group not in (''business_profile'',''tax'',''service_charge'',''discounts_vouchers'',''payment_methods'',''receipt_settings'',''food_costing'')';
  v_new := 'p_setting_group not in (''business_profile'',''tax'',''service_charge'',''discounts_vouchers'',''payment_methods'',''receipt_settings'',''food_costing'',''customer_dashboard'')';
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'Could not locate branch settings permission allowlist'; END IF;
  EXECUTE replace(v_def,v_old,v_new);

  v_def := pg_get_functiondef('public.edmel_get_branch_setting_config(uuid,uuid,text)'::regprocedure);
  v_old := '    when ''food_costing'' then' || E'\n' || '      v_master := jsonb_build_object(''status'',''not_configured'');';
  v_new := '    when ''customer_dashboard'' then' || E'\n' ||
    '      v_master := jsonb_build_object(''template_key'',''modern-bistro'',''accent_color'',''#238636'',''background_color'',''#f7f1e8'',''text_color'',''#2d2118'',''font_family'',''Inter'',''hero_subtitle'',''Scan • Order • Enjoy'',''hero_image_url'',null,''show_hero'',true);' || E'\n' ||
    '    when ''food_costing'' then' || E'\n' || '      v_master := jsonb_build_object(''status'',''not_configured'');';
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'Could not locate settings read case insertion point'; END IF;
  EXECUTE replace(v_def,v_old,v_new);

  v_def := pg_get_functiondef('public.edmel_submit_branch_setting_request(uuid,uuid,text,text,jsonb,integer,text)'::regprocedure);
  v_old := '''business_profile'',''tax'',''service_charge'',''discounts_vouchers'',' ||
    E'\n' || '       ''payment_methods'',''receipt_settings'',''printer_configuration''';
  v_new := '''business_profile'',''tax'',''service_charge'',''discounts_vouchers'',' ||
    E'\n' || '       ''payment_methods'',''receipt_settings'',''printer_configuration'',''customer_dashboard''';
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'Could not locate branch settings request allowlist'; END IF;
  EXECUTE replace(v_def,v_old,v_new);

  v_def := pg_get_functiondef('private.edmel_apply_branch_setting_change(uuid,uuid,text,text,jsonb,integer,uuid,text)'::regprocedure);
  v_old := '''business_profile'',''tax'',''service_charge'',''discounts_vouchers'',' ||
    E'\n' || '       ''payment_methods'',''receipt_settings''';
  v_new := '''business_profile'',''tax'',''service_charge'',''discounts_vouchers'',' ||
    E'\n' || '       ''payment_methods'',''receipt_settings'',''customer_dashboard''';
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'Could not locate branch settings writer allowlist'; END IF;
  EXECUTE replace(v_def,v_old,v_new);

  v_def := pg_get_functiondef('private.edmel_validate_branch_setting_payload(text,jsonb)'::regprocedure);
  v_old := '    when ''printer_configuration'' then return false;';
  v_new := E'    when ''customer_dashboard'' then\n' ||
    E'      if exists(select 1 from jsonb_object_keys(p_payload) k where k not in (''template_key'',''accent_color'',''background_color'',''text_color'',''font_family'',''hero_subtitle'',''hero_image_url'',''show_hero'')) then return false; end if;\n' ||
    E'      if jsonb_object_length(p_payload)=0 then return false; end if;\n' ||
    E'      if p_payload ? ''template_key'' and (jsonb_typeof(p_payload->''template_key'')<>''string'' or p_payload->>''template_key'' not in (''modern-bistro'',''feast-grid'',''bistro-tabs'',''immersive-story'')) then return false; end if;\n' ||
    E'      if p_payload ? ''accent_color'' and (jsonb_typeof(p_payload->''accent_color'')<>''string'' or (p_payload->>''accent_color'') !~ ''^#[0-9A-Fa-f]{6}$'') then return false; end if;\n' ||
    E'      if p_payload ? ''background_color'' and (jsonb_typeof(p_payload->''background_color'')<>''string'' or (p_payload->>''background_color'') !~ ''^#[0-9A-Fa-f]{6}$'') then return false; end if;\n' ||
    E'      if p_payload ? ''text_color'' and (jsonb_typeof(p_payload->''text_color'')<>''string'' or (p_payload->>''text_color'') !~ ''^#[0-9A-Fa-f]{6}$'') then return false; end if;\n' ||
    E'      if p_payload ? ''font_family'' and (jsonb_typeof(p_payload->''font_family'')<>''string'' or p_payload->>''font_family'' not in (''Inter'',''Roboto'',''Poppins'',''Montserrat'',''Lato'',''Georgia'')) then return false; end if;\n' ||
    E'      if p_payload ? ''hero_subtitle'' and (jsonb_typeof(p_payload->''hero_subtitle'')<>''string'' or length(p_payload->>''hero_subtitle'')>120) then return false; end if;\n' ||
    E'      if p_payload ? ''hero_image_url'' and jsonb_typeof(p_payload->''hero_image_url'') not in (''string'',''null'') then return false; end if;\n' ||
    E'      if p_payload ? ''hero_image_url'' and jsonb_typeof(p_payload->''hero_image_url'')=''string'' and (length(p_payload->>''hero_image_url'')>2048 or (p_payload->>''hero_image_url'') !~* ''^https://[^[:space:]]+$'') then return false; end if;\n' ||
    E'      if p_payload ? ''show_hero'' and jsonb_typeof(p_payload->''show_hero'')<>''boolean'' then return false; end if;\n' ||
    E'      return true;\n' ||
    E'    when ''printer_configuration'' then return false;';
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'Could not locate payload validation insertion point'; END IF;
  EXECUTE replace(v_def,v_old,v_new);

  v_def := pg_get_functiondef('public.edmel_admin_save_manager_branch_permissions(uuid,uuid,uuid,jsonb)'::regprocedure);
  v_old := '''business_profile'',''tax'',''service_charge'',''discounts_vouchers'',' ||
    E'\n' || '          ''payment_methods'',''receipt_settings'',''food_costing''';
  v_new := '''business_profile'',''tax'',''service_charge'',''discounts_vouchers'',' ||
    E'\n' || '          ''payment_methods'',''receipt_settings'',''food_costing'',''customer_dashboard''';
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'Could not locate Admin permission-save allowlist'; END IF;
  EXECUTE replace(v_def,v_old,v_new);
END
$migration$;

CREATE OR REPLACE FUNCTION public.edmel_get_customer_ordering_template(
  p_restaurant_id uuid,
  p_branch_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_mode text := 'inherit';
  v_override jsonb := '{}'::jsonb;
  v_default jsonb := jsonb_build_object(
    'template_key','modern-bistro',
    'accent_color','#238636',
    'background_color','#f7f1e8',
    'text_color','#2d2118',
    'font_family','Inter',
    'hero_subtitle','Scan • Order • Enjoy',
    'hero_image_url',null,
    'show_hero',true
  );
  v_config jsonb;
BEGIN
  IF coalesce(auth.role(),'') <> 'service_role' THEN
    RAISE EXCEPTION 'Service role is required' USING ERRCODE='42501';
  END IF;
  IF p_restaurant_id IS NULL OR p_branch_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.restaurant_branches b
    WHERE b.id=p_branch_id AND b.restaurant_id=p_restaurant_id AND b.is_active=true
  ) THEN
    RAISE EXCEPTION 'Active restaurant branch context is required' USING ERRCODE='22023';
  END IF;

  SELECT o.inheritance_mode,o.override_data
  INTO v_mode,v_override
  FROM private.restaurant_branch_setting_overrides o
  WHERE o.restaurant_id=p_restaurant_id
    AND o.branch_id=p_branch_id
    AND o.setting_group='customer_dashboard';

  v_mode:=coalesce(v_mode,'inherit');
  v_override:=coalesce(v_override,'{}'::jsonb);
  v_config:=CASE
    WHEN v_mode='independent' THEN v_override
    WHEN v_mode='override' THEN private.edmel_jsonb_deep_merge(v_default,v_override)
    ELSE v_default
  END;

  RETURN jsonb_build_object('success',true,'config',v_config);
END;
$function$;

REVOKE ALL ON FUNCTION public.edmel_get_customer_ordering_template(uuid,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.edmel_get_customer_ordering_template(uuid,uuid) TO service_role;