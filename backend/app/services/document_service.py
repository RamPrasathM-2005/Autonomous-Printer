import os
import uuid
import tempfile
from pathlib import Path
from typing import Optional
from datetime import datetime, timezone
from fastapi import UploadFile, status
from sqlalchemy.orm import Session
from pypdf import PdfReader
from PIL import Image
import threading
from functools import wraps
from starlette.concurrency import run_in_threadpool

from app.config.settings import settings
from app.config.security import guest_owner
from app.db.models.document import Document, DocumentStatus
from app.utils.errors import AppException
from app.utils.crypto import compute_file_sha256
from app.utils.file_security import validate_file_content, generate_safe_filename
from app.services.storage_service import storage_service

_inspection_slots = threading.BoundedSemaphore(2)


def bounded_inspection(function):
    @wraps(function)
    def inspect(*args, **kwargs):
        if not _inspection_slots.acquire(blocking=False):
            raise AppException(429, "UPLOAD_BUSY", "Document processing is busy. Please try again shortly.")
        try:
            return function(*args, **kwargs)
        finally:
            _inspection_slots.release()
    return inspect

class DocumentService:
    @staticmethod
    @bounded_inspection
    def inspect_and_count_pages(file_path: Path, mime_type: str) -> int:
        from app.utils.parser_sandbox import run_parser
        try:
            return run_parser({'operation': 'inspect', 'path': Path(file_path), 'mime': mime_type})['pages']
        except (ValueError, TimeoutError):
            from app.utils.security_events import emit
            emit("parser_failed")
            raise AppException(400, 'INVALID_FILE', 'Document is invalid, contains active content, or exceeds processing limits.')

    @classmethod
    async def process_and_save_upload(cls, db, file, user_id=None, session_token=""):
        from app.services.storage_budget import reserve, release
        reservation = reserve(db, file.size, user_id, session_token)
        reservation_id = reservation.id
        try:
            return await cls._save_reserved_upload(db, file, user_id, session_token, reservation)
        except BaseException:
            db.rollback()
            from app.db.models.security_state import StorageReservation
            reservation = db.get(StorageReservation, reservation_id)
            if reservation and not db.get(Document, reservation.document_id):
                for key in (reservation.temp_key, reservation.storage_key):
                    if key:
                        storage_service.delete_file(key)
                release(db, reservation)
                db.commit()
            raise

    @classmethod
    async def _save_reserved_upload(
        cls,
        db: Session,
        file: UploadFile,
        user_id: Optional[int] = None,
        session_token: str = "",
        reservation=None
    ) -> Document:
        max_bytes = settings.MAX_UPLOAD_MB * 1024 * 1024
        temp_dir = storage_service.get_temp_dir()
        import shutil
        if shutil.disk_usage(temp_dir).free < max_bytes + 1024 * 1024 * 1024:
            raise AppException(503, 'STORAGE_FULL', 'Document storage is temporarily unavailable.')
        temp_file_path = storage_service.resolve_storage_key(reservation.temp_key)

        original_filename = file.filename or "unknown_document"
        total_size = 0
        header_bytes = b""

        try:
            with open(temp_file_path, "wb") as f_out:
                # Read first chunk to inspect magic bytes
                first_chunk = await file.read(4096)
                if not first_chunk:
                    raise AppException(
                        status_code=status.HTTP_400_BAD_REQUEST,
                        error_code="INVALID_FILE",
                        message="Uploaded file is empty."
                    )
                header_bytes = first_chunk
                total_size += len(first_chunk)
                f_out.write(first_chunk)

                # Read remaining chunks while enforcing file size limit
                while chunk := await file.read(65536):
                    total_size += len(chunk)
                    if total_size > max_bytes:
                        raise AppException(
                            status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                            error_code="FILE_TOO_LARGE",
                            message=f"File exceeds maximum upload size of {settings.MAX_UPLOAD_MB}MB."
                        )
                    f_out.write(chunk)
        except Exception as e:
            if temp_file_path.exists():
                temp_file_path.unlink()
            raise e

        # Validation and parsing share cleanup so rejected files never remain on disk.
        try:
            validated_mime, extension = validate_file_content(
                header_bytes=header_bytes, filename=original_filename, content_type=file.content_type)
            pages = await run_in_threadpool(cls.inspect_and_count_pages, temp_file_path, validated_mime)
        except Exception as e:
            if temp_file_path.exists():
                temp_file_path.unlink()
            raise e

        # Compute SHA-256 hash
        sha256_hash = compute_file_sha256(str(temp_file_path))

        # Generate unique storage details
        doc_id = reservation.document_id
        stored_filename = generate_safe_filename(extension)
        sub_folder = str(user_id) if user_id is not None else "public"
        storage_key = f"documents/{sub_folder}/{stored_filename}"

        reservation.storage_key = storage_key
        db.commit()

        # Atomically move temp file to user storage
        try:
            storage_service.save_file_atomically(temp_file_path, storage_key)
        except Exception as e:
            if temp_file_path.exists():
                temp_file_path.unlink()
            raise AppException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                error_code="STORAGE_ERROR",
                message="Failed to persist file in storage."
            )

        # Save metadata to DB
        document = Document(
            id=doc_id,
            user_id=user_id,
            session_token=guest_owner(session_token) if user_id is None and session_token else None,
            original_filename=original_filename,
            stored_filename=stored_filename,
            storage_key=storage_key,
            mime_type=validated_mime,
            file_size=total_size,
            sha256=sha256_hash,
            page_count=pages,
            status=DocumentStatus.ACTIVE,
            created_at=datetime.now(timezone.utc)
        )
        if total_size != reservation.amount:
            raise AppException(400, "UPLOAD_SIZE_CHANGED", "Upload size changed during processing.")
        db.add(document)
        reservation.state = "stored"
        db.commit()
        db.refresh(document)

        return document

document_service = DocumentService()
