"""Async database engine and parameterized evidence repository."""

from __future__ import annotations

import json
from collections.abc import AsyncIterator
from typing import Any, Protocol
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession, async_sessionmaker, create_async_engine

from app.config import settings
from app.schemas.mirage import EvidenceCreateRequest, EvidenceResponse
from app.utils.sanitizer import sanitize_mirage_data

_engine: AsyncEngine | None = None
_session_factory: async_sessionmaker[AsyncSession] | None = None


def get_engine() -> AsyncEngine:
    """Return the singleton async SQLAlchemy engine."""
    global _engine
    if _engine is None:
        _engine = create_async_engine(settings.database_url, pool_pre_ping=True)
    return _engine


def get_session_factory() -> async_sessionmaker[AsyncSession]:
    """Return the singleton async session factory."""
    global _session_factory
    if _session_factory is None:
        _session_factory = async_sessionmaker(get_engine(), expire_on_commit=False)
    return _session_factory


async def dispose_engine() -> None:
    """Dispose the async engine on application shutdown."""
    global _engine, _session_factory
    if _engine is not None:
        await _engine.dispose()
        _engine = None
        _session_factory = None


class EvidenceRepository(Protocol):
    """Persistence interface for evidence items."""

    async def upsert_evidence(self, payload: EvidenceCreateRequest) -> EvidenceResponse:
        """Insert an evidence record or return the existing one on SHA-256 conflict."""
        ...


class PostgresEvidenceRepository:
    """PostgreSQL + PostGIS implementation of EvidenceRepository."""

    def __init__(self, session: AsyncSession) -> None:
        self._session = session

    async def upsert_evidence(self, payload: EvidenceCreateRequest) -> EvidenceResponse:
        """Insert evidence with SHA-256 idempotency using parameterized SQL."""
        sha256 = payload.sha256_hash.lower()
        clean_mirage = sanitize_mirage_data(payload.mirage_payload.model_dump())
        clean_exif = (
            sanitize_mirage_data(payload.exif_metadata)
            if payload.exif_metadata is not None
            else None
        )
        lon = payload.location.lon if payload.location else None
        lat = payload.location.lat if payload.location else None

        insert_stmt = text(
            """
            INSERT INTO evidence_items (
                sha256_hash,
                r2_redacted_key,
                captured_at,
                location,
                mirage_payload,
                exif_metadata
            )
            VALUES (
                :sha256_hash,
                :r2_redacted_key,
                :captured_at,
                CASE
                    WHEN :lon IS NOT NULL AND :lat IS NOT NULL
                    THEN ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography
                    ELSE NULL
                END,
                CAST(:mirage_payload AS JSONB),
                CAST(:exif_metadata AS JSONB)
            )
            ON CONFLICT (sha256_hash) DO NOTHING
            RETURNING id, sha256_hash, r2_redacted_key, captured_at, created_at
            """
        )

        params: dict[str, Any] = {
            "sha256_hash": sha256,
            "r2_redacted_key": payload.r2_redacted_key,
            "captured_at": payload.captured_at,
            "lon": lon,
            "lat": lat,
            "mirage_payload": json.dumps(clean_mirage),
            "exif_metadata": json.dumps(clean_exif) if clean_exif is not None else None,
        }

        result = await self._session.execute(insert_stmt, params)
        row = result.mappings().first()
        created = row is not None

        if row is None:
            select_stmt = text(
                """
                SELECT id, sha256_hash, r2_redacted_key, captured_at, created_at
                FROM evidence_items
                WHERE sha256_hash = :sha256_hash
                """
            )
            existing = await self._session.execute(select_stmt, {"sha256_hash": sha256})
            row = existing.mappings().one()

        await self._session.commit()
        return EvidenceResponse(
            id=row["id"],
            sha256_hash=row["sha256_hash"],
            r2_redacted_key=row["r2_redacted_key"],
            captured_at=row["captured_at"],
            created=created,
            created_at=row["created_at"],
        )


async def get_evidence_repository() -> AsyncIterator[EvidenceRepository]:
    """FastAPI dependency yielding a request-scoped PostgresEvidenceRepository."""
    factory = get_session_factory()
    async with factory() as session:
        yield PostgresEvidenceRepository(session)


def _format_pgvector(vec: list[float]) -> str:
    """Serialize a float list into pgvector text literal '[v1,v2,...]'."""
    return "[" + ",".join(f"{float(v):.8f}" for v in vec) + "]"


class PostgresFaceRepository:
    """PostgreSQL + pgvector implementation of FaceRepositoryProtocol."""

    def __init__(self, session: AsyncSession) -> None:
        self._session = session

    async def insert_face_embedding(
        self,
        *,
        evidence_id: UUID | None,
        source_type: str,
        r2_crop_key: str | None,
        embedding: list[float],
        source_url: str | None = None,
        bbox_norm: list[int] | None = None,
    ) -> UUID:
        stmt = text(
            """
            INSERT INTO face_embeddings (
                evidence_id,
                source_type,
                source_url,
                r2_crop_key,
                bbox_norm,
                embedding
            )
            VALUES (
                :evidence_id,
                :source_type,
                :source_url,
                :r2_crop_key,
                :bbox_norm,
                CAST(:embedding AS vector)
            )
            RETURNING id
            """
        )
        result = await self._session.execute(
            stmt,
            {
                "evidence_id": evidence_id,
                "source_type": source_type,
                "source_url": source_url,
                "r2_crop_key": r2_crop_key,
                "bbox_norm": bbox_norm,
                "embedding": _format_pgvector(embedding),
            },
        )
        face_id = result.scalar_one()
        await self._session.commit()
        return face_id

    async def get_face_embedding(self, face_id: UUID) -> list[float] | None:
        stmt = text(
            """
            SELECT embedding::text AS embedding_text
            FROM face_embeddings
            WHERE id = :face_id
            """
        )
        result = await self._session.execute(stmt, {"face_id": face_id})
        raw = result.scalar_one_or_none()
        if raw is None:
            return None
        stripped = raw.strip("[]")
        if not stripped:
            return None
        return [float(x) for x in stripped.split(",")]

    async def search_similar_faces(
        self,
        *,
        query_embedding: list[float],
        max_distance: float,
        top_k: int,
    ) -> list[dict[str, Any]]:
        stmt = text(
            """
            SELECT
                id AS face_id,
                evidence_id,
                source_type,
                source_url,
                r2_crop_key,
                (embedding <=> CAST(:query_vec AS vector)) AS distance,
                (1.0 - (embedding <=> CAST(:query_vec AS vector))) AS similarity
            FROM face_embeddings
            WHERE (embedding <=> CAST(:query_vec AS vector)) < :max_distance
            ORDER BY embedding <=> CAST(:query_vec AS vector) ASC
            LIMIT :top_k
            """
        )
        result = await self._session.execute(
            stmt,
            {
                "query_vec": _format_pgvector(query_embedding),
                "max_distance": max_distance,
                "top_k": top_k,
            },
        )
        return [dict(row) for row in result.mappings().all()]


async def get_face_repository() -> AsyncIterator[PostgresFaceRepository]:
    """FastAPI dependency yielding a request-scoped PostgresFaceRepository."""
    factory = get_session_factory()
    async with factory() as session:
        yield PostgresFaceRepository(session)
