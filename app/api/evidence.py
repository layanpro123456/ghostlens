"""Evidence ingestion endpoints."""

from __future__ import annotations

from fastapi import APIRouter, BackgroundTasks, Depends, Request, Response, status

from app.api.uploads import get_s3_client
from app.db import EvidenceRepository, get_evidence_repository, get_face_repository
from app.schemas.mirage import EvidenceCreateRequest, EvidenceResponse
from app.services.face_worker import FaceRepositoryProtocol, process_evidence_face_crops

router = APIRouter(prefix="/api/v1/evidence", tags=["evidence"])


@router.post("", response_model=EvidenceResponse, status_code=status.HTTP_201_CREATED)
async def create_evidence(
    payload: EvidenceCreateRequest,
    request: Request,
    response: Response,
    background_tasks: BackgroundTasks,
    repo: EvidenceRepository = Depends(get_evidence_repository),
    face_repo: FaceRepositoryProtocol = Depends(get_face_repository),
    s3_client=Depends(get_s3_client),
) -> EvidenceResponse:
    """Ingest sanitized Mirage JSON, EXIF, and R2 keys with SHA-256 idempotency."""
    result = await repo.upsert_evidence(payload)
    if not result.created:
        response.status_code = status.HTTP_200_OK
    elif payload.r2_face_crop_keys:
        embedder = getattr(request.app.state, "face_embedder", None)
        if embedder is not None:
            background_tasks.add_task(
                process_evidence_face_crops,
                evidence_id=result.id,
                r2_crop_keys=payload.r2_face_crop_keys,
                embedder=embedder,
                face_repo=face_repo,
                s3_client=s3_client,
            )
    return result
