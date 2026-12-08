"""Upload pre-signing endpoints."""

from __future__ import annotations

from fastapi import APIRouter, Depends

from app.config import settings
from app.schemas.mirage import PresignFileResponse, PresignRequest, PresignResponse
from app.services.storage import (
    build_object_key,
    create_s3_client,
    generate_presigned_put_url,
)

router = APIRouter(prefix="/api/v1/uploads", tags=["uploads"])


def get_s3_client():
    """Dependency returning an S3 client for R2/MinIO."""
    return create_s3_client()


@router.post("/presign", response_model=PresignResponse)
def presign_uploads(
    payload: PresignRequest,
    s3_client=Depends(get_s3_client),
) -> PresignResponse:
    """Issue short-lived Cloudflare R2 pre-signed PUT URLs for redacted images & face crops."""
    uploads: list[PresignFileResponse] = []
    for item in payload.files:
        key = build_object_key(payload.sha256_hash, item.kind, item.filename)
        url = generate_presigned_put_url(
            key=key,
            content_type=item.content_type,
            expires_in=settings.r2_presign_ttl_seconds,
            s3_client=s3_client,
        )
        uploads.append(
            PresignFileResponse(
                key=key,
                upload_url=url,
                content_type=item.content_type,
                expires_in=settings.r2_presign_ttl_seconds,
            )
        )
    return PresignResponse(uploads=uploads)
