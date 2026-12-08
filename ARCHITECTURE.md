# ARCHITECTURE.md — Mirage OSINT System Design

## 1. High-Level Topology (3-Tier Edge-to-Cloud)

```text
[SECTION 1: MOBILE EDGE]               [SECTION 2: CLOUD API & WORKERS]            [SECTION 3: DATA & ENRICHMENT]
+------------------------+             +---------------------------------+         +------------------------------+
| Camera & Gallery       |             | FastAPI Backend                 |         | PostgreSQL + PostGIS +       |
|          |             |             | (Auth, NaN Sanitizer, ExifTool) |-------->| pgvector                     |
|          v             |  JSON Clues +----------------+----------------+         | (JSONB, 512-D Vectors, Geo)  |
| Mirage 22MB On-Device  |  & Metadata                  |                          +------------------------------+
| (Objects, OCR, Masks)  |----------------------------->|
|          |             |                              | Dispatch Face Crops      +------------------------------+
|          v             |                              v                          | Overpass API / Nominatim     |
| On-Device Redaction &  |             +---------------------------------+         | (OpenStreetMap Geo Lookup)   |
| Face ROI Cropping      |             | Face Recognition Worker         |-------->+------------------------------+
|          |             |             | (InsightFace / ArcFace CPU)     |
|          v             |             +----------------+----------------+         +------------------------------+
| Local SQLite Queue     |                              ^                          | Social Media Sources         |
| (WorkManager Sync)     |                              | Extract Embeddings       | (Targeted Public Metadata)   |
+----------+-------------+             +----------------+----------------+         +--------------+---------------+
           |                           | Social Media OSINT Worker       |<-----------------------+
           | Pre-Signed Upload         | (Metadata-First Pivot Funnel)   |   Targeted Metadata & Candidate Media
           v                           +---------------------------------+
+------------------------------------------------------------------------+
| Cloudflare R2 (Free Tier: 10 GB, $0 Egress) — Redacted Images & Crops  |
+------------------------------------------------------------------------+
```

## 2. Database Schema (PostgreSQL + PostGIS + pgvector)

```sql
CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS vector;

-- Core Evidence Records
CREATE TABLE evidence_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sha256_hash CHAR(64) UNIQUE NOT NULL,
    r2_redacted_key TEXT NOT NULL,
    captured_at TIMESTAMPTZ,
    location GEOGRAPHY(POINT, 4326),
    mirage_payload JSONB NOT NULL,
    exif_metadata JSONB,
    search_vector TSVECTOR GENERATED ALWAYS AS (
        to_tsvector('english', coalesce(mirage_payload->>'description', '') || ' ' || coalesce(mirage_payload->>'ocr_concat', ''))
    ) STORED,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX idx_evidence_fts ON evidence_items USING GIN (search_vector);
CREATE INDEX idx_evidence_geo ON evidence_items USING GIST (location);
CREATE INDEX idx_evidence_jsonb ON evidence_items USING GIN (mirage_payload);

-- Facial Embeddings (512-D ArcFace / InsightFace)
CREATE TABLE face_embeddings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    evidence_id UUID REFERENCES evidence_items(id) ON DELETE CASCADE,
    source_type VARCHAR(20) NOT NULL CHECK (source_type IN ('mobile_capture', 'social_candidate')),
    source_url TEXT,
    r2_crop_key TEXT,
    bbox_norm INT[4],
    embedding VECTOR(512) NOT NULL,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX idx_face_embedding_hnsw ON face_embeddings
USING hnsw (embedding vector_cosine_ops);

-- Social Media Pivot Jobs & Deduplication
CREATE TABLE social_pivot_jobs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    evidence_id UUID REFERENCES evidence_items(id) ON DELETE CASCADE,
    pivots JSONB NOT NULL, -- {place_names, time_window, keywords}
    status VARCHAR(20) DEFAULT 'pending',
    candidates_scanned INT DEFAULT 0,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE seen_media_hashes (
    phash CHAR(16) PRIMARY KEY,
    source_url TEXT,
    first_seen_at TIMESTAMPTZ DEFAULT NOW()
);
```

## 3. REST API Contract (FastAPI)

| Method | Endpoint | Purpose |
| :--- | :--- | :--- |
| `POST` | `/api/v1/uploads/presign` | Returns short-lived Cloudflare R2 pre-signed `PUT` URLs for redacted image + face crops. |
| `POST` | `/api/v1/evidence` | Ingests sanitized Mirage JSON, EXIF, SHA-256 hash, and R2 keys; triggers async face embedding & pivot jobs. |
| `GET` | `/api/v1/evidence/search` | Full-text (`tsvector`), bounding-box (`PostGIS`), and object-label (`JSONB`) search. |
| `POST` | `/api/v1/faces/search` | Accepts a face crop or `face_id`, returns top-K cosine similarity matches from `pgvector`. |
| `POST` | `/api/v1/osint/pivots/{evidence_id}` | Generates or executes a Metadata-First Social Media Pivot job. |

## 4. Mirage JSON Sanitization Rule
Before `json.loads()` or Pydantic parsing, raw Mirage output strings must replace non-standard JSON tokens:
- `-nan`, `NaN`, `Infinity`, `-Infinity` -> `null`

## 5. Metadata-First Social Media Funnel
1. **Extract Pivots:** Combine EXIF GPS (reverse-geocoded via Overpass/Nominatim) + `DateTimeOriginal` (±48h) + Mirage OCR text.
2. **Metadata Query:** Query platform place tags, timestamps, and keyword intersections without downloading media.
3. **Pre-Filter:** Compute `pHash` on candidate thumbnails; skip hashes present in `seen_media_hashes`.
4. **Embed Survivors:** Run InsightFace CPU inference only on the remaining 10–100 candidates and match against `face_embeddings`.
