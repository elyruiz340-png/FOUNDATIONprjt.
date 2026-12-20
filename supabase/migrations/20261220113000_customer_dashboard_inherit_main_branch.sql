-- Make Customer Ordering presentation settings inherit from the restaurant Main Branch.
DO $migration$
DECLARE
  v_def text;
  v_old text;
  v_new text;
BEGIN
  v_def := pg_get_functiondef('public.edmel_get_branch_setting_config(uuid,uuid,text)'::regprocedure);
  v_old := '    when ''customer_dashboard'' then' || E'\n' ||
    '      v_master := jsonb_build_object(''template_key'',''modern-bistro'',''accent_color'',''#238636'',''background_color'',''#f7f1e8'',''text_color'',''#2d2118'',''font_family'',''Inter'',''hero_subtitle'',''Scan • Order • Enjoy'',''hero_image_url'',null,''show_hero'',true);';
  v_new := '    when ''customer_dashboard'' then' || E'\n' ||
    '      v_master := jsonb_build_object(''template_key'',''modern-bistro'',''accent_color'',''#238636'',''background_color'',''#f7f1e8'',''text_color'',''#2d2118'',''font_family'',''Inter'',''hero_subtitle'',''Scan • Order • Enjoy'',''hero_image_url'',null,''show_hero'',true);' || E'\n' ||
    '      select coalesce((' || E'\n' ||
    '        select case when o.inheritance_mode=''independent'' then o.override_data' || E'\n' ||
    '          when o.inheritance_mode=''override'' then private.edmel_jsonb_deep_merge(v_master,o.override_data)' || E'\n' ||
    '          else v_master end' || E'\n' ||
    '        from public.restaurant_branches b' || E'\n' ||
    '        left join private.restaurant_branch_setting_overrides o' || E'\n' ||
    '          on o.restaurant_id=b.restaurant_id and o.branch_id=b.id and o.setting_group=''customer_dashboard''' || E'\n' ||
    '        where b.restaurant_id=p_restaurant_id and b.is_default=true and b.is_active=true and b.id<>p_branch_id' || E'\n' ||
    '      ),v_master) into v_master;';
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'Could not locate dashboard master configuration case'; END IF;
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
  v_master_mode text;
  v_master_override jsonb;
  v_main_branch_id uuid;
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

  SELECT b.id INTO v_main_branch_id
  FROM public.restaurant_branches b
  WHERE b.restaurant_id=p_restaurant_id AND b.is_default=true AND b.is_active=true
  LIMIT 1;

  IF v_main_branch_id IS NOT NULL AND v_main_branch_id<>p_branch_id THEN
    SELECT o.inheritance_mode,o.override_data
    INTO v_master_mode,v_master_override
    FROM private.restaurant_branch_setting_overrides o
    WHERE o.restaurant_id=p_restaurant_id
      AND o.branch_id=v_main_branch_id
      AND o.setting_group='customer_dashboard';

    IF v_master_mode='independent' THEN
      v_default:=coalesce(v_master_override,'{}'::jsonb);
    ELSIF v_master_mode='override' THEN
      v_default:=private.edmel_jsonb_deep_merge(v_default,coalesce(v_master_override,'{}'::jsonb));
    END IF;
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