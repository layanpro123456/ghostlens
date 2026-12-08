# AGENTS.md — AI Coding Agent Operating Rules

## 1. Project Context
You are building **Mirage OSINT ($0-Cost Edition)**, an offline-first Mobile Visual OSINT app + FastAPI backend. Always consult `SPEC.md`, `ARCHITECTURE.md`, and `TASKS.md` before writing code.

## 2. Strict Guardrails
- **Zero-Cost Constraint:** Never introduce paid third-party APIs, GPU-only dependencies, or paid proxy services. All backend inference (InsightFace, ExifTool) MUST run on standard CPU (`onnxruntime`, not `onnxruntime-gpu`).
- **Mirage JSON Quirks:** Always sanitize `-nan`, `NaN`, and `Infinity` before parsing Mirage JSON. Never assume confidence scores are valid floats.
- **No Serverless Cold Starts for AI:** Keep FastAPI + InsightFace in a persistent container (`lifespan` initialization). Do not refactor inference endpoints into AWS Lambda / Vercel Serverless functions.
- **Privacy & OpSec:**
  - Always set `CACTUS_TELEMETRY=0` in Dockerfiles and environment templates.
  - Never store raw image binaries in PostgreSQL—store only Cloudflare R2 keys.
  - Never brute-force scrape social media feeds; all social ingestion must go through `PivotGenerator` and `pHash` deduplication first.

## 3. Coding Standards
- **Backend:** Python 3.11+, FastAPI, Pydantic v2, async SQLAlchemy / `psycopg` with `pgvector`. Type-hint all functions.
- **Database:** Use parameterized queries only. All geospatial columns use `GEOGRAPHY(POINT, 4326)`.
- **Incremental Execution:** Complete one checkbox from `TASKS.md` at a time. Write or update a minimal test verifying the change before moving to the next task.
- **Verification:** Run `pytest` after backend changes and confirm `docker compose config` validates cleanly.
