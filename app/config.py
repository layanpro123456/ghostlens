"""Application settings loaded from environment variables."""

from __future__ import annotations

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Runtime configuration for Mirage OSINT ($0-Cost Edition)."""

    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    database_url: str = "postgresql+psycopg://mirage:mirage_dev_password@localhost:5432/mirage_osint"

    # Cloudflare R2 / MinIO S3-compatible object storage
    r2_endpoint_url: str = "http://localhost:9000"
    r2_public_endpoint_url: str | None = None
    r2_access_key_id: str = "minioadmin"
    r2_secret_access_key: str = "minioadmin"
    r2_bucket_name: str = "mirage-evidence"
    r2_region: str = "auto"
    r2_presign_ttl_seconds: int = 300

    # OpSec
    cactus_telemetry: str = "0"
    do_not_track: str = "1"

    # Face Recognition (CPU-only InsightFace)
    insightface_model_name: str = "buffalo_sc"
    insightface_det_size: int = 320
    face_search_max_distance: float = 0.45


settings = Settings()
