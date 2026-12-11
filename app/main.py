"""FastAPI application entrypoint with Mirage JSON sanitization middleware."""

from __future__ import annotations

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
import logging

from fastapi import FastAPI
from starlette.types import ASGIApp, Message, Receive, Scope, Send

from app.api.evidence import router as evidence_router
from app.api.faces import router as faces_router
from app.api.uploads import router as uploads_router
from app.db import dispose_engine
from app.services.face_worker import InsightFaceEmbedder
from app.utils.sanitizer import sanitize_mirage_json_str

logger = logging.getLogger(__name__)


class MirageSanitizerMiddleware:
    """ASGI middleware that replaces -nan/NaN/Infinity with null in JSON request bodies."""

    def __init__(self, app: ASGIApp) -> None:
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        headers = {k.lower(): v for k, v in scope.get("headers", [])}
        content_type = headers.get(b"content-type", b"").decode("latin-1").lower()
        if "application/json" not in content_type:
            await self.app(scope, receive, send)
            return

        body_chunks: list[bytes] = []
        more_body = True
        while more_body:
            message = await receive()
            if message["type"] == "http.request":
                body_chunks.append(message.get("body", b""))
                more_body = message.get("more_body", False)
            elif message["type"] == "http.disconnect":
                await self.app(scope, receive, send)
                return

        raw_body = b"".join(body_chunks)
        if raw_body:
            sanitized_text = sanitize_mirage_json_str(raw_body.decode("utf-8"))
            sanitized_bytes = sanitized_text.encode("utf-8")
        else:
            sanitized_bytes = raw_body

        sent = False

        async def sanitized_receive() -> Message:
            nonlocal sent
            if not sent:
                sent = True
                return {"type": "http.request", "body": sanitized_bytes, "more_body": False}
            return {"type": "http.disconnect"}

        await self.app(scope, sanitized_receive, send)


@asynccontextmanager
async def lifespan(application: FastAPI) -> AsyncIterator[None]:
    """Persistent container lifecycle hook (DB pool & InsightFace CPU singleton)."""
    embedder = InsightFaceEmbedder()
    try:
        embedder.load()
    except Exception as exc:
        logger.warning("InsightFace model not preloaded at startup: %s", exc)
    application.state.face_embedder = embedder
    yield
    await dispose_engine()


def create_app() -> FastAPI:
    """Construct and configure the FastAPI application."""
    application = FastAPI(
        title="GhostLens API ($0-Cost Edition)",
        version="0.1.0",
        lifespan=lifespan,
    )
    application.add_middleware(MirageSanitizerMiddleware)
    application.include_router(uploads_router)
    application.include_router(evidence_router)
    application.include_router(faces_router)

    @application.get("/health")
    async def health() -> dict[str, str]:
        return {"status": "ok"}

    return application


app = create_app()
