"""Pydantic v2 schemas for Mirage output and API payloads."""

from __future__ import annotations

import math
from datetime import datetime
from typing import Annotated, Any
from uuid import UUID

from pydantic import BaseModel, BeforeValidator, Field, field_validator


def _coerce_non_finite(value: Any) -> float | None:
    """Convert non-finite numeric values (NaN, Inf) to None."""
    if value is None:
        return None
    if isinstance(value, (int, float)):
        fval = float(value)
        return None if not math.isfinite(fval) else fval
    if isinstance(value, str):
        lowered = value.strip().lower()
        if lowered in {"nan", "-nan", "+nan", "inf", "-inf", "+inf", "infinity", "-infinity"}:
            return None
    return value


SafeConfidence = Annotated[float | None, BeforeValidator(_coerce_non_finite)]
NormCoord = Annotated[int, Field(ge=0, le=1000)]
NormPoint = tuple[NormCoord, NormCoord]
NormBBox = tuple[NormCoord, NormCoord, NormCoord, NormCoord]


class MirageObject(BaseModel):
    """Detected object with normalized 0-1000 bbox and optional polygon mask."""

    label: str = Field(min_length=1)
    confidence: SafeConfidence = Field(default=None, ge=0.0, le=1.0)
    bbox: NormBBox
    polygon: list[NormPoint] | None = None


class MirageOCRRegion(BaseModel):
    """OCR text region extracted by Mirage."""

    text: str
    confidence: SafeConfidence = Field(default=None, ge=0.0, le=1.0)
    bbox: NormBBox | None = None


class MirageRelation(BaseModel):
    """Spatial or semantic relation between two detected entities."""

    subject: str = Field(min_length=1)
    predicate: str = Field(min_length=1)
    object: str = Field(min_length=1)
    confidence: SafeConfidence = Field(default=None, ge=0.0, le=1.0)


class MiragePayload(BaseModel):
    """Structured visual intelligence output from on-device Mirage."""

    description: str = ""
    objects: list[MirageObject] = Field(default_factory=list)
    ocr: list[MirageOCRRegion] = Field(default_factory=list)
    relations: list[MirageRelation] = Field(default_factory=list)
    ocr_concat: str | None = None

    @field_validator("ocr_concat", mode="before")
    @classmethod
    def _default_ocr_concat(cls, v: Any) -> str | None:
        return v

    def model_post_init(self, __context: Any) -> None:
        """Populate ocr_concat for PostgreSQL full-text search if omitted."""
        if self.ocr_concat is None:
            self.ocr_concat = " ".join(region.text for region in self.ocr if region.text).strip()


class PresignFileRequest(BaseModel):
    """Single file descriptor for pre-signed R2 upload URL generation."""

    filename: str = Field(min_length=1, max_length=255)
    content_type: str = Field(default="image/jpeg", pattern=r"^[\w.+-]+/[\w.+-]+$")
    kind: str = Field(default="redacted_image", pattern=r"^(redacted_image|face_crop)$")


class PresignRequest(BaseModel):
    """Batch request for short-lived R2 pre-signed PUT URLs."""

    sha256_hash: str = Field(pattern=r"^[a-fA-F0-9]{64}$")
    files: list[PresignFileRequest] = Field(min_length=1, max_length=25)


class PresignFileResponse(BaseModel):
    """Pre-signed PUT URL and resulting R2 object key."""

    key: str
    upload_url: str
    content_type: str
    expires_in: int


class PresignResponse(BaseModel):
    """Response containing pre-signed upload targets."""

    uploads: list[PresignFileResponse]


class GeoPoint(BaseModel):
    """WGS84 coordinates (latitude, longitude)."""

    lat: float = Field(ge=-90.0, le=90.0)
    lon: float = Field(ge=-180.0, le=180.0)


class EvidenceCreateRequest(BaseModel):
    """Payload submitted by mobile client after R2 upload completes."""

    sha256_hash: str = Field(pattern=r"^[a-fA-F0-9]{64}$")
    r2_redacted_key: str = Field(min_length=1)
    r2_face_crop_keys: list[str] = Field(default_factory=list)
    captured_at: datetime | None = None
    location: GeoPoint | None = None
    mirage_payload: MiragePayload
    exif_metadata: dict[str, Any] | None = None


class EvidenceResponse(BaseModel):
    """Persisted or deduplicated evidence record summary."""

    id: UUID
    sha256_hash: str
    r2_redacted_key: str
    captured_at: datetime | None = None
    created: bool
    created_at: datetime
