from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from panellingo.modules.translation.api.routes import router


def create_app() -> FastAPI:
    application = FastAPI()
    application.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_methods=["*"],
        allow_headers=["*"],
    )
    application.include_router(router)
    return application


app = create_app()
