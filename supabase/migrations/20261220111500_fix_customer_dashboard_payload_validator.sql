-- Correct the empty-object guard in the Customer Dashboard payload validator.
DO $migration$
DECLARE
  v_def text;
  v_old text := 'jsonb_object_length(p_payload)=0';
  v_new text := 'p_payload=''{}''::jsonb';
BEGIN
  v_def := pg_get_functiondef('private.edmel_validate_branch_setting_payload(text,jsonb)'::regprocedure);
  IF position(v_old in v_def)=0 THEN
    RAISE EXCEPTION 'Expected Customer Dashboard payload guard was not found';
  END IF;
  EXECUTE replace(v_def,v_old,v_new);
END
$migration$;