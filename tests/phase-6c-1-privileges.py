"""Run via the dashboard container's standard input."""

import psycopg

from server import action_connection, connect


with action_connection() as connection:
    assert connection.execute("select current_user as role").fetchone()["role"] == "nexus_dashboard_action"
    result = connection.execute(
        "select nexus_action.capabilities('ticket', 42) as capability"
    ).fetchone()["capability"]
    assert result == {"actions": [], "reason": "unauthorized"}

for factory, query in (
    (action_connection, "select body from nexus_ops.incoming_emails limit 0"),
    (action_connection, "select data from public.credentials_entity limit 0"),
    (action_connection, "select note from nexus_action.audit limit 0"),
    (action_connection, "delete from nexus_action.scope where false"),
    (action_connection, "update nexus_ops.support_tickets set ticket_status = ticket_status where false"),
    (action_connection, "select nexus_action.prepare_recovery(15,'forbidden')"),
    (action_connection, "select nexus_action.finish_recovery(15,'forbidden')"),
    (connect, "select nexus_action.capabilities('ticket',42)"),
    (connect, "select nexus_action.submit('ticket',42,'close',null,null,'')"),
):
    try:
        with factory() as connection:
            connection.execute(query)
    except psycopg.errors.InsufficientPrivilege:
        continue
    raise AssertionError("A dashboard role unexpectedly passed a privilege boundary")

with connect() as connection:
    columns = connection.execute("select * from nexus_reporting.operator_events limit 0")
    assert "note" not in {item.name for item in columns.description}
    assert "note_present" in {item.name for item in columns.description}

print("Separate action and reporting credentials, RPC grants, private tables and redacted audit verified.")
