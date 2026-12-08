CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS vector;

-- Core Evidence Records
CREATE TABLE IF NOT EXISTS evidence_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sha256_hash CHAR(64) UNIQUE NOT NULL,
    r2_redacted_key TEXT NOT NULL,
    captured_at TIMESTAMPTZ,
    location GEOGRAPHY(POINT, 4326),
    mirage_payload JSONB NOT NULL,
    exif_metadata JSONB,
    search_vector TSVECTOR GENERATED ALWAYS AS (
        to_tsvector(
            'english',
            coalesce(mirage_payload->>'description', '') || ' ' || coalesce(mirage_payload->>'ocr_concat', '')
        )
    ) STORED,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_evidence_fts ON evidence_items USING GIN (search_vector);
CREATE INDEX IF NOT EXISTS idx_evidence_geo ON evidence_items USING GIST (location);
CREATE INDEX IF NOT EXISTS idx_evidence_jsonb ON evidence_items USING GIN (mirage_payload);

-- Facial Embeddings (512-D ArcFace / InsightFace)
CREATE TABLE IF NOT EXISTS face_embeddings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    evidence_id UUID REFERENCES evidence_items(id) ON DELETE CASCADE,
    source_type VARCHAR(20) NOT NULL CHECK (source_type IN ('mobile_capture', 'social_candidate')),
    source_url TEXT,
    r2_crop_key TEXT,
    bbox_norm INT[4],
    embedding VECTOR(512) NOT NULL,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_face_embedding_hnsw ON face_embeddings
USING hnsw (embedding vector_cosine_ops);

-- Social Media Pivot Jobs & Deduplication
CREATE TABLE IF NOT EXISTS social_pivot_jobs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    evidence_id UUID REFERENCES evidence_items(id) ON DELETE CASCADE,
    pivots JSONB NOT NULL, -- {place_names, time_window, keywords}
    status VARCHAR(20) DEFAULT 'pending',
    candidates_scanned INT DEFAULT 0,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS seen_media_hashes (
    phash CHAR(16) PRIMARY KEY,
    source_url TEXT,
    first_seen_at TIMESTAMPTZ DEFAULT NOW()
);
