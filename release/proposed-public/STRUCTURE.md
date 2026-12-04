# Proposed clean public release structure

This is a **proposal only**. No public repository is created or published by this milestone.

## Goal

Ship a credible product repository for engineers and business stakeholders without exposing private development history, personal identifiers or operational secrets.

## Recommended layout

```text
nexus-ops/                          # new public repo from audited snapshot
├── README.md                       # product landing page
├── LICENSE                         # add only when a license is chosen
├── compose.yaml
├── Dockerfile.n8n
├── Dockerfile.espocrm
├── .env.example
├── .gitignore
├── dashboard/                      # application UI/API
├── database/                       # init + migrations
├── workflows/                      # sanitized exports only
├── custom-nodes/
├── scripts/                        # operational helpers (no private incident tooling required)
├── tests/
├── eval/                           # methodology, datasets, committed summaries (synthetic)
├── docs/
│   ├── README.md                   # task-oriented navigation
│   ├── architecture.md
│   ├── deployment-guide.md
│   ├── configuration-reference.md
│   ├── operator-manual.md
│   ├── troubleshooting-guide.md
│   ├── security-deployment-checklist.md
│   ├── evaluation.md
│   ├── product/                    # overview + media
│   └── engineering/                # selected reference only (optional subset)
└── release/
    └── phase-7c-release-manifest.json
```

## Include

- Application source, migrations, Compose/Dockerfiles
- Sanitized workflow exports from `release/sanitized-exports/workflows/`
- Product documentation and diagrams
- Automated tests and evaluation methodology/results that are synthetic and non-secret
- Release manifest without secrets

## Exclude or archive privately

- Full Git history of the private engineering repository (prefer fresh root commit)
- `.env`, `.dashboard-local/`, `.release-backups/`, `*.local.env`
- Unsanitized workflow exports containing personal mailbox metadata
- Incident working notes that disclose private mailboxes or host-specific secrets
- Internal agent transcripts and local IDE state
- ATLAS or unrelated sibling systems

## Optional private archive

Keep the current repository (or a private mirror) as the engineering archive containing phase reports, incident evidence and unsanitized historical exports.

## Publication gate

1. Assemble snapshot from this structure  
2. Run secret + publication audits on the snapshot tree  
3. Explicit approval  
4. Create public repository / push  

None of steps 3–4 are authorized by this milestone.
