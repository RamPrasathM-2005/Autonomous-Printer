import os
import sys
from pathlib import Path
from contextlib import asynccontextmanager

ROOT_DIR = Path(__file__).resolve().parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

from fastapi import FastAPI, Request, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

from app.config.settings import settings
from app.config.database import engine
from app.db.base import Base
from app.services.storage_service import storage_service
from app.utils.errors import (
    AppException,
    app_exception_handler,
    validation_exception_handler,
    general_exception_handler,
)

from app.api.routes.auth import router as auth_router
from app.api.routes.documents import router as documents_router
from app.api.routes.print_servers import router as print_servers_router
from app.api.routes.orders import router as orders_router
from app.api.routes.payments import router as payments_router
from app.api.routes.agent import router as agent_router
from app.api.routes.maintenance import router as maintenance_router
from app.api.routes.kiosk import router as kiosk_router
from app.api.routes.sessions import router as sessions_router
from app.api.routes.admin import router as admin_router
from app.api.routes.departments import router as departments_router
from app.api.routes.reports import router as reports_router

def _sync_missing_columns():
    from app.db.migrate import sync_schema
    sync_schema(engine)

def _ensure_admin_user():
    if not settings.ADMIN_EMAIL or not settings.ADMIN_PASSWORD:
        return
    from app.config.database import SessionLocal
    from app.db.models.user import User, UserRole
    from app.config.security import hash_password, verify_password
    import logging
    logger = logging.getLogger("uvicorn.error")
    db = SessionLocal()
    try:
        admin_email = settings.ADMIN_EMAIL.strip().lower()
        admin = db.query(User).filter(User.email == admin_email).first()
        if not admin:
            admin = User(
                email=admin_email,
                full_name=settings.ADMIN_NAME or "Platform Administrator",
                password_hash=hash_password(settings.ADMIN_PASSWORD),
                role=UserRole.ADMIN,
                is_active=True
            )
            db.add(admin)
            db.commit()
            logger.info("Initialized administrator account from environment: %s", admin_email)
        else:
            changed = False
            if admin.role not in (UserRole.ADMIN, UserRole.SUPER_ADMIN):
                raise RuntimeError('Configured administrator email belongs to a customer. Resolve it with the explicit admin seed command.')
            if not admin.is_active:
                admin.is_active = True
                changed = True
            if not admin.password_hash or not verify_password(settings.ADMIN_PASSWORD, admin.password_hash):
                admin.password_hash = hash_password(settings.ADMIN_PASSWORD)
                changed = True
            if changed:
                db.commit()
                logger.info("Synchronized administrator credentials from environment: %s", admin_email)
    except Exception as e:
        logger.warning("Could not auto-sync admin user: %s", e)
        raise
    finally:
        db.close()


def _ensure_default_station():
    if not getattr(settings, 'DEFAULT_PRINT_SERVER_ID', '') or not getattr(settings, 'INTERNAL_AGENT_TOKEN', ''):
        return
    from app.config.database import SessionLocal
    from app.db.models.print_server import PrintServer, PrintServerStatus
    from app.config.security import hash_token
    import logging
    logger = logging.getLogger("uvicorn.error")
    db = SessionLocal()
    try:
        station_id = settings.DEFAULT_PRINT_SERVER_ID.strip()
        token_hash = hash_token(settings.INTERNAL_AGENT_TOKEN.strip())
        server = db.query(PrintServer).filter(PrintServer.id == station_id).first()
        if not server:
            server = PrintServer(
                id=station_id,
                name=getattr(settings, 'DEFAULT_PRINT_SERVER_NAME', None) or "Central Library Station",
                location=getattr(settings, 'DEFAULT_PRINT_SERVER_LOCATION', None) or "Main Campus Library Floor 1",
                device_token_hash=token_hash,
                status=PrintServerStatus.OFFLINE,
                is_enabled=True,
            )
            db.add(server)
            db.commit()
            logger.info("Initialized default print server station: %s", station_id)
        else:
            # Bootstrap only: preserve deliberate disablement and rotated tokens.
            logger.info("Preserved existing print server station: %s", station_id)
    except Exception as e:
        logger.warning("Could not auto-sync default print server: %s", e)
    finally:
        db.close()

@asynccontextmanager
async def lifespan(app: FastAPI):
    # Startup: ensure tables and storage dirs exist
    from app.utils.crypto import keyring
    keyring()
    Base.metadata.create_all(bind=engine)
    _sync_missing_columns()
    from app.services.security_migration import migrate_security_state
    from app.config.database import SessionLocal
    with SessionLocal() as db:
        migrate_security_state(db)
        from app.services.storage_budget import migrate_storage_budget
        migrate_storage_budget(db)
    _ensure_admin_user()
    _ensure_default_station()
    storage_service._ensure_directories()
    yield
    # Shutdown

is_production = settings.ENVIRONMENT.lower() in ("production", "prod")

app = FastAPI(
    title=settings.APP_NAME,
    description="Smart Self-Service Printing Platform FastAPI Backend",
    version="1.0.0",
    root_path=settings.ROOT_PATH,
    lifespan=lifespan,
    docs_url=None if is_production else "/docs",
    redoc_url=None if is_production else "/redoc",
    openapi_url=None if is_production else "/openapi.json",
)

from app.api.body_limit import RequestBodyLimit
app.add_middleware(RequestBodyLimit)

# CORS configuration: production accepts only configured origins.
cors_origins = settings.ALLOWED_ORIGINS if isinstance(settings.ALLOWED_ORIGINS, list) else [settings.ALLOWED_ORIGINS]


app.add_middleware(
    CORSMiddleware,
    allow_origins=cors_origins,
    allow_origin_regex=None,
    allow_credentials=True,
    allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type", "X-Customer-Session", "Idempotency-Key", "X-Station-ID", "X-Print-Simulation", "X-Razorpay-Signature"],
)


import time
import logging
request_logger = logging.getLogger("achuppori.requests")

@app.middleware("http")
async def log_requests_middleware(request: Request, call_next):
    from fastapi.responses import JSONResponse
    from app.api.browser_session import resolve_headers
    try:
        resolve_headers(request)
    except AppException as exc:
        return app_exception_handler(request, exc)
    maximum = (settings.MAX_UPLOAD_MB + 1) * 1024 * 1024
    length = request.headers.get('content-length')
    if length:
        try:
            if int(length) < 0 or int(length) > maximum:
                return JSONResponse(status_code=413, content={'error': 'REQUEST_TOO_LARGE', 'message': 'Request exceeds upload limit.'})
        except ValueError:
            return JSONResponse(status_code=400, content={'error': 'INVALID_CONTENT_LENGTH'})
    import uuid
    request_id = uuid.uuid4().hex
    start = time.time()
    method = request.method
    path = request.url.path

    try:
        response = await call_next(request)
        response.headers['X-Request-ID'] = request_id
        response.headers['X-Content-Type-Options'] = 'nosniff'
        response.headers['X-Frame-Options'] = 'DENY'
        response.headers['Referrer-Policy'] = 'no-referrer'
        response.headers['Content-Security-Policy'] = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval' https://checkout.razorpay.com; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https://*.razorpay.com; font-src 'self' data:; connect-src 'self' https://*.razorpay.com; frame-src https://*.razorpay.com https://*.razorpay.in; worker-src 'self' blob:; object-src 'none'; base-uri 'self'; frame-ancestors 'none'; form-action 'self' https://*.razorpay.com"
        response.headers['Permissions-Policy'] = 'camera=(self), microphone=(), geolocation=()'
        if is_production:
            response.headers['Strict-Transport-Security'] = 'max-age=31536000'
        if path.startswith('/api/'):
            response.headers['Cache-Control'] = 'no-store'
        duration_ms = (time.time() - start) * 1000
        request_logger.info("request id=%s method=%s path=%s status=%s duration_ms=%.1f", request_id, method, path, response.status_code, duration_ms)
        if path == "/" or path.endswith(".html") or path.endswith(".js") or "flutter" in path:
            response.headers["Cache-Control"] = "no-cache, no-store, must-revalidate"
            response.headers["Pragma"] = "no-cache"
            response.headers["Expires"] = "0"
        return response
    except Exception as e:
        from sqlalchemy.exc import OperationalError
        if isinstance(e, OperationalError):
            from app.utils.security_events import emit
            emit("database_contention")
        duration_ms = (time.time() - start) * 1000
        request_logger.error("request_failed method=%s path=%s error_type=%s", method, path, type(e).__name__)
        raise

# Exception handlers
app.add_exception_handler(AppException, app_exception_handler)
app.add_exception_handler(RequestValidationError, validation_exception_handler)
app.add_exception_handler(Exception, general_exception_handler)

# Routers
app.include_router(auth_router)
app.include_router(documents_router)
app.include_router(print_servers_router)
app.include_router(orders_router)
app.include_router(payments_router)
app.include_router(agent_router)
app.include_router(maintenance_router)
app.include_router(kiosk_router)
app.include_router(sessions_router)
app.include_router(admin_router)
app.include_router(departments_router)
app.include_router(reports_router)

from app.schemas.agent import AgentReleaseRequest
from app.db.session import get_db
from sqlalchemy.orm import Session
from fastapi import Depends

@app.get("/health", tags=["Health"])
def health_check():
    return {
        "status": "healthy",
        "app": settings.APP_NAME,
        "environment": settings.ENVIRONMENT
    }

@app.get("/local/status", include_in_schema=False)
@app.post("/local/release", include_in_schema=False)
@app.get("/local/job-status/{job_id}", include_in_schema=False)
def retired_hardware_proxy(job_id: str = ""):
    return JSONResponse(status_code=410, content={"error": "STATION_RELEASE_REQUIRED",
        "message": "Use the physical station touchscreen. Customer status is available through the order API."})

from fastapi.staticfiles import StaticFiles
from fastapi.responses import FileResponse

# APK download routes
downloads_dir = Path(__file__).resolve().parent.parent.parent / "downloads"

@app.get("/api/downloads/availability", tags=["Downloads"])
def apk_availability():
    return {"available": (downloads_dir / "achuppori.apk").is_file()}


@app.get("/api/downloads/apk", tags=["Downloads"], operation_id="download_apk_api")
def download_achuppori_apk():
    apk_file = downloads_dir / "achuppori.apk"
    if apk_file.exists():
        return FileResponse(
            path=str(apk_file),
            filename="achuppori.apk",
            media_type="application/vnd.android.package-archive"
        )
    raise AppException(
        status_code=status.HTTP_404_NOT_FOUND,
        error_code="APK_NOT_FOUND",
        message="Android APK file is not available."
    )

@app.get("/downloads/achuppori.apk", tags=["Downloads"], include_in_schema=False)
def download_achuppori_apk_direct():
    return download_achuppori_apk()


# Frontends directory paths
flutter_dist = Path(__file__).resolve().parent.parent.parent / "frontend" / "build" / "web"

# Mount Flutter Web customer client at root /
if flutter_dist.exists() and (flutter_dist / "index.html").exists():
    app.mount("/", StaticFiles(directory=str(flutter_dist), html=True), name="flutter-web")

if __name__ == "__main__":
    import uvicorn
    uvicorn.run("app.main:app", host=settings.HOST, port=settings.PORT, reload=False)
