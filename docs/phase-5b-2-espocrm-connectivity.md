# Phase 5B.2 — EspoCRM Authenticated Connectivity and Permission Verification

Date: 2026-11-30  
Repository base: `d1837ccb2d861de386e6fbdea8f51545f6c9bf16`

## Result

Native authenticated connectivity is verified through n8n. The manual-only verification workflow is saved in n8n as **NEXUS OPS | EspoCRM Connectivity Verification**, workflow ID `r2iM2NWLMujhHbFx`, and is inactive.

The final native execution was `1481`:

- started: `2026-11-29T22:07:54.187Z`
- stopped: `2026-11-29T22:07:54.646Z`
- status: `success`
- total wall-clock duration: approximately 459 ms
- run marker: `p5b2-mx2e4ac8`

The workflow uses only the existing encrypted `NEXUS OPS EspoCRM API` Header Auth credential. No API key value was read, printed, copied or stored in the repository.

## Network and URL contract

n8n is attached to the isolated Docker network `nexus-ops-espocrm-frontend` in addition to its normal NEXUS OPS network. EspoCRM is addressed by its Docker service alias:

- internal hostname: `espocrm`
- REST base URL: `http://espocrm/api/v1`
- exact n8n Allowed HTTP Request Domains entry: `espocrm`
- browser URL: `http://localhost:5680`

The EspoCRM database remains on `nexus-ops-espocrm-internal` only and has no host-published port. The CRM web port remains bound to localhost. A native connectivity probe from the n8n container returned HTTP 200 for `http://espocrm/`.

## Native workflow

The workflow is manual-only and remains inactive:

- n8n URL: `http://localhost:5679/workflow/r2iM2NWLMujhHbFx`
- native node count: 26
- repository SDK validation: valid, 26 nodes
- repository/native graph parity: verified by node count, node names, internal URLs, credential name, connections and inactive state
- no schedule trigger, Gmail access, Telegram access, SMTP action, payment action or external integration is present

All HTTP requests use native n8n HTTP Request nodes with `genericCredentialType=httpHeaderAuth`. The workflow sets `neverError=true` so denied permission checks are recorded as status results rather than stopping the test.

## Permission evidence

The authenticated `/App/user` response identified the API principal as `nexus_ops_api` and returned the configured ACL table. The relevant table values were:

`Account`, `Contact`, `Lead`, `Task`: create `yes`, read `own`, edit `own`, delete `no`, stream `no`.

The final run used explicit `assignedUserId` values from `body.user.id`, which fixed the initial own-record test failure.

| Check | HTTP result | Evidence |
|---|---:|---|
| Account create/read/update | 200 / 200 / 200 | record `6b0ca23a42985fe67`, created and assigned to `nexus_ops_api` |
| Account delete | 403 | `No delete access.` |
| Contact create/read/update | 200 / 200 / 200 | record `6b0ca23a58d98da70`, created and assigned to `nexus_ops_api` |
| Contact delete | 403 | `No delete access.` |
| Lead create/read/update | 200 / 200 / 200 | record `6b0ca23a6f5d2200d`, created and assigned to `nexus_ops_api` |
| Lead delete | 403 | `No delete access.` |
| Task create/read/update | 200 / 200 / 200 | record `6b0ca23a824f65595`, created and assigned to `nexus_ops_api` |
| Task delete | 403 | `No delete access.` |
| Role/admin read | 403 | `No read access.` |
| Email read | 403 | `No read access.` |
| User list | 200, total 0 | own-only user visibility; no administrative user list |
| Other-owner assignment attempt | 403 | `Assignment failure: assigned user or team not allowed.` |
| Other-owner read after rejected create | 404 | no record was created |

The four successful create responses reported both `createdById` and `assignedUserId` as the API user ID, and the subsequent own reads/updates returned the same record IDs.

The other-owner check is safely limited by the current role: `assignmentPermission=no` prevents this credential from creating a record assigned to the EspoCRM `system` user. Because no second non-administrator test principal or pre-seeded other-owner record was available, a direct read of an existing other-user-owned record could not be performed without broadening permissions or using administrator credentials. No such broadening was made.

## Measured native request times

Execution 1481 reported these n8n node execution times:

- Account: create 31 ms, read 18 ms, update 25 ms, delete 10 ms
- Contact: create 47 ms, read 17 ms, update 26 ms, delete 12 ms
- Lead: create 33 ms, read 15 ms, update 21 ms, delete 11 ms
- Task: create 26 ms, read 14 ms, update 19 ms, delete 11 ms
- Role 10 ms, Email 11 ms
- other-owner create 17 ms; rejected read probe 13 ms

The end-to-end manual execution took approximately 459 ms, including n8n orchestration and the sanitized report node.

## Defects found and corrected

1. The first harness version did not set `assignedUserId`. EspoCRM correctly returned 403 for own Account/Lead read and edit, and Task creation returned 400 because `assignedUser` is required. The workflow now resolves `/App/user` and explicitly assigns synthetic Account, Contact, Lead and Task records to the authenticated API user.
2. Contact creation initially failed because its related Account was unreadable under Own ACL. Explicit contact ownership and the owned Account link corrected this.
3. EspoCRM duplicate detection treated fixed synthetic person names as duplicates across reruns. Contact and Lead fixture names now include the per-run marker.
4. The initial `/Administration` probe was not a valid controller and returned 404. The verification now probes the real `/Role` administrative boundary and receives 403.

Synthetic records are intentionally preserved because Delete is denied; no destructive cleanup was attempted.

## Security and operational state

- API key was never exposed.
- No administrator credential was used.
- No direct EspoCRM database writes were used.
- No external email, payment, Telegram, Gmail or ATLAS action occurred.
- n8n, PostgreSQL, Ollama and EspoCRM services remained healthy.
- The verification workflow is inactive. Scheduled workflows were not activated or changed.

## Remaining limitation

Phase 5B.2 connectivity and configured-permission checks are verified. The only unexecuted assertion is a direct read of a record owned by a different non-admin user, because the current integration role cannot create or assign such a fixture and no safe pre-existing fixture is available. The exact blocking ACL is recorded above; the recommended next step is to seed one clearly marked record through a separate non-admin test principal, then run only the read probe. Do not broaden the integration role for production synchronization.

