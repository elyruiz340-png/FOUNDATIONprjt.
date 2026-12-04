-- Managers must have explicit per-group Branch Settings view permission.
-- Preserve the existing Orders-based read-only settings access for non-manager operational staff.
DO $patch$
DECLARE
  v_def text;
  v_old text;
  v_new text;
BEGIN
  v_def := pg_get_functiondef(
    'public.edmel_has_branch_setting_permission(uuid,uuid,text,text)'::regprocedure
  );
  v_old := 'if p_action=''view'' and public.edmel_has_branch_permission(p_branch_id,''orders'') then return true; end if;';
  v_new := 'if (v_role<>''staff'' or v_position<>''manager'') and p_action=''view'' and public.edmel_has_branch_permission(p_branch_id,''orders'') then return true; end if;';
  IF position(v_old in v_def)=0 THEN
    RAISE EXCEPTION 'Could not locate the expected Orders-based branch settings view fallback';
  END IF;
  v_def := replace(v_def,v_old,v_new);
  IF position(v_new in v_def)=0 THEN
    RAISE EXCEPTION 'Could not safely restrict the Manager branch settings view fallback';
  END IF;
  EXECUTE v_def;
END;
$patch$;
