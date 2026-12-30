from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from sqlalchemy import text
from sqlalchemy.exc import OperationalError

from app.api import auth, cash, device_sync_access, devices, experience, offline_stock, products, sales, stock, store_conflicts, store_sync
from app.db import Db, make_engine
from app.errors import problem


def create_app(url: str | None = None) -> FastAPI:
    @asynccontextmanager
    async def lifespan(application: FastAPI):
        engine = make_engine(url)
        application.state.engine = engine
        try:
            yield
        finally:
            engine.dispose()

    application = FastAPI(title="QSM – Vente connectée", version="0.1.0", lifespan=lifespan)
    for router in (
        auth.router, experience.router, products.router, stock.router, cash.router, sales.router, devices.router,
        device_sync_access.router, offline_stock.router, store_sync.router, store_conflicts.router,
    ):
        application.include_router(router, prefix="/api/v1")

    @application.exception_handler(RequestValidationError)
    async def validation_error(_request: Request, error: RequestValidationError) -> JSONResponse:
        fields = [".".join(map(str, item["loc"])) for item in error.errors()]
        return JSONResponse(
            status_code=422,
            content={"detail": {"code": "INVALID_REQUEST", "message": "Données de la requête invalides.", "fields": fields}},
        )

    @application.get("/api/v1/health", tags=["État"])
    def health(db: Db):
        try:
            db.execute(text("SELECT 1"))
        except OperationalError as error:
            raise problem(503, "DATABASE_UNAVAILABLE", "La base de vente est indisponible.") from error
        return {"status": "ok"}

    return application


app = create_app()
