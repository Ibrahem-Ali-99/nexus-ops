# Phase 5D.4 Gmail attachment routing and sales recovery

December 1, 2026. The baseline was `9bf56257db91d3462a6a59ba51e36e6e4548838a`. Times below are in `Africa/Cairo`.

## Corrections

Gmail Ingestion execution 1838 failed at the attachment-first decision. Retrieval execution 1839 returned the two inline body parts of Gmail message `1a2315d45fdf3e6d`. The second child result pointed to an upstream item index the single normalized email did not have.

- The Gmail parent deduplicates original provider message IDs, runs retrieval once for each original, and groups the returned Phase 4E.4 envelopes by message ID and correlation prefix. It sorts the part results and emits one routing decision per original. The Intake handoff uses the decision data directly and joins its result back by message ID.
- A confirmed invoice remains on the invoice path. Attachment-free mail and mail with only unrelated attachments reach ordinary intake with the correct attachment flag. A missing or failed retrieval stays out of ordinary intake. A partial result with durable invoice work preserves the invoice correlation for audit. Invalid or foreign correlation fails the execution.
- Native regression exposed a second loss of correlation at the invoice approval return boundary. Gmail Attachment Intake now returns the existing approval response alongside the durable attachment outcome and its original Gmail identifiers. Selective retrieval records whether a skipped part was an attachment and checks the current provider message ID and exact test label on real metadata responses.
- The gate safeguard also detected three pending notices from reserved-domain test senders incorrectly marked live by the escaped-dot regex in 045. Migration 046 uses literal-dot character classes. Existing outbox rows 127–129 were preserved, with zero attempts and no live provenance after the fix. No permissions broadened and no cutoffs moved.

## Native regression

Manual-only harness `NxOpsPh5D4Reg` used the corrected parent graph and actual native retrieval, intake, invoice, reconciliation, and approval workflows. Gmail metadata and the PDF contents came from scoped fixtures. Gmail polling and Telegram delivery stayed inactive. Regression execution 1885 passed in 26.350 seconds with eight inputs, seven distinct original IDs, seven retrieval child executions, and seven decisions.

| Fixture | MIME results | Expected and observed routing |
| --- | --- | --- |
| Plain text | 1 skipped body part | Ordinary intake, attachment-free |
| Plain text and HTML | 2 skipped body parts | Ordinary intake once, attachment-free |
| Single PDF | 1 body part, 1 processed PDF | Invoice branch, invoice 102 |
| Multiple PDFs | 1 body part, 2 processed PDFs | Invoice branch once, invoices 103 and 104 |
| PDF and unrelated CSV | 1 body part, 1 PDF, 1 unrelated part | Invoice branch once, invoice 105 |
| Unrelated CSV | 1 body part, 1 unrelated part | Ordinary intake with attachment flag |
| Retrieval failure | 1 failure envelope | Retryable outcome, no Intake or invoice persistence |

The repeated plain-text input collapsed into its original decision. Replay execution 1918 returned the same Intake row 193 and the same invoice-path correlation row 196. The invoice attachment returned `replay_ignored`. Earlier runs 1859 and 1861 exposed a syntax error and the lost approval-return correlation. Their execution records and the four invoices produced by the latter run's synthetic fixtures remain in the audit trail.

The local routing tests and the rollback-only Phase 5D.1 orchestration and Phase 5D.4 Gmail lane tests passed. Migration checksums through version 045 matched; 046 was applied and tracked. The three workflow exports match native graphs, settings, and versions. Gmail Ingestion draft is `43ba0002-630f-463b-9567-880f975c2d6e`. The published Selective Retrieval callable is `c97a317c-f8ec-4c4d-ba9b-47ab2393522f` and the published Attachment Intake callable is `3d44c5a5-957f-42d1-8cea-e67b6879cf57`.

## Exact live recovery

The manual-only workflow `NxOpsPh5D4Rec` guarded the saved trigger envelope from execution 1838 by original provider message and thread IDs, approved sender and recipient, exact subject, and `NEXUS_OPS_TEST` label. It used the corrected Gmail graph after the trigger. It made one scoped Gmail metadata lookup for that ID, rechecked the label, recorded skip events 238 and 239, and entered published Email Intake once. The live gate was opened for this single manual recovery with all external and scheduled workflows inactive, then closed for independent CRM verification.

| Stage | Execution | Wall time |
| --- | --- | --- |
| Manual recovery | 1923 | 5,274 ms |
| Selective Gmail attachment retrieval | 1924 | 1,204 ms |
| Published Email Intake | 1925 | 4,019 ms |
| Email classification | 1926 | 1,077 ms |
| Business Router | 1927 | 2,864 ms |
| Sales Lead Processing | 1928 | 2,180 ms |
| Persisted CRM Orchestration | 1929 | 605 ms |
| Four CRM worker calls | 1930–1933 | 145, 117, 108, 107 ms |
| Authenticated CRM read-back | 1934 | 62 ms |

Original receipt was 13:28:34 and durable Intake recorded email 210 at 13:48:54.707. Classification was sales. Inquiry 50 qualified Mira Calder at Silverfen Systems for Analytics Pro, USD 18,000, 25 users, and a 45-day deployment timeline. Lead 67 and open follow-up task 38 were persisted. Intake and routing events are 627–630, with sales audit events 214–215. The live target completed at revision 215.

| EspoCRM entity | Provider ID | Correlation | Mapping / queue |
| --- | --- | --- | --- |
| Account | `6b0eb42a3c330ad5c` | `nexus-ops:organization:21` | 58 / 478 |
| Contact | `6b0eb42a5d32ea94d` | `nexus-ops:contact:81` | 59 / 475 |
| Lead | `6b0eb42a7cb9b948e` | `nexus-ops:sales-lead:67` | 60 / 477 |
| Task | `6b0eb42a9a5d0c0d7` | `nexus-ops:follow-up-task:38` | 61 / 482 |

All four queue rows succeeded on their first attempt. Execution 1934 returned HTTP 200 for all four detail reads and four correlation searches, each matching one record. The Contact links to the Account, the Lead carries Silverfen Systems, and the Task links to the Lead.

## Delivery and final state

Outbox 132 (`qualified_sales`, provenance `phase5d-sales:50`) was the sole pending item eligible under an open live gate. It carried the Lead ID and its recipient matched the authorized private-chat policy. Gmail remained inactive while the gate and Notification Dispatch were temporarily enabled. Native dispatch execution 1935 started at 13:51:01.737 and claimed exactly one row. The Telegram node took 452 ms and returned `ok: true` with message ID `14`. Its returned text contained the Lead ID. PostgreSQL recorded `sent` at 13:51:02.246797 with one attempt and no remaining lease. The whole dispatcher execution took 511 ms.

The live gate was then closed and the dispatcher unpublished. Gmail Ingestion, Telegram Polling, CRM Background Recovery, and SLA Monitoring are inactive. The Gmail cursor stayed at 13:28:34 with zero queued IDs and zero failed fetches. Telegram polling offset stayed at `253786975`. The email and CRM cutoffs stayed at 163 and 334. All 42 historical pending CRM rows retained checksum `f49fd8d30c701933364f1216e0725afe`; the earlier succeeded row retained `d90461f2b8b3c20cc70e28f122ff2ab0`. There are zero remaining live delivery candidates or unresolved leases. The final checks found one Intake row for the approved sales message and zero for the support demonstration. Executions 1838 and 1839 remain unchanged.
