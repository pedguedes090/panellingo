from __future__ import annotations

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from panellingo import __version__
from panellingo.core.config import get_settings
from panellingo.core.exceptions import ConflictError, EngineError, NotFoundError
from panellingo.modules.translation.api.routes import router
from panellingo.modules.translation.facade import get_store


@asynccontextmanager
async def lifespan(_: FastAPI) -> AsyncIterator[None]:
    get_store()  # create the schema before the first request
    yield


def create_app() -> FastAPI:
    settings = get_settings()
    application = FastAPI(title="Panellingo", version=__version__, lifespan=lifespan)
    application.add_middleware(
        CORSMiddleware,
        allow_origins=[origin.strip() for origin in settings.cors_origins.split(",")],
        allow_methods=["*"],
        allow_headers=["*"],
    )
    application.include_router(router)

    @application.exception_handler(EngineError)
    async def engine_error(_: Request, exc: EngineError) -> JSONResponse:
        return JSONResponse(status_code=502, content={"detail": str(exc), "error": "engine"})

    @application.exception_handler(NotFoundError)
    async def not_found(_: Request, exc: NotFoundError) -> JSONResponse:
        return JSONResponse(status_code=404, content={"detail": str(exc), "error": "not_found"})

    @application.exception_handler(ConflictError)
    async def conflict(_: Request, exc: ConflictError) -> JSONResponse:
        return JSONResponse(status_code=409, content={"detail": str(exc), "error": "conflict"})

    return application


app = create_app()
