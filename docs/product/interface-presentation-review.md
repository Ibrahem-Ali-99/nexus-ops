# Interface presentation review

Presentation-only dashboard copy corrections.

## Implemented corrections

| Location | Updated wording |
| --- | --- |
| `dashboard/src/monitoring.tsx` | “Configurable monitoring policy. Samples are recorded by the internal monitoring workflow.” |
| `dashboard/src/main.tsx` | “Live origin contains controlled operational records captured under the closed live gate.” |
| `dashboard/src/main.tsx` | “All origins include live, synthetic, historical, and unattributed records.” |
| `dashboard/src/workspace.tsx` | “Check the origin column to distinguish operational records from synthetic validation records.” |

Source updated in the private repository. Dashboard-only image rebuild/recreate deployed under owner approval (see `release/DASHBOARD-DEPLOYMENT-REPORT.md`).

## Retain as safety indicators

Origin filters and provenance labels (`synthetic`, `historical`, `live`, `unattributed`) remain legitimate operational metadata.
