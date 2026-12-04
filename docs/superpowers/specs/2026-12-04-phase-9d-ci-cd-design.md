# Phase 9D CI/CD Design

**Approved by:** User Phase 9D brief (2026-12-04)  
**Implementation plan companion:** `docs/superpowers/plans/2026-12-04-phase-9d-ci-cd.md`

## Decision

Ship GitHub Actions on free `ubuntu-latest` runners with three explicit tiers (A static/unit/build/security, B disposable Linux IQ without model pull, C reference-model acceptance deferred/manual). Reuse existing Python/Node verifiers. Disposable project `nexus-ops-9d-ci` is guard-allowlisted. Phase 9C 44/44 remains historical unless reproduced with `github_hosted` provenance.

## Non-goals

Business features; operational mutation; self-hosted personal runner; paid GPU; public push in this phase.
