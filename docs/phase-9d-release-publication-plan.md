# Phase 9D — Release Publication Plan

**Checkpoint:** Publication authorized and executed on 2026-12-04. Public `main` updated via forward commits (no force-push). GitHub-hosted CI Verify and Linux IQ succeeded; Class C reference-model acceptance remains deferred.

## Context

- Local repository has **no configured git remote** (private working tree).
- Public repository [Ibrahem-Ali-99/nexus-ops](https://github.com/Ibrahem-Ali-99/nexus-ops) is a curated snapshot, not a mirror of private history.
- Do **not** force-push, rewrite public history, or connect the private repo directly as `origin` for overwrite.

## Sanitized candidate

Build locally:

```powershell
py -3 scripts/package_phase_9d_release.py
```

Output: `release/phase-9d-candidate/` with `PHASE-9D-MANIFEST.json`  
Machine-readable: `eval/results/phase-9d-release-candidate.json`

Includes: CI workflows, Phase 9C acceptance assets, Phase 9D docs, greenfield/CI compose files, scripts, tests, sanitized bootstrap workflows.

Excludes: `.git`, `.env*`, dashboard runtime secrets, operational backups, `node_modules`, personal mailbox strings (scanned).

## Pre-publication review checklist

- [ ] `personal_mail_remaining_in_candidate` is empty
- [ ] `scripts/ci/run_security_checks.py` passes on the working tree
- [ ] No live API keys, Telegram bot tokens, or operator passwords
- [ ] COPYRIGHT / THIRD_PARTY_NOTICES preserved; no invented open-source license
- [ ] README badges point at intended public workflows; claims remain non-misleading
- [ ] Phase 9C 44/44 labeled historical unless GitHub reproduction exists
- [ ] Internal-only incident paths / personal host paths not required for public consumers

## Exact safe publication procedure (do not run until authorized)

1. **Owner confirms** authorization to update the public curated snapshot.
2. Build candidate: `py -3 scripts/package_phase_9d_release.py`
3. Re-scan candidate tree for secrets/PII.
4. Create a **fresh orphan working tree** or empty clone of the public repo (example):

```powershell
# Example pattern — adjust paths; do not force-push private history
git clone --depth 1 https://github.com/Ibrahem-Ali-99/nexus-ops.git D:\nexus-ops-public-update
cd D:\nexus-ops-public-update
# Prefer orphan update branch or agreed release branch — owner chooses
```

5. Replace tracked content with files from `release/phase-9d-candidate/` (or rsync/copy allowlisted tree).
6. `git add -A` and commit with a professional message describing CI + IQ packaging (no private SHA claims as public history continuity).
7. Push to the **public** remote only after owner approval:

```powershell
git push origin HEAD:main
```

8. Confirm GitHub Actions appear under the Actions tab; wait for `CI Verify` / `CI Linux IQ` to complete.
9. Only after green GitHub runs, treat badges as GitHub-hosted evidence.
10. Never `git push --force` to `main`/`master` on the public repo unless the owner explicitly orders a documented history reset.

## Forbidden actions

- Pushing the private repository history to the public remote
- Adding the personal PC as a self-hosted Actions runner for public workflows
- Purchasing GPU runners without a separate budget approval
- Exposing local greenfield ports publicly

## After publication (out of this checkpoint)

- Record GitHub run URLs in a follow-up note
- Optionally tag a public release version
- Keep private greenfield acceptance as the Class C reference until reproduced on suitable hardware
