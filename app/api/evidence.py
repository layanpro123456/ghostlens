"""Evidence ingestion endpoints."""

from __future__ import annotations

from fastapi import APIRouter, Depends, Response, status

from app.db import EvidenceRepository, get_evidence_repository
from app.schemas.mirage import EvidenceCreateRequest, EvidenceResponse

router = APIRouter(prefix="/api/v1/evidence", tags=["evidence"])


@router.post("", response_model=EvidenceResponse, status_code=status.HTTP_201_CREATED)
async def create_evidence(
    payload: EvidenceCreateRequest,
    response: Response,
    repo: EvidenceRepository = Depends(get_evidence_repository),
) -> EvidenceResponse:
    """Ingest sanitized Mirage JSON, EXIF, and R2 keys with SHA-256 idempotency."""
    result = await repo.upsert_evidence(payload)
    if not result.created:
        response.status_code = status.HTTP_200_OK
    return result
