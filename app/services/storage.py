"""S3-compatible pre-signed URL generation for Cloudflare R2 and MinIO."""

from __future__ import annotations

import os
import re
from typing import Any

import boto3
from botocore.config import Config

from app.config import settings

_SAFE_FILENAME_RE = re.compile(r"[^A-Za-z0-9._-]+")


def sanitize_filename(filename: str) -> str:
    """Strip directory traversal and unsafe characters from a filename."""
    base = os.path.basename(filename).strip()
    cleaned = _SAFE_FILENAME_RE.sub("_", base)
    return cleaned or "upload.bin"


def build_object_key(sha256_hash: str, kind: str, filename: str) -> str:
    """Construct deterministic R2 key grouped by evidence SHA-256 hash."""
    prefix = "crops" if kind == "face_crop" else "redacted"
    safe_name = sanitize_filename(filename)
    return f"evidence/{sha256_hash.lower()}/{prefix}/{safe_name}"


def create_s3_client(endpoint_url: str | None = None) -> Any:
    """Create a boto3 S3 client configured for Cloudflare R2 or MinIO."""
    target_endpoint = endpoint_url or settings.r2_public_endpoint_url or settings.r2_endpoint_url
    return boto3.client(
        "s3",
        endpoint_url=target_endpoint,
        aws_access_key_id=settings.r2_access_key_id,
        aws_secret_access_key=settings.r2_secret_access_key,
        region_name=settings.r2_region,
        config=Config(signature_version="s3v4"),
    )


def generate_presigned_put_url(
    key: str,
    content_type: str,
    expires_in: int | None = None,
    s3_client: Any | None = None,
) -> str:
    """Generate a short-lived S3 pre-signed PUT URL for direct mobile upload."""
    client = s3_client or create_s3_client()
    ttl = expires_in or settings.r2_presign_ttl_seconds
    return client.generate_presigned_url(
        ClientMethod="put_object",
        Params={
            "Bucket": settings.r2_bucket_name,
            "Key": key,
            "ContentType": content_type,
        },
        ExpiresIn=ttl,
    )
