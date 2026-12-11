# TASKS.md — Granular Engineering Checklist

## Phase 1: Backend & Database
- [x] Create `docker-compose.yml` with `postgis/postgis` + `pgvector` (or `pgvector/pgvector:pg16` with PostGIS installed) and FastAPI service.
- [x] Write `db/init.sql` creating `evidence_items`, `face_embeddings`, `social_pivot_jobs`, and `seen_media_hashes`.
- [x] Implement `app/utils/sanitizer.py` to replace `-nan`, `NaN`, and `Infinity` with `null` in Mirage JSON strings.
- [x] Define Pydantic models in `app/schemas/mirage.py` validating normalized `0–1000` bboxes, polygons, OCR, and relations.
- [x] Implement `POST /api/v1/uploads/presign` using `boto3` S3 client configured for Cloudflare R2.
- [x] Implement `POST /api/v1/evidence` with SHA-256 idempotency check and `JSONB` insert.
- [x] Write unit tests for NaN sanitization and duplicate SHA-256 handling.

## Phase 2: Mobile Edge App
- [x] Initialize Flutter/Kotlin project and configure camera + gallery permissions.
- [ ] Bundle/download `mirage.cact` (22 MB) and verify offline CPU inference on a test image.
- [x] Build `<Canvas>` renderer for Mirage bounding boxes and segmentation mask polygons.
- [x] Implement on-device Gaussian blur redaction using Mirage's face/plate masks.
- [x] Implement on-device face ROI cropping (padded 15% around detected face bbox) saved as JPEG.
- [x] Create local SQLite schema (`pending_uploads`) and `WorkManager` background sync worker.
- [x] Connect mobile sync worker to `/api/v1/uploads/presign` and `/api/v1/evidence`.

## Phase 3: Face Recognition Worker
- [x] Add `insightface` and `onnxruntime` (CPU) to backend `requirements.txt`.
- [x] Load InsightFace model once during FastAPI `lifespan` startup (avoid per-request loading).
- [x] Implement background worker to fetch R2 face crops, compute 512-D embeddings, and insert into `face_embeddings`.
- [x] Implement `POST /api/v1/faces/search` using `pgvector` `<=>` cosine distance operator.
- [x] Benchmark CPU inference time per face crop and log metrics.

## Phase 4: Geo & Metadata-First Social Funnel
- [ ] Implement `app/services/geo_enricher.py` querying Nominatim/Overpass API with response caching.
- [ ] Implement `app/services/pivot_generator.py` combining EXIF GPS, `DateTimeOriginal`, and Mirage OCR into structured search pivots.
- [ ] Implement `imagehash` (`pHash`) deduplication check against `seen_media_hashes`.
- [ ] Wire `SocialMediaWorker` to ingest targeted metadata results, filter duplicates, and pass surviving thumbnails to InsightFace.

## Phase 5: OpSec & Zero-Cost Deployment
- [ ] Set `CACTUS_TELEMETRY=0` and `DO_NOT_TRACK=1` in `.env` and `Dockerfile`.
- [ ] Add R2 lifecycle rule to auto-expire temporary face crops after 30 days (configurable).
- [ ] Test full airplane-mode capture -> reconnect -> R2 upload -> `pgvector` match pipeline.
