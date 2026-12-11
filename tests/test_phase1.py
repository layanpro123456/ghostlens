"""Phase 1 unit tests: NaN sanitization, schemas, presign, and SHA-256 idempotency."""

from __future__ import annotations

from datetime import UTC, datetime
from pathlib import Path
from uuid import UUID, uuid4

import pytest
import yaml
from fastapi.testclient import TestClient

from app.api.uploads import get_s3_client
from app.db import get_evidence_repository, get_face_repository
from app.main import app
from app.schemas.mirage import EvidenceCreateRequest, EvidenceResponse, MiragePayload
from app.utils.sanitizer import loads_mirage_json, sanitize_mirage_json_str

SAMPLE_SHA256 = "a" * 64


class FakeS3Client:
    """Minimal stub for boto3 S3 client."""

    def generate_presigned_url(self, ClientMethod: str, Params: dict, ExpiresIn: int) -> str:
        assert ClientMethod == "put_object"
        return (
            f"https://r2.example.invalid/{Params['Bucket']}/{Params['Key']}"
            f"?X-Amz-Expires={ExpiresIn}"
        )


class InMemoryEvidenceRepo:
    """In-memory EvidenceRepository for testing SHA-256 idempotency."""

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


class NoopFaceRepo:
    async def insert_face_embedding(self, **_kwargs):
        return uuid4()

    async def get_face_embedding(self, _face_id):
        return None

    async def search_similar_faces(self, **_kwargs):
        return []


@pytest.fixture()
def client() -> TestClient:
    repo = InMemoryEvidenceRepo()
    app.dependency_overrides[get_s3_client] = lambda: FakeS3Client()
    app.dependency_overrides[get_evidence_repository] = lambda: repo
    app.dependency_overrides[get_face_repository] = lambda: NoopFaceRepo()
    with TestClient(app) as test_client:
        yield test_client
    app.dependency_overrides.clear()


def test_sanitize_preserves_strings_and_replaces_non_finite_tokens() -> None:
    raw = (
        '{"description": "NaN Bakery Infinity", '
        '"objects": [{"label": "person", "confidence": -nan, "bbox": [10, 20, 300, 400]}], '
        '"extra": [NaN, Infinity, -Infinity]}'
    )
    cleaned = sanitize_mirage_json_str(raw)
    parsed = loads_mirage_json(cleaned)

    assert parsed["description"] == "NaN Bakery Infinity"
    assert parsed["objects"][0]["confidence"] is None
    assert parsed["extra"] == [None, None, None]


def test_mirage_schema_validates_bounds_and_builds_ocr_concat() -> None:
    payload = MiragePayload(
        description="Street corner",
        objects=[
            {
                "label": "person",
                "confidence": float("nan"),
                "bbox": (10, 20, 500, 600),
                "polygon": [(10, 20), (500, 20), (500, 600)],
            }
        ],
        ocr=[{"text": "CAFE"}, {"text": "42"}],
    )
    assert payload.objects[0].confidence is None
    assert payload.ocr_concat == "CAFE 42"

    with pytest.raises(ValueError):
        MiragePayload(
            objects=[{"label": "car", "bbox": (0, 0, 1001, 500)}]
        )


def test_presign_endpoint_generates_r2_keys(client: TestClient) -> None:
    resp = client.post(
        "/api/v1/uploads/presign",
        json={
            "sha256_hash": SAMPLE_SHA256,
            "files": [
                {"filename": "../scene.jpg", "content_type": "image/jpeg", "kind": "redacted_image"},
                {"filename": "face_0.jpg", "content_type": "image/jpeg", "kind": "face_crop"},
            ],
        },
    )
    assert resp.status_code == 200
    data = resp.json()
    assert len(data["uploads"]) == 2
    assert data["uploads"][0]["key"] == f"evidence/{SAMPLE_SHA256}/redacted/scene.jpg"
    assert data["uploads"][1]["key"] == f"evidence/{SAMPLE_SHA256}/crops/face_0.jpg"
    assert "X-Amz-Expires=" in data["uploads"][0]["upload_url"]


def test_evidence_endpoint_sanitizes_nan_and_is_sha256_idempotent(client: TestClient) -> None:
    raw_body = (
        '{"sha256_hash": "' + SAMPLE_SHA256.upper() + '",'
        '"r2_redacted_key": "evidence/' + SAMPLE_SHA256 + '/redacted/scene.jpg",'
        '"mirage_payload": {"description": "Plaza", "objects": ['
        '{"label": "person", "confidence": -nan, "bbox": [100, 150, 400, 500]}'
        '], "ocr": [{"text": "EXIT", "confidence": Infinity}], "relations": []}}'
    )

    first = client.post(
        "/api/v1/evidence",
        content=raw_body,
        headers={"Content-Type": "application/json"},
    )
    assert first.status_code == 201
    first_json = first.json()
    assert first_json["created"] is True
    assert first_json["sha256_hash"] == SAMPLE_SHA256
    UUID(first_json["id"])

    second = client.post(
        "/api/v1/evidence",
        content=raw_body,
        headers={"Content-Type": "application/json"},
    )
    assert second.status_code == 200
    second_json = second.json()
    assert second_json["created"] is False
    assert second_json["id"] == first_json["id"]


def test_docker_compose_yaml_is_valid() -> None:
    compose_path = Path(__file__).resolve().parent.parent / "docker-compose.yml"
    data = yaml.safe_load(compose_path.read_text(encoding="utf-8"))
    assert "services" in data
    assert {"db", "minio", "api"}.issubset(data["services"].keys())
    assert data["services"]["api"]["environment"]["CACTUS_TELEMETRY"] == "0"
