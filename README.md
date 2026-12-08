# Mirage OSINT — Zero-Cost Mobile + API Blueprint

An offline-first, privacy-preserving Visual OSINT platform powered by **Cactus Compute Mirage (22 MB, 2-bit quantized)** on mobile devices, paired with a **$0/month FastAPI + InsightFace + PostgreSQL (`PostGIS` + `pgvector`)** backend and a **Metadata-First Social Media Funnel**.

## Zero-Cost Stack ($0/month)

| Layer | Technology | Cost Tier |
| :--- | :--- | :--- |
| **Mobile Edge** | Flutter / Kotlin + Cactus Mirage SDK (22 MB) + SQLite | $0 (100% on-device CPU) |
| **API & Workers** | Python FastAPI + InsightFace (ONNX CPU) + `exiftool` | $0 (Local Docker / Oracle Always Free / Render Free) |
| **Database** | PostgreSQL + `PostGIS` + `pgvector` | $0 (Local Docker or Supabase/Neon Free Tier - 500 MB) |
| **Object Storage** | Cloudflare R2 | $0 (10 GB storage, zero egress fees) |
| **Geo Enrichment** | OpenStreetMap Overpass API + Nominatim | $0 (Public API with local caching) |
| **Social OSINT** | Metadata-First Pivot Funnel (Targeted public lookups) | $0 (No bulk scraping proxies required) |

## Blueprint Files Included

- **`SPEC.md`** — Functional requirements, data contracts, OpSec rules, and acceptance criteria.
- **`ARCHITECTURE.md`** — System design, database schema (`JSONB`, `PostGIS`, `pgvector`), API endpoints, and metadata-first funnel.
- **`PLAN.md`** — 5-phase incremental build roadmap optimized for solo development.
- **`TASKS.md`** — Atomic, checkable engineering tasks for sprint/agent execution.
- **`AGENTS.md`** — Rules, guardrails, and verification checklists for AI coding agents.
