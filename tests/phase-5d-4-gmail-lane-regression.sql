\set ON_ERROR_STOP on

BEGIN;

DO $$
DECLARE
  sample record;
  mail record;
BEGIN
  UPDATE nexus_ops.phase5d_orchestration_policy SET live_enabled=true;
  FOR sample IN SELECT * FROM (VALUES
    ('nexus.example.test', NULL::text),
    ('nexus.invalid', NULL),
    ('nexus.example', NULL),
    ('nexus.localhost', NULL),
    ('example.com', NULL),
    ('example.org', NULL),
    ('example.net', NULL),
    ('nexus-durable-demo.org', 'live')
  ) AS expected(domain, lane)
  LOOP
    SELECT * INTO STRICT mail FROM nexus_ops.persist_valid_email(
      'gmail', 'phase5d4-lane-' || txid_current() || '-' || sample.domain,
      'fixture@' || sample.domain, 'Phase 5D.4', 'Rollback-only fixture', CURRENT_TIMESTAMP, false);
    IF nexus_ops.phase5d_email_lane(mail.incoming_email_id) IS DISTINCT FROM sample.lane
       OR nexus_ops.phase5d_notification_live(mail.processing_event_id::text, '{}'::jsonb)
          IS DISTINCT FROM (sample.lane IS NOT NULL) THEN
      RAISE EXCEPTION 'Incorrect Gmail or notification lane for %', sample.domain;
    END IF;
  END LOOP;
  RAISE NOTICE 'Phase 5D.4 Gmail sender and notification isolation regression passed';
END;
$$;

ROLLBACK;
