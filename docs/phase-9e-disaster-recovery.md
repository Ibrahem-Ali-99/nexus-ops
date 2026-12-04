# Phase 9E — Disaster recovery (greenfield)

Extends prior backup verification to the Phase 9B/9C/9D greenfield release without touching operational volumes.

## Reproducible runner

```powershell
py -3 scripts/run_phase_9e_disaster_recovery.py
```

Also see operational drill: `py -3 scripts/release-backup.py drill` (operational project; not used for this greenfield evidence).

Artifacts: `eval/results/phase-9e-disaster-recovery.json`, `-junit.xml`, `-report.html`.

## Procedure executed

1. Capture operational baseline (read-only).
2. `pg_dump -Fc` from `nexus-ops-9b-greenfield` postgres only.
3. Create disposable volume `nexus-ops-dr-9e-*-pg` and disposable container (512 MiB memory cap, internal).
4. `pg_restore` into disposable Postgres 18.
5. Verify `nexus_ops` schema table count and migrations.
6. Confirm restore mounts are neither operational nor greenfield volumes.
7. Remove disposable container/volume.
8. Capture operational baseline after.

## Measured results (this run)

| Measure | Value |
| --- | --- |
| Overall runner duration | 8.91 s |
| Restore integrity step | 3.06 s |
| Path | greenfield `pg_dump` → disposable postgres volume |
| RTO/RPO guarantees | **none claimed** — measured durations only |
| Encryption key | Source `.env.9b-greenfield` key retained; DR uses disposable DB password |

## Limitations (explicit)

- EspoCRM SQL/files restore not repeated in this lightweight runner.
- Post-restore native n8n workflow execution against disposable-only DB not wired (would require full disposable stack and more free RAM).
- Dashboard availability was verified on greenfield separately, not against the disposable-only database.

Full-stack CRM+dashboard restore remains gated at ≥ 3.0 GiB free RAM (`DR_FULL_RESTORE_MIN_FREE_GIB`).