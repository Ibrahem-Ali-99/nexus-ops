# Phase 5B.1 — Self-Hosted EspoCRM Infrastructure

Status: deployed and verified locally on 2026-11-29. This phase installs infrastructure only. NEXUS OPS CRM synchronization, Gmail retrieval, outbound email, Telegram delivery and scheduled workflow activation remain disabled.

## Selected release and topology

The upstream EspoCRM project lists 10.0.11 as the current stable release and documents MariaDB 10.6+ as supported. The deployment pins:

- espocrm:10.0.11
- mariadb:11.8.10

The official Docker installation pattern uses separate web, database and daemon services with persistent data volumes and health checks. See the [official Docker installation guide](https://docs.espocrm.com/administration/docker/installation/), [server requirements](https://docs.espocrm.com/administration/server-configuration/) and [EspoCRM 10.0.11 release](https://github.com/espocrm/espocrm/releases/tag/10.0.11).

The services are behind the optional Compose profile crm:

    docker compose --profile crm up -d

The normal NEXUS OPS startup does not start CRM:

    docker compose up -d

CRM URL: [http://localhost:5680](http://localhost:5680)

Only the web container publishes a port, bound to 127.0.0.1. MariaDB has no host port. The web container uses the CRM internal network for database access and a separate frontend bridge solely for the localhost port publication. The database is attached only to the internal network. n8n is not attached to either CRM network; a future integration can use Docker Desktop's host gateway without changing the existing NEXUS OPS network.

Persistent volumes:

- nexus-ops-espocrm-db-data
- nexus-ops-espocrm-data
- nexus-ops-espocrm-custom
- nexus-ops-espocrm-custom-client

No existing NEXUS OPS volume, network or service definition was replaced.

## Secrets and first administrator access

.env.example now includes the CRM variables. scripts/init-secrets.ps1 and scripts/init-secrets.sh generate CRM secrets for new checkouts. For an existing checkout, run:

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\init-espocrm-secrets.ps1

The generated database root password, database password and administrator password are stored only in the ignored local .env. They were not printed or committed.

Open http://localhost:5680, sign in as the value of ESPOCRM_ADMIN_USERNAME (default admin), and retrieve the generated ESPOCRM_ADMIN_PASSWORD locally from the protected .env or a password manager. Do not paste it into chat, source control or logs. Change it immediately in the EspoCRM user profile. EspoCRM applies the initial administrator and database credentials only when the named volumes are empty; changing .env later does not reset an existing installation.

## Security configuration

- No SMTP, IMAP, OAuth provider, webhook, paid extension or external CRM account is configured.
- ESPOCRM_CONFIG_EMAIL_FORCE_USE_EXTERNAL_CLIENT=true prevents CRM SMTP from being selected for composed mail.
- No email credentials are present in Compose.
- The CRM is localhost-only; no public reverse proxy or public DNS endpoint exists.
- Database access uses a dedicated MariaDB database/user and private container networking.
- NEXUS OPS will use the official REST API, never direct CRM database writes.

Before Phase 5B synchronization, create a dedicated API user manually:

1. Log in as the administrator.
2. Go to Administration → Roles → Create.
3. Create a role named NEXUS OPS Integration.
4. For Account, Contact, Lead and Task scopes grant only:
   - Read: all (required to find existing records for idempotent upsert).
   - Create: yes.
   - Edit: all (required to update records found by correlation key).
   - Delete: no.
   - Stream: no.
5. Leave Admin, Users, Roles, Teams, Group Email Account, Personal Email Account, External Accounts, OAuth, Webhooks, Export, Mass Update, Portal and other scopes at no.
6. Go to Administration → API Users → Create.
7. Create an API user such as nexus_ops_sync, assign only the new role, use API Key authentication, and keep the generated key in a password manager.

EspoCRM documents API users as role-scoped identities and recommends a separate API user with specific permissions. See the [API overview](https://docs.espocrm.com/development/api/), [API tutorial](https://docs.espocrm.com/development/api-tutorial/) and [role management guide](https://docs.espocrm.com/administration/roles-management/).

When synchronization is explicitly authorized in a later phase, configure an n8n HTTP Header Auth credential:

- Base URL from n8n: http://host.docker.internal:5680/api/v1
- Header name: X-Api-Key
- Header value: the API key generated for nexus_ops_sync

Store the key only in n8n's encrypted credential store. Do not create this credential or enable synchronization in Phase 5B.1.

## Verification evidence

Completed:

- Base Compose and crm profile configurations rendered successfully.
- Port 5680 was free before deployment.
- Pinned images pulled successfully after one transient Docker Hub TLS timeout.
- espocrm, espocrm-db and espocrm-daemon reported healthy.
- http://localhost:5680 returned HTTP 200.
- Host listener was 127.0.0.1:5680; docker port showed no MariaDB mapping.
- The CRM database schema contained 141 tables before and after a controlled MariaDB restart.
- The CRM web and daemon restarted successfully; the web endpoint continued returning HTTP 200.
- NEXUS OPS n8n, PostgreSQL and Ollama remained healthy.
- ATLAS uses separate containers/networks and its observed host ports (including 5678, 5434 and 8080/8443) did not conflict with NEXUS OPS 5679 or CRM 5680.

Measured idle resource impact:

| Container | CPU | RAM |
|---|---:|---:|
| EspoCRM web | 0.00% | 28.09 MiB |
| MariaDB | 0.01% | 119.6 MiB |
| EspoCRM daemon | 0.00% | 21.59 MiB |
| Total CRM runtime | ~0.01% | ~169.3 MiB |

Persistent CRM volume usage was approximately 200.8 MB for MariaDB, 3.056 MB for EspoCRM data, 60 bytes for custom and 5 bytes for client custom. Image-layer storage is separate from persistent CRM data.

## Operations and troubleshooting

    # Status and health
    docker compose --profile crm ps

    # Logs without exposing environment values
    docker compose --profile crm logs --tail=100 espocrm
    docker compose --profile crm logs --tail=100 espocrm-db
    docker compose --profile crm logs --tail=100 espocrm-daemon

    # Restart CRM only
    docker compose --profile crm restart espocrm-db
    docker compose --profile crm restart espocrm espocrm-daemon

Do not use docker compose down --volumes unless CRM data is intentionally being destroyed. If the administrator password is lost, use EspoCRM's supported password-recovery/admin procedure; deleting volumes is not an acceptable recovery shortcut.

## Remaining limitations

The web container has a normal bridge network because Docker Desktop did not publish ports correctly when it was attached only to an internal network. External integrations remain disabled by configuration and by the absence of credentials, but a future hardening phase may add host firewall or egress controls. No API user has been created and no n8n credential has been configured yet.
