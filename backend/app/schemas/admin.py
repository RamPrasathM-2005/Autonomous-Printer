from typing import List, Optional, Dict, Any, Literal
from pydantic import BaseModel, Field, ConfigDict, field_validator, EmailStr

class RecentPrintJob(BaseModel):
    id: str
    order_id: str
    document_name: str
    user_name: str
    user_email: Optional[str] = None
    department_id: Optional[int] = None
    department_name: str
    printer_name: str
    pages: int
    copies: int
    is_color: bool
    status: str
    created_at: str
    completed_at: Optional[str] = None
    error_message: Optional[str] = None

class DepartmentSummary(BaseModel):
    id: int
    code: str
    name: str
    users_count: int
    printers_count: int
    jobs_count: int
    pages_count: int

class AdminDashboardResponse(BaseModel):
    total_departments: int
    total_users: int
    total_printers: int
    total_print_jobs: int
    total_pages_printed: int
    successful_print_jobs: int
    failed_print_jobs: int
    color_pages: int
    bw_pages: int
    color_jobs: int
    bw_jobs: int
    success_rate: float
    recent_activity: List[RecentPrintJob]
    department_summary: List[DepartmentSummary]
    unavailable_printers: List[str] = []
    failed_today: int = 0

class AdminPrinterItem(BaseModel):
    id: str
    server_id: str
    server_name: Optional[str] = None
    server_status: str
    server_location: Optional[str] = None
    department_id: Optional[int] = None
    department_name: Optional[str] = None
    cups_printer_name: str
    display_name: str
    ip_address: Optional[str] = None
    protocol: str = "Socket"
    device_uri: Optional[str] = None
    model: Optional[str] = None
    location: Optional[str] = None
    description: Optional[str] = None
    supports_color: bool = True
    supports_duplex: bool = True
    is_enabled: bool = True
    is_active: bool = False
    printer_state: Optional[str] = None
    paper_state: Optional[str] = None
    last_heartbeat: Optional[str] = None
    total_jobs_count: int = 0
    created_at: str
    last_tested_at: Optional[str] = None
    test_status: str = "PENDING"
    test_message: Optional[str] = None
    has_mismatch: Optional[bool] = False
    health_detail: Optional[str] = None
    mismatch_details: Optional[str] = None
    # Why the printer is not validated or not ready; None when ready.
    status_reason_code: Optional[str] = None
    status_reason: Optional[str] = None
    # Current printer problems from the latest station report, e.g. PAPER_LOW.
    printer_alerts: List[str] = []

class PrinterInput(BaseModel):
    model_config = ConfigDict(extra="forbid", str_max_length=1024, str_strip_whitespace=True)

    @field_validator('cups_printer_name', check_fields=False)
    @classmethod
    def queue_name(cls, value):
        from app.utils.printer_security import validate_queue
        return validate_queue(value) if value is not None else value

    @field_validator('device_uri', check_fields=False)
    @classmethod
    def device(cls, value):
        from app.utils.printer_security import validate_uri
        if value:
            validate_uri(value)
        return value

    @field_validator('ip_address', check_fields=False)
    @classmethod
    def address(cls, value):
        from app.utils.printer_security import validate_address
        return validate_address(value) if value else value

class AdminPrinterCreate(PrinterInput):
    cups_printer_name: str
    display_name: str
    ip_address: Optional[str] = None
    protocol: str = "Socket"
    device_uri: Optional[str] = None
    server_id: str
    department_id: Optional[int] = None
    location: Optional[str] = None
    model: Optional[str] = None
    description: Optional[str] = None
    supports_color: bool = True
    supports_duplex: bool = True
    is_enabled: bool = True
    is_active: Optional[bool] = None

class AdminPrinterUpdate(PrinterInput):
    display_name: Optional[str] = None
    cups_printer_name: Optional[str] = None
    ip_address: Optional[str] = None
    protocol: Optional[str] = None
    device_uri: Optional[str] = None
    server_id: Optional[str] = None
    department_id: Optional[int] = None
    location: Optional[str] = None
    model: Optional[str] = None
    description: Optional[str] = None
    supports_color: Optional[bool] = None
    supports_duplex: Optional[bool] = None
    is_enabled: Optional[bool] = None
    is_active: Optional[bool] = None

class PrinterTestConnectionResponse(BaseModel):
    success: bool
    printer_id: str
    is_active: bool
    cups_exists: bool
    reachable: bool
    available: bool
    status: str
    message: str
    tested_at: str

class AdminDiscoveredPrinterItem(BaseModel):
    id: str
    server_id: str
    server_name: Optional[str] = None
    cups_printer_name: str
    ip_address: Optional[str] = None
    device_uri: Optional[str] = None
    reported_status: Optional[str] = None
    reported_jobs: Optional[str] = None
    first_seen: str
    last_seen: str

class AdminPrintAgentItem(BaseModel):
    id: str
    name: str
    location: Optional[str] = None
    department_id: Optional[int] = None
    department_name: Optional[str] = None
    hostname: Optional[str] = None
    ip_address: Optional[str] = None
    software_version: Optional[str] = None
    status: str
    is_enabled: bool
    last_heartbeat: Optional[str] = None
    printer_count: int = 0
    created_at: str

class AdminPrintAgentPairing(AdminPrintAgentItem):
    token: str


class AdminAgentCupsPrinterItem(BaseModel):
    cups_printer_name: str
    display_name: str
    device_uri: Optional[str] = None
    ip_address: Optional[str] = None
    status: str = "READY"
    is_mapped: bool = False

class AdminPrintAgentCreate(BaseModel):
    id: Optional[str] = None
    name: str
    location: Optional[str] = None
    department_id: Optional[int] = None
    hostname: Optional[str] = None
    ip_address: Optional[str] = None
    software_version: Optional[str] = None
    token: Optional[str] = Field(default=None, min_length=32, max_length=256)

class AdminPrintServerUpdate(BaseModel):
    name: Optional[str] = None
    status: Optional[str] = None
    location: Optional[str] = None
    department_id: Optional[int] = None
    hostname: Optional[str] = None
    ip_address: Optional[str] = None
    software_version: Optional[str] = None
    is_enabled: Optional[bool] = None


class AdminUserItem(BaseModel):
    id: int
    email: Optional[str] = None
    phone: Optional[str] = None
    full_name: Optional[str] = None
    roll_number: Optional[str] = None
    department_id: Optional[int] = None
    department_name: Optional[str] = None
    role: str
    is_active: bool
    total_orders: int = 0
    total_pages: int = 0
    total_spent: float = 0.0
    created_at: str

class AdminUserCreate(BaseModel):
    model_config = ConfigDict(extra="forbid", str_max_length=255, str_strip_whitespace=True)
    email: EmailStr
    full_name: str
    roll_number: Optional[str] = None
    department_id: Optional[int] = None
    role: Optional[Literal["USER", "ADMIN", "SUPER_ADMIN"]] = "USER"
    is_active: bool = True
    password: Optional[str] = Field(default=None, min_length=8, max_length=128)

class AdminUserUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid", str_max_length=255, str_strip_whitespace=True)
    full_name: Optional[str] = None
    email: Optional[EmailStr] = None
    roll_number: Optional[str] = None
    department_id: Optional[int] = None
    role: Optional[Literal["USER", "ADMIN", "SUPER_ADMIN"]] = None
    is_active: Optional[bool] = None
    password: Optional[str] = Field(default=None, min_length=8, max_length=128)


class PaginatedAdminUsersResponse(BaseModel):
    users: List[AdminUserItem]
    total: int
    page: int
    limit: int
    total_pages: int
    # Totals across every user matching the filters, not just this page.
    active_total: int = 0
    pages_printed_total: int = 0
    spent_total: float = 0.0

class AdminSystemSettings(BaseModel):
    app_name: str
    per_page_rate: float
    color_page_rate: float
    base_fee: float
    max_upload_mb: int
    release_code_refresh_hours: int
    max_otp_attempts: int
    max_print_retries: int
    heartbeat_timeout_seconds: int
    email_provider: str
    smtp_host: str
    smtp_user: str
    current_admin_email: str

class AdminSystemSettingsUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    per_page_rate: Optional[float] = Field(default=None, ge=0.01, le=1000, allow_inf_nan=False)
    color_page_rate: Optional[float] = Field(default=None, ge=0.01, le=1000, allow_inf_nan=False)
    base_fee: Optional[float] = Field(default=None, ge=0, le=1000, allow_inf_nan=False)
    max_upload_mb: Optional[int] = Field(default=None, ge=1, le=100)
    release_code_refresh_hours: Optional[int] = Field(default=None, ge=1, le=168)
    max_otp_attempts: Optional[int] = Field(default=None, ge=1, le=10)
    max_print_retries: Optional[int] = Field(default=None, ge=0, le=5)
    heartbeat_timeout_seconds: Optional[int] = Field(default=None, ge=15, le=600)

class AdminDatabaseStatusResponse(BaseModel):
    status: str
    database_url_masked: str
    environment: str
    latency_ms: float
    total_users: int
    total_departments: int
    total_printers: int
    total_orders: int
    total_print_jobs: int

class UserImportSummary(BaseModel):
    total_rows: int
    created: int
    updated: int
    failed: int
    errors: List[str] = Field(default_factory=list)


class AuditLogItem(BaseModel):
    id: int
    user_id: Optional[int] = None
    actor_type: str
    action: str
    entity_type: Optional[str] = None
    entity_id: Optional[str] = None
    meta_data: Optional[Dict[str, Any]] = None
    created_at: str

    model_config = ConfigDict(from_attributes=True)


