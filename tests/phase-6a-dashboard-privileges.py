"""Run via the dashboard container's standard input from the repository root."""

import psycopg

from server import connect


with connect() as connection:
    assert connection.execute("SHOW transaction_read_only").fetchone()["transaction_read_only"] == "on"
    for view in ("facts", "support_deadlines"):
        assert connection.execute(
            "SELECT has_table_privilege(current_user, %s, 'SELECT') AS allowed",
            (f"nexus_reporting.{view}",),
        ).fetchone()["allowed"]
        assert not connection.execute(
            "SELECT has_table_privilege(current_user, %s, 'INSERT,UPDATE,DELETE') AS allowed",
            (f"nexus_reporting.{view}",),
        ).fetchone()["allowed"]
    connection.execute("SELECT record_id FROM nexus_reporting.facts LIMIT 1")
    connection.execute("SELECT record_id FROM nexus_reporting.support_deadlines LIMIT 1")

for query in (
    "SELECT sender, body FROM nexus_ops.incoming_emails LIMIT 0",
    "SELECT payload FROM nexus_ops.notification_outbox LIMIT 0",
    "SELECT data FROM public.credentials_entity LIMIT 0",
    "UPDATE nexus_ops.incoming_emails SET body = body WHERE false",
):
    try:
        with connect() as connection:
            connection.execute("SET TRANSACTION READ WRITE")
            connection.execute(query)
    except psycopg.errors.InsufficientPrivilege:
        pass
    else:
        raise AssertionError("Dashboard role has an unexpected base-table privilege.")

print("The dedicated role read both approved views. Base-table access and writes were denied.")
