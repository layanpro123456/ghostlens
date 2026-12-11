"""Face similarity search endpoints using InsightFace + pgvector cosine distance."""

from __future__ import annotations

from uuid import UUID

from fastapi import APIRouter, Depends, File, Form, HTTPException, Request, UploadFile, status

from app.config import settings
from app.db import get_face_repository
from app.schemas.faces import FaceMatch, FaceSearchResponse
from app.services.face_worker import FaceEmbedder, FaceRepositoryProtocol

router = APIRouter(prefix="/api/v1/faces", tags=["faces"])


def get_face_embedder(request: Request) -> FaceEmbedder:
    """Return the singleton FaceEmbedder initialized during FastAPI lifespan."""
    embedder = getattr(request.app.state, "face_embedder", None)
    if embedder is None:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Face embedder is not initialized",
        )
    return embedder


@router.post("/search", response_model=FaceSearchResponse)
async def search_faces(
    file: UploadFile | None = File(default=None),
    face_id: UUID | None = Form(default=None),
    max_distance: float = Form(default=settings.face_search_max_distance, gt=0.0, le=2.0),
    top_k: int = Form(default=10, ge=1, le=100),
    embedder: FaceEmbedder = Depends(get_face_embedder),
    face_repo: FaceRepositoryProtocol = Depends(get_face_repository),
) -> FaceSearchResponse:
    """Search pgvector face_embeddings by uploaded face crop or existing face_id."""
    if file is None and face_id is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Provide either an image file or face_id",
        )

    inference_ms = 0.0
    if file is not None:
        image_bytes = await file.read()
        if not image_bytes:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Uploaded face crop is empty",
            )
        query_embedding, inference_ms = embedder.extract_embedding_timed(image_bytes)
        if query_embedding is None:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail="No face detected in uploaded image",
            )
    else:
        assert face_id is not None
        query_embedding = await face_repo.get_face_embedding(face_id)
        if query_embedding is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"Face embedding {face_id} not found",
            )

    rows = await face_repo.search_similar_faces(
        query_embedding=query_embedding,
        max_distance=max_distance,
        top_k=top_k,
    )
    matches = [FaceMatch(**row) for row in rows]
    return FaceSearchResponse(
        matches=matches,
        inference_ms=round(inference_ms, 2),
        model_name=embedder.model_name,
    )
