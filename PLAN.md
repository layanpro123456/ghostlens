# PLAN.md — Incremental Implementation Roadmap ($0-Cost First)

## Phase 1: Local $0 Backend & Database Foundation (Days 1–3)
- Stand up local `docker-compose.yml` with **PostgreSQL (`pgvector/pgvector:pg16` + PostGIS)** and **FastAPI**.
- Apply SQL migrations (`evidence_items`, `face_embeddings`, `social_pivot_jobs`, `seen_media_hashes`).
- Build the Mirage JSON NaN-sanitizer middleware and Pydantic schemas.
- Wire Cloudflare R2 free-tier pre-signed URL generation (with local MinIO fallback for 100% offline dev).

## Phase 2: Mobile Edge App with Mirage & Redaction (Days 4–8)
- Scaffold Flutter (or Kotlin Android) app with Camera/Gallery picker.
- Integrate Cactus Compute Mirage (`mirage.cact`, 22 MB) for local CPU inference.
- Build interactive `<Canvas>` overlay for bounding boxes, OCR text, and polygon masks.
- Implement on-device face ROI cropping and bystander/plate blur redaction.
- Implement local SQLite storage + `WorkManager` offline sync queue with SHA-256 idempotency.

## Phase 3: Face Recognition Worker (Days 9–11)
- Add **InsightFace (`buffalo_l` / `buffalo_sc` ONNX CPU)** worker to FastAPI background tasks.
- Download face crops from R2, extract 512-D embeddings, and store in `pgvector`.
- Implement `/api/v1/faces/search` with cosine similarity threshold tuning (e.g., `distance < 0.45`).

## Phase 4: Geo-Enrichment & Metadata-First Social Funnel (Days 12–15)
- Build `GeoEnricher` using Overpass API + Nominatim with local caching to respect rate limits.
- Build `PivotGenerator` to synthesize `{place_names, time_window, keywords}` from EXIF + Mirage JSON.
- Build `SocialMediaWorker` with `pHash` deduplication so InsightFace only runs on pre-filtered candidates.

## Phase 5: Hardening & $0 Cloud Deployment (Days 16–18)
- Verify `CACTUS_TELEMETRY=0` and EXIF stripping on exports.
- Deploy PostgreSQL to Supabase/Neon Free Tier (or self-host on Oracle Always Free ARM VM / local Lubuntu server via Cloudflare Tunnel).
- Run end-to-end offline-to-online sync tests and benchmark CPU inference latency.
