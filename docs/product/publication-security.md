# Publication security

Public publication requires an audited sanitized snapshot, copyright/third-party notices and explicit owner approval. Do not publish the private engineering Git history.

## Resolved for future public packaging (working-tree copies)

Sanitized equivalents of the six tracked files that contained personal mailbox identifiers are prepared under `release/sanitized-exports/` (see `MANIFEST.json`).

| Original (preserved) | Sanitized copy |
| --- | --- |
| `docs/phase-5-completion.md` | `release/sanitized-exports/docs/phase-5-completion.public.md` |
| Five workflow export/backup JSON files listed in the manifest | Matching paths under `release/sanitized-exports/workflows/` |

**Important:** originals used by the operational repository are unchanged. Sanitized copies must not be imported into the running installation as a silent replacement. **Git history still contains the original values** until a clean public release repository is created from an audited snapshot.

## Static audit status

- Regenerated scan: `docs/product/publication-security-audit.json` (via `scripts/audit-phase-8a-publication.py`, path updated)
- Configured-secret reachable-blob scan: `scripts/audit-git-secrets.py` (no runtime) previously reported zero hits; re-run before any publish
- `.env`, `.dashboard-local/`, `.release-backups/`, `*.local.env` are gitignored

## Recommended public release approach

Prefer a **clean public repository** assembled from an audited release snapshot (application, migrations, workflows sanitized exports, product docs, tests, eval methodology) rather than publishing the full development history of this private engineering repository.

Build the standalone snapshot with:

```powershell
py -3 scripts/package-public-release.py
py -3 scripts/verify-public-release.py D:\nexus-ops-release
```

Do not create or publish that repository until explicitly approved.

## Checklist before any public visibility

- [ ] Use sanitized workflow/doc copies in the public snapshot
- [ ] Exclude `.env`, backups, dashboard local secrets, integration env files
- [ ] Re-run publication and secret audits on the snapshot
- [ ] Confirm no personal mailbox identifiers remain in the snapshot tree
- [ ] Confirm README and docs use product and engineering terminology only
- [ ] Explicit written approval to publish
