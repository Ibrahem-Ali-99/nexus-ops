# Third-party notices

NEXUS OPS depends on third-party software. This project does **not** claim ownership of
those components. Operators must review and comply with each upstream license when they
pull, build or run the stack.

## Container images and platforms (pulled at install/runtime)

| Component | Typical upstream | Notes |
| --- | --- | --- |
| n8n | n8n GmbH | Image `docker.n8n.io/n8nio/n8n` referenced by `Dockerfile.n8n`. Subject to n8n’s then-current license terms (including the Sustainable Use License for Community Edition). Building the OCR-extended image creates an operator-local derivative of that image. |
| PostgreSQL | PostgreSQL Global Development Group | Official PostgreSQL image via Compose. |
| Ollama | Ollama project | Official Ollama image via Compose; model weights have separate upstream terms. |
| EspoCRM | EspoCRM Ltd | Base image referenced by `Dockerfile.espocrm`. EspoCRM is distributed under AGPL-3.0; operators who modify and provide network access must meet AGPL obligations. |
| MariaDB | MariaDB Foundation / contributors | CRM profile database image via Compose. |
| Alpine / Debian packages | respective maintainers | Used in Docker build stages (for example Tesseract OCR and Poppler utilities). |

Exact SPDX identifiers and terms are defined by the upstream projects at the versions pinned in Compose/Dockerfiles.

## Dashboard application dependencies

Python packages are declared in `dashboard/requirements.txt` (including FastAPI, Uvicorn,
Starlette, Pydantic and Psycopg). JavaScript packages are declared in
`dashboard/package.json` / `package-lock.json` (including React, React DOM, Lucide,
TypeScript and Vite).

Those packages are primarily MIT/BSD/Apache-family licenses. Install them from the
declared lockfiles/requirements and retain their upstream license files in your deployment
environment. This repository publishes dependency manifests, not vendored `node_modules`
or virtualenv trees.

## Custom n8n nodes

Files under `custom-nodes/` are original NEXUS OPS code written against n8n’s extension
interfaces. Runtime still requires a separately obtained n8n installation/image under
n8n’s license terms.

## Trademarks

Product names such as n8n, Ollama, PostgreSQL, EspoCRM, React, FastAPI and Docker are
trademarks of their respective owners. Use of those names is for identification only.
