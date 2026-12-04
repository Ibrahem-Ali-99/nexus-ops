# Phase 7A.3 security remediation sign-off

Closed 2026-12-03 from `5fb413a505e64686acec86ddf6493586b893145b`. Phase 7A originally closed at `48451db36995ccc56794b0808a4bb6c7ccdeb8a1`. This document records the remaining security sign-off. It does not start Phase 7B.

**Localhost demonstration:** ready with the live gate closed, scheduled Gmail/Telegram/CRM/SLA/monitoring workflows unpublished, and loopback-only binds.

**Broader production:** not ready. Residual image advisories, loopback HTTP, unconfirmed OAuth scope URIs, preserved n8n encryption-key continuity, and remote backup/governance items remain.

No Gmail messages were retrieved. No Telegram messages were sent. OAuth was not reconnected. Images and ATLAS were not changed.

## Google-side consent (screenshot)

Operator evidence: Google Account → Third-party access for **NEXUS OPS**, granted **28 November**. Displayed permissions:

- View and search email messages
- View settings, including filters and labels

Send, modify, and delete permissions were **not** displayed.

This is **screenshot-based** evidence of the operator-visible Google grant. It is not a token `scope` string and not a Google Cloud OAuth client dump.

| Class | Status | Detail |
| --- | --- | --- |
| Screenshot phrases | recorded | Read/search mail and view settings/filters/labels. No send/modify/delete shown. Date 28 November. App name NEXUS OPS. |
| Mapped URI hypothesis | not confirmed | Those phrases commonly correspond to `gmail.readonly` plus `gmail.settings.basic` and/or `gmail.labels`. Mapping is interpretive. |
| Confirmed Google scope URIs | not available | n8n credential inventory and MCP `list_credentials` return n8n RBAC scopes (`credential:read`, …), not Google OAuth URIs. Encrypted `credentials_entity.data` for `2yEULJ1Uj29qXZyD` was not decrypted. Tokeninfo was not called. |
| Confirmed n8n adapter defaults | confirmed identifiers | Image `GmailOAuth2Api.credentials.js` still lists `gmail.labels`, `gmail.addons.current.action.compose`, `gmail.addons.current.message.action`, `gmail.modify`, `gmail.compose`. `gmail.readonly` is absent from that default list. Those are **requested-on-reconnect** defaults, not the live Google grant. |

Do not reconnect Gmail. Reconnecting with those defaults could request modify/compose even though the screenshot grant looks read-only.

## Test-label filtering

Native inactive `8Slynt5QWZyRplji` (Gmail Ingestion) matches the repository export:

- `active=false`, `activeVersionId` null
- `filters.labelIds` = `Label_8285720738234938675` (`NEXUS_OPS_TEST`)
- query `-label:NEXUS_OPS_HANDLED -in:spam -in:trash`
- `includeSpamTrash=false`, `includeDrafts=false`
- `downloadAttachments=false`

Normalize still requires `labelIds` to include `Label_8285720738234938675`. Selective retrieval still has **Require Exact NEXUS_OPS_TEST Label**. Parity 23/23.

## Provider credential exposure

| Credential | id | Encrypted bytes | Updated | Rotation |
| --- | --- | --- | --- | --- |
| NEXUS OPS Gmail OAuth2 | `2yEULJ1Uj29qXZyD` | 1304 | 2026-12-01 11:48:54Z | not rotated |
| NEXUS OPS Telegram Bot | `2zmwfUwK2OZkEcrX` | 128 | 2026-11-28 20:06:32Z | not rotated |
| NEXUS OPS EspoCRM API | `IMQ5Kjb4kXJ7l0Uo` | 108 | 2026-11-29 21:51:09Z | not rotated |
| NEXUS OPS PostgreSQL | `URw4V80fVWyr4y6e` | 192 | 2026-12-03 13:34:27Z | rotated in 7A.3 (application DB login) |

Git/runtime secret scans in 7A.1 reported zero matches. There is **no evidence** that Gmail, Telegram, or EspoCRM API secrets were copied out of the encrypted n8n store.

Residual: `N8N_ENCRYPTION_KEY` was preserved after the inherited-ACL `.env` finding. Anyone who copied that key **and** the PostgreSQL volume could decrypt the three provider credentials. That is continuity risk, not proof of theft. Provider rotation is **not** required for this localhost sign-off. It remains a production hygiene item if off-host copies cannot be ruled out.

## Vendor image applicability (no upgrade)

| Image | Advisory class | Localhost applicability | Production |
| --- | --- | --- | --- |
| n8n `2.49.8` Linux | `CVE-2026-137199` `cross-spawn` | **Not applicable** to this Compose runtime (Windows `cmd.exe` injection). Other high matches remain residual. | Rehearse `2.50.6` on a restore; do not take n8n v3 without the migration report. |
| postgres `18.7-alpine` | Go stdlib helper-binary match | Not a missing 18.7 app patch. Loopback: no host port. | Stay on 18.7 until an 18.8+ image exists. Do not jump to 19 here. |
| mariadb `11.8.10` | Go stdlib helper-binary match | No host port; internal CRM network only. | Stay on 11.8.10. |
| EspoCRM `10.0.11` OS-refreshed | `CVE-2026-6653` libxml2; linux-libc-dev no fix | XML parse is in-process; port is loopback. Debian 13 has no `libxml2` fix (`<no-dsa>`). | App `10.1.5` needs a restored CRM regression. Not done. |
| Ollama pinned digest | Go stdlib match | No host port. | Rehearse a patched GPU-compatible digest. |
| Dashboard Python 3.12 Trixie | 0 critical / 53 high monitor-class | Loopback `:5690`. | Monitor Debian; TLS still required off-loopback. |

Localhost demonstration may proceed with these residuals **accepted**, not absent. They still block broader production until patched compatible images or written acceptances exist per image.

## Runtime verification (2026-12-03)

| Check | Result |
| --- | --- |
| Services | `postgres`, `n8n`, `ollama`, `dashboard`, `espocrm`, `espocrm-daemon`, `espocrm-db` healthy. Binds `127.0.0.1:5679/5680/5690`. |
| Parity | 23/23 `parity`. |
| Invariants | `tests/phase-7a-invariants.sql` exit 0. Digest `f49fd8d30c701933364f1216e0725afe`, floors 163/334, gate closed, no live-eligible notices or leases. |
| Inactive scheduled/external | `8Slynt5QWZyRplji`, `ewD5oN27OCwcmPAv`, `Pk4eQueT4LwS4ce7`, `NxOpsPh5D1CrmJob`, `NxOpsPh5C2SlaMon`, `NxOpsPh6C2Mon` all `active=false`. |
| Native evidence this continuation | Document **1997**, PostgreSQL **1998**, EspoCRM API read **1999**. |

## Residual risks

| ID | Localhost demo | Broader production |
| --- | --- | --- |
| R1 vendor images | Accepted residual with loopback and closed gate | Blocks until compatible patched images or signed acceptances |
| R2 Gmail grant | Screenshot shows read-only-style UI; ingestion unpublished | Blocks Gmail **activation** until Google scope URIs are confirmed and reconnect cannot request modify/compose |
| R3 provider tokens | No theft evidence; do not rotate now | Rotate Gmail/Telegram/EspoCRM API if old `.env`+DB copies may exist; encryption key was not rotated |
| M1 HTTP sessions | Single operator on loopback | Blocks any non-loopback or multi-user use (no TLS) |
| Backup custody | Local drill done | Remote custody and cross-system recovery still required before wider exposure |

## Phase 7B

Stopped. Do not open the live gate, publish Gmail or Telegram, retrieve mailbox messages, or change ATLAS.
