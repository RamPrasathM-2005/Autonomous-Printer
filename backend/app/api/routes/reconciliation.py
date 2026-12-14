"""Payment reconciliation for administrators."""
from datetime import date
from typing import Literal, Optional

from fastapi import APIRouter, Depends, File, Query, Response, UploadFile
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy.orm import Session

from app.api.dependencies import get_current_admin
from app.db.models.user import User
from app.db.session import get_db
from app.services import bank_statement, reconciliation_service, settlement_sync
from app.services.audit_service import audit_service
from app.utils.rate_limit import auth_limiter

router = APIRouter(prefix="/api/admin/reconciliation", tags=["Reconciliation"])


class MonthRequest(BaseModel):
    month: str


class BankCredit(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)
    credited_on: date
    reference: str = Field(min_length=4, max_length=255)


class IssueReview(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)
    key: str = Field(max_length=160)
    note: str = Field(min_length=4, max_length=255)


@router.get("")
def get_report(month: Optional[str] = None, admin: User = Depends(get_current_admin), db: Session = Depends(get_db)):
    report = reconciliation_service.build_report(db, month or settlement_sync.current_month())
    report["transaction_count"] = len(report.pop("transactions"))
    return report


@router.get("/transactions")
def get_transactions(month: str, state: Optional[Literal["BANK_VERIFIED", "SETTLED", "AWAITING", "ON_HOLD"]] = None,
                     offset: int = Query(0, ge=0), limit: int = Query(25, ge=1, le=100),
                     admin: User = Depends(get_current_admin), db: Session = Depends(get_db)):
    rows = [row for row in reconciliation_service.build_report(db, month)["transactions"]
            if state in (None, row["state"])]
    rows.sort(key=lambda row: row["at"], reverse=True)
    return {"items": rows[offset:offset + limit], "total": len(rows)}


@router.get("/export")
def export_report(month: str, admin: User = Depends(get_current_admin), db: Session = Depends(get_db)):
    content = reconciliation_service.export_workbook(reconciliation_service.build_report(db, month))
    audit_service.log(db, "RECONCILIATION_EXPORTED", user_id=admin.id, entity_type="Reconciliation",
                      entity_id=month, commit=True)
    return Response(content, media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                    headers={"Content-Disposition": f"attachment; filename=achuppori_reconciliation_{month}.xlsx"})


@router.post("/sync", status_code=202)
def request_sync(body: MonthRequest, admin: User = Depends(get_current_admin), db: Session = Depends(get_db)):
    auth_limiter.check("settlement-sync", limit=6, window=60, db=db)
    settlement_sync.request_sync(db, body.month, admin)
    return {"status": "QUEUED"}


@router.post("/statement")
async def upload_statement(file: UploadFile = File(...), admin: User = Depends(get_current_admin),
                           db: Session = Depends(get_db)):
    contents = await file.read(bank_statement.MAX_BYTES + 1)

    def process():
        auth_limiter.check(("bank-statement", admin.id), limit=10, window=300, db=db)
        return bank_statement.import_statement(db, contents, admin)
    return await run_in_threadpool(process)


@router.put("/settlements/{settlement_id}/bank", status_code=204)
def verify_settlement(settlement_id: str, body: BankCredit, admin: User = Depends(get_current_admin),
                      db: Session = Depends(get_db)):
    bank_statement.verify_settlement(db, settlement_id, body.credited_on, body.reference, admin)


@router.delete("/settlements/{settlement_id}/bank", status_code=204)
def clear_verification(settlement_id: str, admin: User = Depends(get_current_admin), db: Session = Depends(get_db)):
    bank_statement.clear_verification(db, settlement_id, admin)


@router.post("/reviews", status_code=204)
def review_issue(body: IssueReview, admin: User = Depends(get_current_admin), db: Session = Depends(get_db)):
    reconciliation_service.review_issue(db, body.key, body.note, admin)
