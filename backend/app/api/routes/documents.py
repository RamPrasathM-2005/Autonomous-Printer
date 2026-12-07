from fastapi import APIRouter, Depends, UploadFile, File, status, Request
from app.api.customer_access import customer_access, identity
from sqlalchemy.orm import Session
from typing import List, Optional

from app.db.session import get_db
from app.db.models.document import Document, DocumentStatus
from app.schemas.document import DocumentUploadResponse, DocumentResponse
from app.schemas.common import MessageResponse
from app.services.document_service import document_service
from app.utils.errors import AppException

router = APIRouter(prefix="/api/documents", tags=["Documents"], dependencies=[Depends(customer_access)])

@router.post("/upload", response_model=DocumentUploadResponse, status_code=status.HTTP_201_CREATED)
async def upload_document(
    request: Request,
    file: UploadFile = File(...),
    db: Session = Depends(get_db)
):
    """
    Uploads a document under a verified customer user or guest session, throttled per owner.
    """
    from app.utils.rate_limit import auth_limiter

    session, user = identity(request, db)
    owner_key = f"user:{user.id}" if user else f"sess:{session}"
    auth_limiter.check(("doc-upload", owner_key), 60, 300, db=db)
    from app.config.settings import settings
    auth_limiter.check(("doc-upload-ip", request.client.host if request.client else "unknown"), settings.CAMPUS_UPLOAD_REQUESTS, 300, db=db)
    # Multipart parsing provides a measured size; failed inspections also consume budget.
    from app.config.settings import settings
    auth_limiter.check(("upload-bytes", owner_key), 512 * 1024 * 1024, 3600,
                       db=db, amount=file.size if file.size is not None else settings.MAX_UPLOAD_MB * 1024 * 1024)
    auth_limiter.check(("upload-bytes-ip", request.client.host if request.client else "unknown"),
                       settings.CAMPUS_UPLOAD_HOURLY_MB * 1024 * 1024, 3600, db=db,
                       amount=file.size if file.size is not None else settings.MAX_UPLOAD_MB * 1024 * 1024)
    doc = await document_service.process_and_save_upload(
        db=db,
        file=file,
        user_id=user.id if user else None,
        session_token=session
    )
    return DocumentUploadResponse(
        documentId=doc.id,
        originalFilename=doc.original_filename,
        pages=doc.page_count,
        size=doc.file_size,
        status=doc.status
    )

@router.get("/{document_id}", response_model=DocumentResponse)
def get_document_details(
    document_id: str,
    db: Session = Depends(get_db)
):
    doc = db.query(Document).filter(Document.id == document_id).first()

    if not doc or doc.status == DocumentStatus.DELETED:
        raise AppException(
            status_code=status.HTTP_404_NOT_FOUND,
            error_code="NOT_FOUND",
            message="Document not found."
        )

    from app.services.document_retention import require_document
    require_document(doc)
    return doc

@router.get("/{document_id}/preview")
def get_document_preview(
    document_id: str,
    page: int = 1,
    dpi: int = 120,
    db: Session = Depends(get_db)
):
    """
    Renders high-quality preview of PDF or image documents.
    Fast server-side rendering with PyMuPDF for all devices and web.
    """
    from fastapi.responses import Response, FileResponse
    from app.services.storage_service import storage_service
    dpi = max(36, min(dpi, 200))

    doc = db.query(Document).filter(Document.id == document_id).first()
    if not doc or doc.status == DocumentStatus.DELETED:
        raise AppException(
            status_code=status.HTTP_404_NOT_FOUND,
            error_code="NOT_FOUND",
            message="Document not found."
        )

    from app.services.document_retention import require_document
    require_document(doc)
    file_path = storage_service.resolve_storage_key(doc.storage_key)
    if not file_path.exists():
        raise AppException(
            status_code=status.HTTP_404_NOT_FOUND,
            error_code="FILE_NOT_FOUND",
            message="Document file not found on disk."
        )

    mime = (doc.mime_type or "").lower()
    if mime == "application/pdf" or file_path.suffix.lower() == ".pdf":
        import tempfile
        from pathlib import Path
        from app.utils.messages import message
        from app.utils.parser_sandbox import ParserBusyError, run_parser
        try:
            with tempfile.TemporaryDirectory(dir=storage_service.get_temp_dir()) as folder:
                output = Path(folder) / 'preview.png'
                run_parser({'operation': 'preview', 'path': file_path, 'page': page, 'dpi': dpi}, output)
                return Response(content=output.read_bytes(), media_type='image/png')
        except ParserBusyError:
            raise AppException(503, 'PREVIEW_BUSY', message('PREVIEW_BUSY'))
        except (ValueError, TimeoutError):
            raise AppException(413, 'PREVIEW_TOO_LARGE', 'Document cannot be rendered within processing limits.')
    else:
        return FileResponse(str(file_path), media_type=mime or "image/png")


@router.delete("/{document_id}", response_model=MessageResponse)
def delete_document(
    document_id: str,
    db: Session = Depends(get_db)
):
    doc = db.query(Document).filter(Document.id == document_id).with_for_update().populate_existing().first()

    if not doc:
        raise AppException(
            status_code=status.HTTP_404_NOT_FOUND,
            error_code="NOT_FOUND",
            message="Document not found."
        )

    if doc.status != DocumentStatus.ACTIVE:
        return MessageResponse(message="Document already scheduled for deletion.")
    from app.db.models.order import Order
    if doc.retention_hold or db.query(Order.id).filter_by(document_id=doc.id).first():
        raise AppException(409, "DOCUMENT_IN_USE", "This document belongs to an order.")
    doc.status = DocumentStatus.CLEANUP_PENDING
    db.commit()
    return MessageResponse(message="Document scheduled for deletion.")
