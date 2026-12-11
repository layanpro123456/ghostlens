"""Pydantic schemas for face embedding and similarity search endpoints."""

from __future__ import annotations

from uuid import UUID

from pydantic import BaseModel, Field


class FaceMatch(BaseModel):
    """Single face similarity match returned by pgvector cosine search."""

    face_id: UUID
    evidence_id: UUID | None = None
    source_type: str
    source_url: str | None = None
    r2_crop_key: str | None = None
    distance: float = Field(ge=0.0, le=2.0)
    similarity: float = Field(ge=-1.0, le=1.0)


class FaceSearchResponse(BaseModel):
    """Response payload for POST /api/v1/faces/search."""

    matches: list[FaceMatch]
    inference_ms: float
    model_name: str
