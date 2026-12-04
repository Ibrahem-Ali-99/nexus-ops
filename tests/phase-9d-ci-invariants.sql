\set ON_ERROR_STOP on
BEGIN READ ONLY;
DO $$
DECLARE
  floor_email bigint;
  floor_crm bigint;
  live boolean;
  tip integer;
BEGIN
  SELECT email_floor, crm_floor, live_enabled
    INTO floor_email, floor_crm, live
    FROM nexus_ops.phase5d_orchestration_policy
    WHERE singleton;

  IF live THEN
    RAISE EXCEPTION 'CI live gate must be closed';
  END IF;

  IF floor_email IS DISTINCT FROM 0 OR floor_crm IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'CI floors expected 0/0, found %/%', floor_email, floor_crm;
  END IF;

  SELECT COALESCE(MAX(version), 0) INTO tip FROM nexus_ops.schema_migrations;
  IF tip < 59 THEN
    RAISE EXCEPTION 'Migration tip below 059: %', tip;
  END IF;

  IF to_regclass('public.workflow_entity') IS NOT NULL THEN
    IF EXISTS (
      SELECT 1 FROM public.workflow_entity
      WHERE id IN (
        '8Slynt5QWZyRplji','ewD5oN27OCwcmPAv','Pk4eQueT4LwS4ce7',
        'NxOpsPh5D1CrmJob','NxOpsPh5C2SlaMon','NxOpsPh6C1Rec',
        'NxOpsPh6C1Cb','NxOpsPh6C2Mon','NxOpsPh7ADoc'
      )
      AND (active OR "activeVersionId" IS NOT NULL)
    ) THEN
      RAISE EXCEPTION 'External/helper publishers must remain inactive on CI';
    END IF;
  END IF;

  IF EXISTS (
    SELECT 1 FROM nexus_ops.notification_outbox
    WHERE status IN ('pending','claimed')
      AND nexus_ops.phase5d_notification_live(event_id, payload)
  ) OR EXISTS (
    SELECT 1 FROM nexus_ops.notification_outbox WHERE lease_until IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Unexpected dispatch eligibility or lease on CI';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'nexus_ops_app') THEN
    RAISE EXCEPTION 'nexus_ops_app role missing';
  END IF;
END;
$$;
ROLLBACK;
