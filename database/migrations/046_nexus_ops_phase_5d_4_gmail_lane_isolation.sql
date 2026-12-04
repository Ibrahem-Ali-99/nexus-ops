\set ON_ERROR_STOP on

BEGIN;

-- Literal dots expressed as character classes work with standard-conforming
-- SQL strings and preserve the original synthetic and cutoff rules.
CREATE OR REPLACE FUNCTION nexus_ops.phase5d_email_lane(p_email bigint)
RETURNS text LANGUAGE sql STABLE SET search_path=nexus_ops,pg_catalog AS $$
  SELECT CASE
    WHEN e.source='phase5d1-synthetic' AND e.message_id LIKE 'phase5d1-%' AND lower(e.sender) LIKE '%.test' THEN 'synthetic'
    WHEN e.source='gmail' AND lower(e.sender) !~ '[.](test|invalid|example|localhost)$'
      AND lower(e.sender) !~ '@example[.](com|org|net)$' THEN 'live'
  END
  FROM incoming_emails e CROSS JOIN phase5d_orchestration_policy p
  WHERE e.email_id=p_email AND e.email_id>p.email_floor;
$$;

COMMIT;
