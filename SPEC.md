# SPEC.md — Mirage OSINT ($0-Cost Edition)

## 1. Objective
Build an offline-capable Mobile Visual OSINT app and lightweight Server-Side API that extracts structured visual intelligence on-device using **Mirage (22 MB)**, redacts sensitive bystanders locally, matches cropped faces via **InsightFace + `pgvector`**, and narrows social media OSINT searches using a **Metadata-First Funnel**—all operating within a **$0/month** infrastructure budget.

## 2. Core Functional Requirements

### 2.1 Mobile Edge (Offline-First)
- **Media Ingestion:** Capture photos via camera or import from gallery.
- **On-Device Inference (Mirage):** Run `mirage.cact` locally on mobile CPU to extract:
  - Scene description
  - Objects & bounding boxes (`0–1000` normalized coordinates)
  - Segmentation masks (`polygons`)
  - OCR text regions
  - Spatial relations
- **Face Detection & Cropping:** Use Mirage's detected `person`/`face` bounding boxes to crop face Regions of Interest (ROIs) locally.
- **On-Device Redaction:** Apply Gaussian blur or solid masks over detected bystander faces and sensitive license plates using Mirage's polygon masks before uploading the main evidence image.
- **Local Persistence & Sync Queue:** Store raw JSON clues, EXIF metadata, SHA-256 image hashes, and pending upload jobs in local **SQLite** (`WorkManager` background sync with exponential backoff).

### 2.2 Cloud API & Workers ($0-Cost Backend)
- **Pre-Signed Direct Uploads:** FastAPI issues short-lived pre-signed URLs for **Cloudflare R2** so binary images and face crops bypass the API server.
- **Mirage JSON Sanitization:** Automatically sanitize `-nan`, `NaN`, and `Infinity` confidence scores to `null` before Pydantic validation and PostgreSQL `JSONB` insertion.
- **EXIF & Metadata Extraction:** Run `exiftool -j` on uploaded metadata or original crops when permitted, stripping personal investigator device EXIF on export.
- **Face Recognition Worker:** Run **InsightFace / ArcFace (ONNX Runtime CPU)** on uploaded face crops to generate **512-dimensional embeddings** and query `pgvector` via cosine similarity.
- **Metadata-First Social Media OSINT Funnel:**
  - Never brute-force scrape entire social media feeds or profiles.
  - Extract **Spatial Pivots** (EXIF GPS or Mirage landmarks/OCR -> Overpass/Nominatim venue names), **Temporal Pivots** (`DateTimeOriginal` ± 24–72h), and **Entity/Text Pivots** (Mirage OCR strings).
  - Query platform-level metadata (location tags, timestamps, hashtags) first, deduplicate candidate thumbnails via `pHash`, and run InsightFace **only** on the top 10–100 surviving candidates.

## 3. Non-Functional & OpSec Requirements
- **Zero-Cost Guardrail:** Must run entirely on local Docker Compose or $0 free-tier cloud services (Supabase/Neon Free, Cloudflare R2 Free, CPU-only inference).
- **Telemetry Disabled:** Set `CACTUS_TELEMETRY=0` and `DO_NOT_TRACK=1` in all environments.
- **Idempotency:** Use SHA-256 file hashes to prevent duplicate evidence records during flaky mobile syncs.
- **No Raw Unredacted Uploads by Default:** Main scene images uploaded to cloud storage must be redacted on-device unless explicitly overridden by the investigator.

## 4. Acceptance Criteria
1. Mobile app processes an image completely offline in airplane mode and queues it in SQLite.
2. Reconnecting syncs the redacted image + face crops to R2 and JSON clues to FastAPI without duplicate rows.
3. FastAPI gracefully ingests Mirage JSON containing `-nan` scores without throwing HTTP 422/500 errors.
4. Face crops generate 512-D embeddings stored in `pgvector` and return top-K matches with cosine similarity scores.
5. `PivotGenerator` produces structured `{place_names, time_window, keywords}` queries from EXIF + Mirage JSON.
