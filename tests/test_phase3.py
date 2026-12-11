"""Phase 3 unit tests: InsightFace CPU embedder, R2 crop worker, pgvector search, and benchmark."""

from __future__ import annotations

import io
from datetime import UTC, datetime
from pathlib import Path
from typing import Any
from uuid import UUID, uuid4

import numpy as np
import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app.api.faces import get_face_embedder
from app.api.uploads import get_s3_client
from app.db import get_evidence_repository, get_face_repository
from app.main import app
from app.schemas.mirage import EvidenceCreateRequest, EvidenceResponse
from app.services.face_worker import benchmark_face_embedder

SAMPLE_SHA256 = "c" * 64


def _make_jpeg_bytes(color: tuple[int, int, int] = (120, 140, 160)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (64, 64), color=color).save(buf, format="JPEG")
    return buf.getvalue()


class FakeS3Body:
    def __init__(self, data: bytes) -> None:
        self._data = data

    def read(self) -> bytes:
        return self._data


class FakeS3Client:
    def __init__(self, objects: dict[str, bytes] | None = None) -> None:
        self._objects = objects or {}

    def generate_presigned_url(self, ClientMethod: str, Params: dict, ExpiresIn: int) -> str:
        return f"https://r2.example.invalid/{Params['Bucket']}/{Params['Key']}?X-Amz-Expires={ExpiresIn}"

    def get_object(self, Bucket: str, Key: str) -> dict[str, Any]:
        return {"Body": FakeS3Body(self._objects[Key])}


class FakeEmbedder:
    model_name = "buffalo_sc"

    def extract_embedding(self, image_bytes: bytes) -> list[float] | None:
        if image_bytes == b"no-face":
            return None
        vec = np.zeros(512, dtype=np.float32)
        vec[0] = 1.0
        return vec.tolist()

    def extract_embedding_timed(self, image_bytes: bytes) -> tuple[list[float] | None, float]:
        return self.extract_embedding(image_bytes), 12.5


class InMemoryEvidenceRepo:
    def __init__(self) -> None:
        self._items: dict[str, EvidenceResponse] = {}

    async def upsert_evidence(self, payload: EvidenceCreateRequest) -> EvidenceResponse:
        key = payload.sha256_hash.lower()
        existing = self._items.get(key)
        if existing is not None:
            return existing.model_copy(update={"created": False})
        created = EvidenceResponse(
            id=uuid4(),
            sha256_hash=key,
            r2_redacted_key=payload.r2_redacted_key,
            captured_at=payload.captured_at,
            created=True,
            created_at=datetime.now(UTC),
        )
        self._items[key] = created
        return created


class InMemoryFaceRepo:
    def __init__(self) -> None:
        self.rows: list[dict[str, Any]] = []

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
        face_id = uuid4()
        self.rows.append(
            {
                "face_id": face_id,
                "evidence_id": evidence_id,
                "source_type": source_type,
                "source_url": source_url,
                "r2_crop_key": r2_crop_key,
                "embedding": np.asarray(embedding, dtype=np.float32),
            }
        )
        return face_id

    async def get_face_embedding(self, face_id: UUID) -> list[float] | None:
        for row in self.rows:
            if row["face_id"] == face_id:
                return row["embedding"].tolist()
        return None

    async def search_similar_faces(
        self,
        *,
        query_embedding: list[float],
        max_distance: float,
        top_k: int,
    ) -> list[dict[str, Any]]:
        q = np.asarray(query_embedding, dtype=np.float32)
        results: list[dict[str, Any]] = []
        for row in self.rows:
            sim = float(np.dot(q, row["embedding"]))
            dist = 1.0 - sim
            if dist < max_distance:
                results.append(
                    {
                        "face_id": row["face_id"],
                        "evidence_id": row["evidence_id"],
                        "source_type": row["source_type"],
                        "source_url": row["source_url"],
                        "r2_crop_key": row["r2_crop_key"],
                        "distance": dist,
                        "similarity": sim,
                    }
                )
        results.sort(key=lambda r: r["distance"])
        return results[:top_k]


@pytest.fixture()
def phase3_client() -> tuple[TestClient, InMemoryFaceRepo]:
    crop_key = f"evidence/{SAMPLE_SHA256}/crops/face_0.jpg"
    s3 = FakeS3Client({crop_key: _make_jpeg_bytes()})
    ev_repo = InMemoryEvidenceRepo()
    face_repo = InMemoryFaceRepo()
    embedder = FakeEmbedder()

    app.dependency_overrides[get_s3_client] = lambda: s3
    app.dependency_overrides[get_evidence_repository] = lambda: ev_repo
    app.dependency_overrides[get_face_repository] = lambda: face_repo
    app.dependency_overrides[get_face_embedder] = lambda: embedder

    with TestClient(app) as client:
        client.app.state.face_embedder = embedder
        yield client, face_repo

    app.dependency_overrides.clear()


def test_evidence_upload_triggers_r2_face_crop_embedding_and_search(
    phase3_client: tuple[TestClient, InMemoryFaceRepo],
) -> None:
    client, face_repo = phase3_client
    crop_key = f"evidence/{SAMPLE_SHA256}/crops/face_0.jpg"

    resp = client.post(
        "/api/v1/evidence",
        json={
            "sha256_hash": SAMPLE_SHA256,
            "r2_redacted_key": f"evidence/{SAMPLE_SHA256}/redacted/scene.jpg",
            "r2_face_crop_keys": [crop_key],
            "mirage_payload": {"description": "Plaza", "objects": [], "ocr": [], "relations": []},
        },
    )
    assert resp.status_code == 201
    assert len(face_repo.rows) == 1
    assert face_repo.rows[0]["r2_crop_key"] == crop_key
    stored_face_id = face_repo.rows[0]["face_id"]

    # Search by uploaded JPEG crop
    search_file = client.post(
        "/api/v1/faces/search",
        files={"file": ("query.jpg", _make_jpeg_bytes(), "image/jpeg")},
        data={"max_distance": "0.45", "top_k": "5"},
    )
    assert search_file.status_code == 200
    body = search_file.json()
    assert body["model_name"] == "buffalo_sc"
    assert body["inference_ms"] == 12.5
    assert len(body["matches"]) == 1
    assert body["matches"][0]["face_id"] == str(stored_face_id)
    assert body["matches"][0]["similarity"] == pytest.approx(1.0, abs=1e-5)

    # Search by existing face_id
    search_id = client.post(
        "/api/v1/faces/search",
        data={"face_id": str(stored_face_id)},
    )
    assert search_id.status_code == 200
    assert len(search_id.json()["matches"]) == 1


def test_cpu_benchmark_returns_latency_metrics() -> None:
    metrics = benchmark_face_embedder(FakeEmbedder(), _make_jpeg_bytes(), iterations=3)
    assert metrics["iterations"] == 3.0
    assert metrics["mean_ms"] == pytest.approx(12.5)
    assert metrics["p95_ms"] >= metrics["min_ms"]


def test_requirements_enforce_cpu_only_onnxruntime() -> None:
    reqs = (Path(__file__).resolve().parent.parent / "requirements.txt").read_text(encoding="utf-8")
    assert "insightface" in reqs
    assert "onnxruntime>=" in reqs
    assert "onnxruntime-gpu" not in reqs
