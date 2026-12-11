"""CPU-only InsightFace embedding extractor, R2 crop worker, and latency benchmark."""

from __future__ import annotations

import io
import logging
import time
from typing import Any, Protocol
from uuid import UUID

import numpy as np
from PIL import Image

from app.config import settings

logger = logging.getLogger(__name__)


class FaceEmbedder(Protocol):
    """Interface for extracting 512-D L2-normalized face embeddings."""

    model_name: str

    def extract_embedding(self, image_bytes: bytes) -> list[float] | None:
        """Return a 512-D unit vector for the primary face, or None if no face is found."""
        ...

    def extract_embedding_timed(self, image_bytes: bytes) -> tuple[list[float] | None, float]:
        """Return (embedding, inference_ms) for CPU latency tracking."""
        ...


class InsightFaceEmbedder:
    """Singleton CPU-only InsightFace / ArcFace embedder (ONNX Runtime CPU)."""

    def __init__(
        self,
        model_name: str | None = None,
        det_size: int | None = None,
    ) -> None:
        self.model_name = model_name or settings.insightface_model_name
        self._det_size = det_size or settings.insightface_det_size
        self._app: Any | None = None

    def load(self) -> None:
        """Load InsightFace model once on CPUExecutionProvider."""
        if self._app is not None:
            return
        from insightface.app import FaceAnalysis

        face_app = FaceAnalysis(
            name=self.model_name,
            providers=["CPUExecutionProvider"],
        )
        face_app.prepare(ctx_id=-1, det_size=(self._det_size, self._det_size))
        self._app = face_app
        logger.info(
            "Loaded InsightFace model '%s' on CPUExecutionProvider (det_size=%d)",
            self.model_name,
            self._det_size,
        )

    @property
    def is_loaded(self) -> bool:
        return self._app is not None

    def extract_embedding(self, image_bytes: bytes) -> list[float] | None:
        if self._app is None:
            self.load()

        with Image.open(io.BytesIO(image_bytes)) as img:
            rgb = img.convert("RGB")
            arr_bgr = np.asarray(rgb, dtype=np.uint8)[:, :, ::-1]

        faces = self._app.get(arr_bgr)
        if not faces:
            return None

        # Pick largest / highest-score face in the crop
        best = max(faces, key=lambda f: float(getattr(f, "det_score", 0.0)))
        vec = np.asarray(best.normed_embedding, dtype=np.float32)
        norm = float(np.linalg.norm(vec))
        if norm > 0.0:
            vec = vec / norm
        return vec.tolist()

    def extract_embedding_timed(self, image_bytes: bytes) -> tuple[list[float] | None, float]:
        start = time.perf_counter()
        embedding = self.extract_embedding(image_bytes)
        elapsed_ms = (time.perf_counter() - start) * 1000.0
        logger.info(
            "Face embedding CPU inference: %.2f ms (model=%s, detected=%s)",
            elapsed_ms,
            self.model_name,
            embedding is not None,
        )
        return embedding, elapsed_ms


class FaceRepositoryProtocol(Protocol):
    """Persistence interface for 512-D face embeddings in pgvector."""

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
        ...

    async def get_face_embedding(self, face_id: UUID) -> list[float] | None:
        ...

    async def search_similar_faces(
        self,
        *,
        query_embedding: list[float],
        max_distance: float,
        top_k: int,
    ) -> list[dict[str, Any]]:
        ...


def fetch_r2_object_bytes(s3_client: Any, bucket: str, key: str) -> bytes:
    """Download object bytes from Cloudflare R2 / MinIO."""
    resp = s3_client.get_object(Bucket=bucket, Key=key)
    return resp["Body"].read()


async def process_evidence_face_crops(
    *,
    evidence_id: UUID,
    r2_crop_keys: list[str],
    embedder: FaceEmbedder,
    face_repo: FaceRepositoryProtocol,
    s3_client: Any,
    bucket_name: str | None = None,
) -> int:
    """Background task: download R2 face crops, embed on CPU, and store in pgvector."""
    bucket = bucket_name or settings.r2_bucket_name
    inserted = 0

    for key in r2_crop_keys:
        try:
            crop_bytes = fetch_r2_object_bytes(s3_client, bucket, key)
            embedding, elapsed_ms = embedder.extract_embedding_timed(crop_bytes)
            if embedding is None:
                logger.warning("No face detected in R2 crop '%s' (%.2f ms)", key, elapsed_ms)
                continue

            await face_repo.insert_face_embedding(
                evidence_id=evidence_id,
                source_type="mobile_capture",
                r2_crop_key=key,
                embedding=embedding,
            )
            inserted += 1
        except Exception:
            logger.exception("Failed processing face crop '%s' for evidence %s", key, evidence_id)

    return inserted


def benchmark_face_embedder(
    embedder: FaceEmbedder,
    image_bytes: bytes,
    iterations: int = 5,
) -> dict[str, float]:
    """Benchmark CPU inference latency (min, mean, max, p95 ms) for a face crop."""
    timings_ms: list[float] = []
    for _ in range(max(1, iterations)):
        _, elapsed_ms = embedder.extract_embedding_timed(image_bytes)
        timings_ms.append(elapsed_ms)

    arr = np.asarray(timings_ms, dtype=np.float64)
    metrics = {
        "iterations": float(len(timings_ms)),
        "min_ms": float(np.min(arr)),
        "mean_ms": float(np.mean(arr)),
        "p95_ms": float(np.percentile(arr, 95)),
        "max_ms": float(np.max(arr)),
    }
    logger.info("FaceEmbedder CPU benchmark: %s", metrics)
    return metrics
