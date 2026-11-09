# Autonomous Printer (Achuppori): Software Architecture & Developer Handbook

**Document Version:** 2.4.0  
**Target Platform:** National Engineering College (Autonomous), Kovilpatti  
**Classification:** Technical Documentation & Engineering Onboarding Manual  
**Author:** Principal Software Architecture & Engineering Team  
**Last Updated:** November 2026  

---

## Table of Contents

1. [Executive Summary](#1-executive-summary)
2. [Business Workflow](#2-business-workflow)
3. [System Architecture](#3-system-architecture)
4. [Technology Stack](#4-technology-stack)
5. [Project Folder Structure](#5-project-folder-structure)
6. [Frontend Documentation](#6-frontend-documentation)
7. [Backend Documentation](#7-backend-documentation)
8. [Raspberry Pi Print Agent Documentation](#8-raspberry-pi-print-agent-documentation)
9. [Database Documentation](#9-database-documentation)
10. [End-to-End Request Flow](#10-end-to-end-request-flow)
11. [Module Documentation](#11-module-documentation)
12. [Design Patterns](#12-design-patterns)
13. [Configuration](#13-configuration)
14. [Security Architecture](#14-security-architecture)
15. [Deployment & Operations](#15-deployment--operations)
16. [Scalability & Reliability Analysis](#16-scalability--reliability-analysis)
17. [Debugging & Troubleshooting Guide](#17-debugging--troubleshooting-guide)
18. [Code Walkthrough](#18-code-walkthrough)
19. [Complete API Reference](#19-complete-api-reference)
20. [Future Architectural Roadmap](#20-future-architectural-roadmap)

---

## 1. Executive Summary

### 1.1 Project Purpose

Autonomous Printer (internally designated **Achuppori**, Tamil for "Printing Machine") is an automated, self-service campus printing and document management platform developed for National Engineering College (Autonomous), Kovilpatti. The system replaces centralized, manually operated reprography centers with an autonomous, distributed network of edge print stations deployed across academic departments and laboratories.

### 1.2 Business Problem Being Solved

Traditional campus reprography centers suffer from five structural operational bottlenecks:

1. **Queue Congestion:** High peak-hour demand (before morning classes, assignment deadlines, and examination cycles) causes long physical lines and student class tardiness.
2. **Malware Transmission via Removable Media:** The reliance on thumb drives and memory cards to deliver documents to shared lab computers creates severe campus malware infection vectors.
3. **Manual Cash Accounting Leakage:** Cash-based micropayments are prone to administrative discrepancies, lack auditability, and introduce friction for students without exact change.
4. **Restricted Operational Windows:** Reprography facilities are typically staffed only during standard business hours (09:00 to 17:00), leaving evening lab students and resident scholars without access to printing facilities.
5. **Lack of Institutional Consumption Visibility:** Academic leadership lacks real-time telemetry on paper consumption, toner depletion, department quotas, and equipment utilization metrics.

### 1.3 Target Users

| User Persona | Access Interface | Primary Capabilities |
| --- | --- | --- |
| **Students & Scholars** | Mobile Web Browser, Customer Portal, Android APK | Upload documents, configure print settings, make UPI/Netbanking payments, receive 6-digit release codes, inspect live queue status. |
| **Physical Print Station** | Touchscreen Kiosk (Raspberry Pi UI) | Enter 6-digit release PIN via on-screen virtual keypad, trigger immediate CUPS hardware spooling, receive print job completion feedback. |
| **Department Coordinators** | Admin Web Portal (Department View) | View department-specific print volume, track student document logs, monitor allocated department printer health. |
| **System Administrators** | Admin Web Portal (Platform Root) | Register and pair print stations, onboard network/USB printers, manage department cost centers, inspect financial reconciliation logs, export institutional audit reports. |

### 1.4 Key Features

- **Zero-Install Customer Interface:** Web client engineered in Flutter Web with responsive layouts for mobile and desktop viewports.
- **Passwordless Student Authentication:** Single-step authentication using institution email OTP verification (`@nec.edu.in`), eliminating stored credential risks.
- **Real-Time Print Engine & Options:** Live PDF page counting, image dimension verification, duplex long/short edge selection, color vs. grayscale toggling, and multi-copy spooling.
- **Automated Payment Gateway:** Native Razorpay integration supporting UPI QR codes, Google Pay, PhonePe, Paytm, debit/credit cards, and Netbanking.
- **Non-Expiring Order Release PINs:** Cryptographic 6-digit station release codes that remain active until collected by the student, preventing premature timeouts during busy lab sessions.
- **Decoupled Outbound Edge Print Agent:** Python Flask daemon executing on Raspberry Pi 3 Model B nodes, interfacing directly with the local Common Unix Printing System (CUPS) daemon.
- **Physical Touchscreen Kiosk UI:** Station-resident interface providing on-screen touch keypad, live hardware availability indicators, and instant job release.
- **Self-Healing Spooler Monitoring:** Automated CUPS queue monitoring, IP mismatch detection, print job recovery after power cycles, and temp file garbage collection.
- **Asynchronous Reconciliation Worker:** Dedicated background process managing transactional email outbox delivery, payment reconciliation, and automated document storage cleanup.
- **Enterprise Reporting:** Automated report compilation delivering department-wise summaries, user demographics, printer utilization curves, Excel exports via OpenPyXL, and PDF exports via ReportLab.

### 1.5 High-Level Architecture Overview

Achuppori utilizes a distributed, hybrid edge-cloud architecture that decouples cloud ordering from edge printer hardware.

```mermaid
flowchart TD
    subgraph ClientLayer["Client Layer"]
        MobileClient["Student Mobile Browser"]
        DesktopClient["Desktop Web Portal"]
        AndroidApp["Achuppori Android APK"]
    end

    subgraph CentralServer["Central Campus Server (nec.edu.in/achuppori)"]
        ReverseProxy["Apache HTTPD Reverse Proxy"]
        FastAPIServer["FastAPI Core Application Container"]
        AsyncWorker["Async Reconciliation & Storage Worker"]
        MySQL[(MySQL 8.0 Enterprise Database)]
        LocalStorage[("Secured Document Spool Storage")]
    end

    subgraph EdgeStation["Department Edge Station (Raspberry Pi 3 Model B)"]
        KioskBrowser["Chromium Kiosk (Localhost 127.0.0.1:5001)"]
        PrintAgent["Flask Print Agent Daemon"]
        JobPoller["JobPoller & Recovery Worker"]
        CUPSServer["CUPS Spooler (ipp:// or socket://)"]
    end

    subgraph HardwareLayer["Reprography Hardware"]
        PrinterUnit["HP / Canon Network or USB Laser Printer"]
    end

    ClientLayer -->|HTTPS Request| ReverseProxy
    ReverseProxy -->|Proxy Pass 127.0.0.1:8010| FastAPIServer
    FastAPIServer --> MySQL
    FastAPIServer --> LocalStorage
    AsyncWorker --> MySQL
    AsyncWorker --> LocalStorage

    PrintAgent -->|Outbound HTTPS Long-Poll & Heartbeat| ReverseProxy
    KioskBrowser -->|Local Loopback HTTP /local/release| PrintAgent
    JobPoller -->|Authenticated Spool Fetch| FastAPIServer
    JobPoller -->|pycups Driver Call| CUPSServer
    CUPSServer -->|Raw 9100 / IPP 631| PrinterUnit
```

---

## 2. Business Workflow

The Achuppori platform coordinates several interrelated business workflows: student document submission, cryptographic release code generation, payment settlement, kiosk document retrieval, printer health monitoring, and administrative reporting.

### 2.1 The Student Print Journey

```mermaid
sequenceDiagram
    autonumber
    actor Student as Student (Mobile / Browser)
    participant Web as Flutter Web Portal
    participant API as FastAPI Backend
    participant DB as MySQL Database
    participant RZP as Razorpay Gateway
    participant Kiosk as Station Kiosk (Raspberry Pi)
    participant CUPS as CUPS Print Spooler
    participant HW as Physical Printer

    Student->>Web: Opens https://nec.edu.in/achuppori
    Student->>Web: Uploads PDF / Image Document
    Web->>API: POST /api/documents/upload (Multipart Form)
    API->>API: Validate Magic Bytes, File Size, Page Count
    API->>DB: Store Document Record (Status: ACTIVE)
    API-->>Web: Return doc_id, page_count, storage_key

    Student->>Web: Selects Print Settings (Copies, Color, Duplex, Station)
    Web->>API: POST /api/orders (OrderCreateRequest)
    API->>API: Authoritative Price Calculation (PricingService)
    API->>DB: Insert Order Record (Status: CREATED)
    API-->>Web: Return Order Confirmation & Calculated Amount

    Student->>Web: Clicks "Proceed to Payment"
    Web->>API: POST /api/payments/create (order_id)
    API->>RZP: Create Order (amount, currency, notes)
    RZP-->>API: Return razorpay_order_id
    API->>DB: Insert Payment Record (Status: PENDING)
    API-->>Web: Return Payment Parameters (key_id, razorpay_order_id)

    Student->>Web: Completes UPI / Netbanking Checkout
    Web->>API: POST /api/payments/verify (Signature, payment_id)
    API->>API: Verify HMAC-SHA256 Signature
    API->>DB: Update Payment (Status: CAPTURED)
    API->>DB: Update Order (Status: WAITING_FOR_OTP)
    API->>API: Generate 6-Digit Cryptographic Release PIN
    API->>DB: Insert OTP Record & Store Hash
    API-->>Web: Return Release PIN & Success Screen

    Student->>Kiosk: Walks to Station & Types 6-Digit PIN
    Kiosk->>API: POST /api/agent/release (Bearer StationToken, OTP)
    API->>DB: Verify OTP Hash, Target Station, Order State
    API->>DB: Atomically Transition Order to PRINTING
    API-->>Kiosk: Return job_id, storage_key, print_settings

    Kiosk->>API: GET /api/agent/documents/{storage_key}
    API-->>Kiosk: Return Document Binary Payload
    Kiosk->>CUPS: Submit Spool Job (lp / pycups Connection)
    CUPS->>HW: Raw Port 9100 / IPP Socket Transfer
    HW-->>Kiosk: Pages physically ejected
    Kiosk->>API: POST /api/agent/jobs/{job_id}/status (COMPLETED)
    API->>DB: Update Order & Job Status to COMPLETED
    API->>DB: Mark Document for Cleanup (CLEANUP_PENDING)
```

### 2.2 OTP Generation and Release Security Model

To prevent interception or guessing:
1. When payment captures successfully, `OTPService.generate_and_store_otp()` invokes `generate_secure_otp()`, utilizing Python's `secrets.choice()` over digits `0-9` to generate an unpredictable 6-digit string.
2. The system checks all active orders and their secondary printer assignments to ensure that no two currently queued orders share the same 6-digit PIN across the entire campus.
3. The plain-text OTP is hashed via SHA-256 and stored in `otps.otp_hash`.
4. To allow the student to view their OTP on the web portal without compromising the database in an unprivileged SQL dump, the plaintext value is symmetrically encrypted using Fernet (`AES-128-CBC` with HMAC-SHA256 authenticated encryption) derived from `settings.JWT_SECRET_KEY` and saved in `otps.encrypted_value`.
5. When the student types the OTP into the touchscreen, the Print Agent submits the digits over TLS to `/api/agent/release`. The backend hashes the input and executes a constant-time comparison against the stored hash.

### 2.3 Payment Reconciliation and Auto-Refund Flow

If a print job fails due to unrecoverable hardware failure (such as an empty paper tray, mechanical jam, or damaged heating element) or if an order expires:
1. The print agent reports status `FINAL_FAILED` with an error code (such as `OUT_OF_PAPER` or `CUPS_TIMEOUT`).
2. `JobService.update_job_status()` marks the order as `FAILED`.
3. The system immediately invokes `RefundService.create_refund()`, creating a record in `refunds` with status `PENDING`.
4. The background process `backend/app/worker.py` invokes `RefundService.reconcile_pending()`.
5. The worker calls the Razorpay API endpoint `/v1/payments/{payment_id}/refund` with the exact captured amount.
6. Once confirmed by the gateway, the refund status is updated to `PROCESSED`, the order status transitions to `REFUNDED`, and a confirmation email is queued in `email_notifications`.

### 2.4 Administrative and Departmental Workflows

Administrators and department coordinators manage the system via `/admin`:
- **Station Onboarding:** Administrators create station records (`PRINT-SERVER-001`), generating a high-entropy 32-byte secret token. The token's SHA-256 hash is saved in `print_servers.device_token_hash`.
- **Printer Pairing:** The station agent automatically discovers local USB and network printers via CUPS, broadcasting metadata during heartbeats. The administrator can click "Bind" to attach a discovered printer to an academic department.
- **Connection Testing:** Administrators trigger a remote test print or ping test via `POST /api/print-servers/{id}/printers/{printer_id}/test`. The backend commands the edge agent to verify TCP port 9100/631 socket reachability before approving the printer for student routing.

---

## 3. System Architecture

### 3.1 Distributed Component Topology

```mermaid
graph TB
    subgraph External["External Network & Student Clients"]
        ExtBrowser["Student Device (Chrome / Safari / Firefox)"]
        ExtAndroid["Android Native Application"]
        ExtRazorpay["Razorpay Cloud Payments Engine"]
        ExtSMTP["Google Workspace SMTP Server"]
    end

    subgraph CollegeDMZ["College Edge Server (nec.edu.in)"]
        ApacheProxy["Apache HTTPD 2.4 (VirtualHost /achuppori)"]
        
        subgraph DockerEnv["Docker Container (Host Network: 127.0.0.1:8010)"]
            FastAPICore["FastAPI ASGI Application (Uvicorn Worker)"]
            WorkerProcess["Async Reconciliation Worker (Python Process)"]
        end

        MySQLInstance[("MySQL 8.0 Relational Database")]
        FileSpoolDir[("Spool Storage: /var/achuppori/storage/")]
    end

    subgraph DepartmentSubnet["Department Laboratory Local Network"]
        subgraph PiStation["Print Agent Node (Raspberry Pi 3 Model B)"]
            AgentFlask["Flask Daemon (Port 5001)"]
            LocalKiosk["Chromium Web Browser (Full Screen Kiosk)"]
            PollerThread["Background Job Poller Thread"]
            HeartbeatThread["Background Heartbeat Thread"]
            CUPSDaemon["CUPS Spooler Daemon"]
            LocalJournal[("Local File Journal (state/)")]
        end

        PhysicalPrinter["Department Network / USB Printer"]
    end

    ExtBrowser -->|HTTPS 443| ApacheProxy
    ExtAndroid -->|HTTPS 443| ApacheProxy
    FastAPICore -->|Webhook / REST API| ExtRazorpay
    WorkerProcess -->|TLS Port 587| ExtSMTP

    ApacheProxy -->|ProxyPass /achuppori/api/ -> :8010/achuppori/api/| FastAPICore
    ApacheProxy -->|Static Mount /achuppori/ -> Flutter Build| ApacheProxy

    FastAPICore -->|SQLAlchemy Connection Pool| MySQLInstance
    FastAPICore -->|Atomic POSIX I/O| FileSpoolDir
    WorkerProcess -->|SQLAlchemy Session| MySQLInstance
    WorkerProcess -->|Garbage Collection Unlink| FileSpoolDir

    LocalKiosk -->|Local Loopback 127.0.0.1:5001| AgentFlask
    AgentFlask --> LocalJournal

    PollerThread -->|Outbound HTTPS Long-Poll :443| ApacheProxy
    HeartbeatThread -->|Outbound HTTPS Heartbeat :443| ApacheProxy
    PollerThread -->|Stream File Chunk Download| FastAPICore

    PollerThread -->|libcups C-API / pycups| CUPSDaemon
    CUPSDaemon -->|Raw Socket 9100 / IPP 631| PhysicalPrinter
```

### 3.2 Communication Boundaries and Network Isolation

A primary architectural requirement is security in an academic environment:
1. **Zero Inbound Punching:** Raspberry Pi stations reside on internal department subnets behind firewalls and NAT. The central server never opens inbound TCP connections to the stations.
2. **Strictly Outbound TLS:** All station-to-server traffic is initiated outbound by the Raspberry Pi over HTTPS (port 443) to `https://nec.edu.in/achuppori/api/`.
3. **Loopback Protection for Kiosk Operations:** The local PIN release endpoint `/local/release` on the Raspberry Pi inspects `request.remote_addr` using Python's `ipaddress.is_loopback` module. Inbound requests from any remote IP address are immediately rejected with HTTP 403 Forbidden.

---

## 4. Technology Stack

### 4.1 Comprehensive Technology Evaluation

| Component | Technology | Rationale & Why Chosen | Trade-offs & Limitations | Alternative Considered | Project Usage |
| --- | --- | --- | --- | --- | --- |
| **Backend Framework** | **FastAPI 0.115+** | Native asynchronous concurrency, high throughput, automated OpenAPI 3.0 documentation, and strict schema validation with Pydantic v2. | Requires ASGI server (Uvicorn); asynchronous database operations require strict threadpool isolation for blocking file I/O. | Django REST Framework, Flask | Implements the entire core API in `backend/app/`. |
| **Frontend Framework** | **Flutter 3.19+ (Dart)** | Unified single codebase for Web, Android APK, and administrative dashboard; high-fidelity UI rendering via Skia/Canvaskit. | Large initial JavaScript/WASM bundle size (~2.5 MB) compared to lightweight React; requires careful base-href configuration for subpaths. | React, Vue.js, Svelte | Client application, kiosk displays, and admin dashboard in `frontend/lib/`. |
| **Edge Agent Runtime** | **Flask 3.0+ (Python 3.12)** | Lightweight footprint, low memory consumption on resource-constrained Raspberry Pi 3 Model B (1GB RAM), battle-tested reliability for micro-services. | Synchronous WSGI design requires dedicated background worker threads (`threading.Thread`) for asynchronous polling. | Node.js, Go, Rust | Edge agent daemon in `print-agent/app/`. |
| **Print Subsystem** | **CUPS (Common Unix Printing System)** | Industry-standard Linux printing system, broad PPD driver support, native IPP and AppSocket (JetDirect) protocols. | Spooler can enter error states when USB physical cables are disconnected; requires watchdog restarts. | Direct TCP socket streaming | Local hardware spooler on Raspberry Pi nodes. |
| **Relational Database** | **MySQL 8.0 & SQLite** | MySQL provides robust ACID transactions, `FOR UPDATE` row locking, and institutional scalability; SQLite provides zero-config local development. | Schema migrations must maintain syntax compatibility across both database dialects (such as datetime formats and JSON fields). | PostgreSQL | Database models in `backend/app/db/models/`. |
| **Payment Gateway** | **Razorpay API** | Market leader for Indian higher education payments, native UPI deep-linking, automatic webhook verification. | Gateway downtime blocks instant orders; requires asynchronous background refund fallback. | Cashfree, Stripe, PayU | Payment processing in `backend/app/services/payment_service.py`. |
| **PDF Processing Engine** | **PyPDF & Pillow** | Pure-Python PDF parsing, page counting, and raster validation without external C-dependency overhead (such as Poppler). | Slower on 500+ page documents; mitigated by bounded inspection semaphores. | pdfplumber, pdf2image | Document inspection in `backend/app/services/document_service.py`. |
| **Reporting Engines** | **ReportLab & OpenPyXL** | Native programmatic generation of multi-page PDF documents and styled XLSX spreadsheets with cell borders, fills, and formulas. | Complex layout coordinates in ReportLab; requires rigid page templates. | WeasyPrint, Pandas | Report generation in `backend/app/services/export_service.py`. |
| **Reverse Proxy** | **Apache HTTPD 2.4** | Established institutional standard on college servers, robust `mod_proxy` and `mod_rewrite` modules. | Complex configuration syntax compared to modern proxies. | Nginx, Caddy, Traefik | Production server gateway at `https://nec.edu.in/achuppori`. |
| **Process Supervision** | **Systemd & Docker** | Native Linux service supervision, automatic restart on failure, resource limits, and log capture via journald. | Docker host networking required on Ubuntu server for seamless reverse proxy communication. | PM2, Supervisord | Server and Pi background service management. |

---

## 5. Project Folder Structure

### 5.1 Repository Hierarchy Overview

```text
Autonomous-Printer/
├── backend/                  # Central FastAPI Backend Service
│   ├── app/
│   │   ├── api/              # API Endpoints, Dependencies, Route Handlers
│   │   │   ├── routes/       # Modular route definitions (orders, payments, admin, etc.)
│   │   │   ├── customer_access.py # Session resolution and anonymous tracking
│   │   │   └── dependencies.py    # Authentication and RBAC dependency injectors
│   │   ├── config/           # Pydantic Settings, DB Engine, Security Utilities
│   │   ├── db/               # SQLAlchemy Base, Migrations, Seed Scripts
│   │   │   └── models/       # 17 Relational Database Table Models
│   │   ├── schemas/          # Pydantic v2 Request/Response Validation Models
│   │   ├── services/         # Business Logic Singletons (Order, Payment, OTP, Report)
│   │   ├── utils/            # Cryptography, File Security, Errors, State Machine
│   │   ├── main.py           # FastAPI Application Entry Point & Lifespan Hooks
│   │   └── worker.py         # Background Reconciliation & Purge Process
│   ├── tests/                # Pytest Test Suite (131 automated unit/integration tests)
│   └── requirements.txt      # Python dependencies
├── frontend/                 # Flutter Cross-Platform Web & Mobile Client
│   ├── lib/
│   │   ├── config/           # Theme definitions, API base URL resolution
│   │   ├── models/           # Dart Data Models (Document, Order, Payment, PrintServer)
│   │   ├── screens/          # Customer Screens (Upload, Options, Payment, OTP)
│   │   │   └── admin/        # Admin Screens (Dashboard, Printers, Reports, Settings)
│   │   ├── services/         # API Clients, Token Storage, Razorpay JS Bindings
│   │   ├── utils/            # Web Download Helpers, Platform Stubs
│   │   ├── widgets/          # Reusable UI Components, Steppers, Docks, Previewers
│   │   └── main.dart         # Flutter Application Entry Point & Route Table
│   ├── test/                 # Flutter Widget & Unit Tests (54 automated tests)
│   └── pubspec.yaml          # Flutter package definitions
├── print-agent/              # Edge Daemon Running on Raspberry Pi Nodes
│   ├── app/
│   │   ├── routes/           # Health, Local Kiosk, and Spooler Endpoints
│   │   ├── services/         # Job Poller, CUPS Wrapper, Monitor, Journal
│   │   ├── static/           # Kiosk Touchscreen Styles, Logos, Virtual Keypad Script
│   │   ├── templates/        # kiosk.html Jinja2 Touchscreen View
│   │   ├── utils/            # Logging, Error Definitions
│   │   ├── config.py         # Agent Configuration and Environment Loader
│   │   └── main.py           # Flask Daemon Entry Point and Signal Trap
│   ├── deploy/               # Systemd unit files and automated Pi setup scripts
│   └── tests/                # Agent Unit Tests (52 automated tests)
├── deploy/                   # Deployment Configurations
│   ├── apache/               # Apache HTTPD virtual host and subpath configs
│   ├── docker/               # Dockerfile, Compose file, management CLI wrapper
│   ├── nginx/                # Nginx reverse proxy configuration
│   └── systemd/              # Production systemd service definitions
├── scripts/                  # Operational Automation Scripts
│   ├── backup_production.py  # Production database and file spool backup script
│   ├── package_deployment.py # Workstation release compiler and packager
│   ├── pair_college_agent.py # Automated agent-station registration utility
│   ├── restore_production.py # Disaster recovery backup restore script
│   └── verify_station_flow.py # End-to-end integration test runner
└── docs/                     # Operational Manuals, Guides, and Handbooks
```

---

## 6. Frontend Documentation

### 6.1 Architecture & State Management

The frontend is built using Flutter 3.19+ and adheres to a reactive, component-driven architecture.
- **Routing:** Configured declaratively in `frontend/lib/main.dart` with fallback pattern matching in `onGenerateRoute` to handle subpath navigation (`/achuppori/#/admin`).
- **State Management:** Employs a decoupled Service-Store pattern. Singleton services (`CustomerAuthService`, `AdminAuthService`, `SessionStore`) manage reactive authentication state, while individual screens use Flutter's native `StatefulWidget` lifecycle for localized UI state (upload progress, page selection, payment dialogs).
- **Subpath Normalization:** `ApiConfig.init()` automatically parses the browser window location (`Uri.base`) to detect whether the application is hosted at root `/` or behind the college subpath `/achuppori/`, dynamically configuring API request endpoints without hardcoding hostnames.

### 6.2 Screen Inventory & Customer Flow

```mermaid
graph LR
    UploadScreen["1. UploadScreen<br/>(Drag-and-Drop / Browse)"]
    EditorScreen["2. DocumentEditorScreen<br/>(Canvas / Page Verification)"]
    OptionsScreen["3. PrintOptionsScreen<br/>(Copies, Color, Duplex, Station)"]
    SummaryScreen["4. OrderSummaryScreen<br/>(Authoritative Price Breakdown)"]
    PaymentScreen["5. PaymentScreen<br/>(Razorpay Modal Trigger)"]
    ReleaseScreen["6. OtpReleaseScreen<br/>(6-Digit PIN Display & Directions)"]

    UploadScreen --> EditorScreen
    EditorScreen --> OptionsScreen
    OptionsScreen --> SummaryScreen
    SummaryScreen --> PaymentScreen
    PaymentScreen --> ReleaseScreen
```

1. **`UploadScreen` (`frontend/lib/screens/upload_screen.dart`):** The primary student entry point. Features drag-and-drop file ingestion (via web HTML5 DOM drop listeners), size validation, and direct upload streaming to `/api/documents/upload`.
2. **`DocumentEditorScreen` (`frontend/lib/screens/document_editor_screen.dart`):** Allows students to verify page ordering, inspect document metadata, and review page limits.
3. **`PrintOptionsScreen` (`frontend/lib/screens/print_options_screen.dart`):** Interactive controls for copies, page ranges (`1-5`, `odd`, `even`), paper sizes (A4, A5, Legal), color selection (Grayscale vs. Color), and duplex toggles. Dynamically queries active stations and printers via `ApiService.getPrintServers()`.
4. **`OrderSummaryScreen` (`frontend/lib/screens/order_summary_screen.dart`):** Calls `POST /api/orders` to lock in the authoritative server-side quote and displays cost breakdowns before payment.
5. **`PaymentScreen` (`frontend/lib/screens/payment_screen.dart`):** Bridges Dart with the Razorpay JavaScript SDK (`checkout.js`) on Web via conditional platform imports (`razorpay_platform_web.dart`), opening the official Razorpay checkout modal.
6. **`OtpReleaseScreen` (`frontend/lib/screens/otp_release_screen.dart`):** Displays the non-expiring 6-digit cryptographic PIN, station location directions, and a live polling indicator for physical collection.
7. **`AdminDashboardScreen` (`frontend/lib/screens/admin/admin_dashboard_screen.dart`):** Executive administrative portal displaying 24-hour print volumes, active station health badges, recent job journals, and quick action navigation.
8. **`PrintersScreen` (`frontend/lib/screens/admin/printers_screen.dart`):** Lists registered printers, detected CUPS queues, static IP assignments, and provides an instant "Test Connection" trigger button.
9. **`ReportsScreen` (`frontend/lib/screens/admin/reports_screen.dart`):** Administrative analytics dashboard with date filters, department breakdowns, user consumption rankings, and one-click Excel/PDF download triggers.

---

## 7. Backend Documentation

### 7.1 Architecture & Lifespan Management

The backend is built on FastAPI and Uvicorn, structured as a layered enterprise architecture:
- **Routers (`backend/app/api/routes/`):** HTTP request termination, payload deserialization, and status code mapping.
- **Dependencies (`backend/app/api/dependencies.py`):** Inversion of control, database session injection, and JWT/Token authentication.
- **Services (`backend/app/services/`):** Pure business logic, pricing math, cryptographic operations, and hardware orchestration.
- **Models (`backend/app/db/models/`):** SQLAlchemy ORM entities representing the database schema.
- **Schemas (`backend/app/schemas/`):** Pydantic v2 data models enforcing strict contract validation.

```python
# Lifespan Hook in backend/app/main.py
@asynccontextmanager
async def lifespan(app: FastAPI):
    # 1. Initialize database schema
    Base.metadata.create_all(bind=engine)
    # 2. Sync missing columns without dropping tables
    _sync_missing_columns()
    # 3. Ensure root administrator credentials exist
    _ensure_admin_user()
    # 4. Ensure default library print station is registered
    _ensure_default_station()
    # 5. Initialize secure spool and temporary storage directories
    storage_service._ensure_directories()
    yield
    # Shutdown routines
```

### 7.2 Service Layer Catalog

1. **`DocumentService`:** Inspects uploaded files using PyPDF and Pillow, enforces size limits (50 MB), verifies magic bytes, extracts page counts, and saves files atomically. Uses a `BoundedSemaphore(2)` to prevent PDF decompression attacks (zip-bombs) from exhausting server memory.
2. **`PricingService`:** Validates page ranges (including `odd`, `even`, and custom intervals like `1-4,7`), preventing out-of-bounds references, and applies standard rates (such as 2.00 INR for monochrome, 10.00 INR for color).
3. **`OrderService`:** Manages order lifecycles, maps customer sessions, verifies station printer assignments, and maintains ACID state transitions.
4. **`PaymentService`:** Interfaces with the Razorpay API, generates HMAC-SHA256 signatures, verifies payment webhooks, and triggers automated job release upon payment capture.
5. **`OTPService`:** Generates non-colliding 6-digit cryptographic PINs, handles SHA-256 hashing and Fernet encryption, and validates physical keypad submissions with rate-limiting protection.
6. **`JobService`:** Orchestrates print jobs, claims jobs atomically using conditional SQL updates to prevent race conditions across parallel pollers, and handles failure retries.
7. **`PrinterAvailabilityService`:** Evaluates real-time printer readiness by checking station heartbeat timestamps, CUPS printer states, and paper sensor flags.
8. **`ReportService`:** Aggregates multi-table analytics queries across departments, users, printers, and time windows.
9. **`ExportService`:** Compiles binary XLSX workbooks with OpenPyXL and multi-page formatted PDF reports with ReportLab.
10. **`StorageService`:** Manages disk storage paths, ensures strict file permissions, and handles atomic file moves.
11. **`CleanupService`:** Identifies expired documents and completed job spools, unlinking them from disk to maintain disk hygiene.

---

## 8. Raspberry Pi Print Agent Documentation

### 8.1 Architecture & Threading Model

The Print Agent (`print-agent/app/main.py`) is an autonomous edge daemon deployed on a Raspberry Pi 3 Model B (running Raspberry Pi OS / Debian Linux). It operates three coordinated threads:

```mermaid
flowchart TD
    subgraph AgentProcess["Flask Print Agent Process"]
        MainThread["Main Thread (Flask Web Server :5001)"]
        KioskRoutes["/local/release & /local/status"]
        
        HeartbeatThread["HeartbeatThread (Daemon)"]
        JobPollerThread["JobPollerThread (Daemon)"]
        ExecWorker["ExecWorker-job_xxx (Dynamic Thread)"]
    end

    subgraph BackendAPI["Central FastAPI Server"]
        HeartbeatEndpoint["POST /api/agent/heartbeat"]
        PollEndpoint["GET /api/agent/jobs"]
        ClaimEndpoint["POST /api/agent/jobs/{id}/claim"]
        DocDownload["GET /api/agent/documents/{key}"]
        StatusEndpoint["POST /api/agent/jobs/{id}/status"]
    end

    subgraph Hardware["Local Edge Hardware"]
        Touchscreen["Station Touchscreen UI (Chromium)"]
        CUPSQueue["CUPS Spooler (/var/spool/cups)"]
    end

    Touchscreen -->|Enters 6-Digit PIN| KioskRoutes
    MainThread -->|Spawns| HeartbeatThread
    MainThread -->|Spawns| JobPollerThread

    HeartbeatThread -->|Every 15s + Backoff| HeartbeatEndpoint
    JobPollerThread -->|Every 3s Long Poll| PollEndpoint
    
    KioskRoutes -->|Validates PIN| ExecWorker
    JobPollerThread -->|Released Job Detected| ExecWorker

    ExecWorker -->|1. Conditional Atomic Claim| ClaimEndpoint
    ExecWorker -->|2. Stream Spool File| DocDownload
    ExecWorker -->|3. Submit via pycups| CUPSQueue
    ExecWorker -->|4. Final Telemetry Update| StatusEndpoint
```

### 8.2 Execution Sequences

1. **Station Heartbeat Loop (`_heartbeat_loop`):**
   - Wakes every 15 seconds (configured via `HEARTBEAT_INTERVAL_SECONDS`).
   - Queries `printer_monitor.get_printer_status()` to inspect CUPS printer states and paper levels.
   - Discovers connected USB and network printers via `cups_service.get_detected_printers()`.
   - Dispatches `POST /api/agent/heartbeat` with the station Bearer token.
   - If the network is unavailable, backs off exponentially up to 60 seconds.

2. **Job Poller Loop (`_poll_loop`):**
   - Polls `GET /api/agent/jobs` every 3 seconds for orders that have been paid and released.
   - Employs an in-memory deduplication set (`self.processing_jobs`) protected by a `threading.Lock`.
   - When a job is detected, enqueues it and launches a dedicated execution worker thread (`ExecWorker-{job_id}`).

3. **Job Execution Pipeline (`_execute_job_safely`):**
   - Calls `POST /api/agent/jobs/{job_id}/claim` on the central server to verify that no other worker has claimed the job.
   - Downloads the document binary from `GET /api/agent/documents/{storage_key}` to a local temporary spool directory (`/tmp/spool_xxx.tmp`).
   - Translates high-level job options (copies, page ranges, duplex mode, paper size) into standard CUPS PPD options (`DuplexNoTumble`, `page-ranges`, `print-color-mode`).
   - Spools the job to the target CUPS printer queue via `cups.Connection.printFile()`.
   - Monitors the CUPS job status until completion, then sends `POST /api/agent/jobs/{job_id}/status` with status `COMPLETED`.
   - Deletes the local temporary spool file immediately upon completion.

---

## 9. Database Documentation

### 9.1 Entity Relationship Diagram

```mermaid
erDiagram
    DEPARTMENTS ||--o{ USERS : "employs / enrolls"
    DEPARTMENTS ||--o{ PRINT_SERVERS : "hosts"
    DEPARTMENTS ||--o{ PRINTERS : "allocates"
    
    USERS ||--o{ REFRESH_TOKENS : "authenticates"
    USERS ||--o{ DOCUMENTS : "owns"
    USERS ||--o{ ORDERS : "places"
    USERS ||--o{ PAYMENTS : "submits"
    
    PRINT_SERVERS ||--o{ PRINTERS : "drives"
    PRINT_SERVERS ||--o{ DISCOVERED_PRINTERS : "discovers"
    PRINT_SERVERS ||--o{ ORDERS : "fulfills"
    PRINT_SERVERS ||--o{ PRINT_JOBS : "spools"
    
    DOCUMENTS ||--o{ ORDERS : "referenced_by"
    
    ORDERS ||--|| PAYMENTS : "settles"
    ORDERS ||--|| PRINT_JOBS : "triggers"
    ORDERS ||--o{ OTPS : "secures"
    ORDERS ||--o{ REFUNDS : "compensates"
    
    USERS ||--o{ AUDIT_LOGS : "generates"
    ORDERS ||--o{ AUDIT_LOGS : "records"
```

### 9.2 Complete Table Schemas

#### 1. `departments`
Stores academic departments for billing and quota management.
- `id` (INT, PK, Auto-Increment)
- `code` (VARCHAR(50), Unique, Not Null): Department abbreviation (such as "CSE", "ECE", "MECH").
- `name` (VARCHAR(255), Not Null): Full department title.
- `description` (TEXT, Nullable)
- `is_active` (BOOLEAN, Default: True, Not Null)
- `created_at`, `updated_at` (DATETIME, UTC)

#### 2. `users`
System accounts covering administrators, staff, and students.
- `id` (INT, PK, Auto-Increment)
- `email` (VARCHAR(255), Unique, Not Null, Index): Institutional email address.
- `full_name` (VARCHAR(255), Nullable)
- `password_hash` (VARCHAR(255), Nullable): Bcrypt password hash for administrators. Null for OTP-only students.
- `role` (ENUM: 'STUDENT', 'FACULTY', 'OPERATOR', 'ADMIN', 'SUPER_ADMIN', Not Null)
- `department_id` (INT, FK -> departments.id, Nullable, OnDelete: SET NULL)
- `is_active` (BOOLEAN, Default: True, Not Null)
- `created_at`, `updated_at` (DATETIME, UTC)

#### 3. `print_servers`
Physical Raspberry Pi edge stations deployed across campus.
- `id` (VARCHAR(64), PK): Unique station identifier (such as "PRINT-SERVER-001").
- `name` (VARCHAR(255), Not Null): Friendly display name.
- `location` (VARCHAR(255), Nullable): Physical installation location.
- `device_token_hash` (VARCHAR(255), Unique, Not Null): SHA-256 hash of the 32-byte station authentication token.
- `department_id` (INT, FK -> departments.id, Nullable)
- `hostname` (VARCHAR(255), Nullable): Local mDNS or static hostname.
- `ip_address` (VARCHAR(64), Nullable): Last known station IPv4 address.
- `software_version` (VARCHAR(64), Nullable): Edge daemon software version.
- `status` (ENUM: 'ONLINE', 'OFFLINE', 'DISABLED', 'MAINTENANCE', Default: 'OFFLINE')
- `last_heartbeat`, `last_seen` (DATETIME, Nullable)
- `printer_state` (VARCHAR(64), Nullable): Aggregated state ('READY', 'BUSY', 'ERROR').
- `paper_state` (VARCHAR(64), Nullable): Aggregated paper state ('AVAILABLE', 'LOW', 'EMPTY').
- `is_enabled` (BOOLEAN, Default: True, Not Null)

#### 4. `printers`
Physical reprography hardware assigned to stations.
- `id` (VARCHAR(64), PK): Unique printer identifier.
- `server_id` (VARCHAR(64), FK -> print_servers.id, OnDelete: CASCADE, Not Null)
- `department_id` (INT, FK -> departments.id, Nullable)
- `cups_printer_name` (VARCHAR(255), Not Null): Exact CUPS spool queue name.
- `display_name` (VARCHAR(255), Not Null): Human-readable printer label.
- `ip_address` (VARCHAR(64), Nullable): Static IP address of the printer.
- `protocol` (VARCHAR(32), Default: 'Socket'): Connection protocol ('Socket', 'IPP', 'LPD').
- `device_uri` (VARCHAR(512), Nullable): Full CUPS device URI.
- `model`, `location`, `description` (VARCHAR, Nullable)
- `supports_color` (BOOLEAN, Default: True)
- `supports_duplex` (BOOLEAN, Default: True)
- `is_enabled` (BOOLEAN, Default: True): Administrative operational toggle.
- `is_active` (BOOLEAN, Default: False): Becomes True only after passing an automated test connection.
- `printer_status` (VARCHAR(64), Default: 'OFFLINE'): Real-time state reported by the agent.
- `has_mismatch` (BOOLEAN, Default: False): Indicates IP or device URI drift against registered records.
- `mismatch_details` (VARCHAR(512), Nullable)
- `test_status` (VARCHAR(32), Default: 'PENDING'): Connection test outcome ('PENDING', 'SUCCESS', 'FAILED').

#### 5. `documents`
Uploaded customer files stored in the document repository.
- `id` (VARCHAR(64), PK): Document identifier (such as "doc_01JXYZ").
- `user_id` (INT, FK -> users.id, Nullable): Set if uploaded while authenticated.
- `session_token` (VARCHAR(512), Nullable): Anonymous student session tracker.
- `original_filename` (VARCHAR(255), Not Null)
- `stored_filename` (VARCHAR(255), Not Null): Sanitized UUID filename on disk.
- `storage_key` (VARCHAR(512), Unique, Not Null): Relative storage path.
- `mime_type` (VARCHAR(128), Not Null)
- `file_size` (BIGINT, Not Null): Size in bytes.
- `sha256` (VARCHAR(64), Not Null): SHA-256 integrity digest.
- `page_count` (INT, Default: 1, Not Null)
- `status` (ENUM: 'ACTIVE', 'CLEANUP_PENDING', 'DELETED', 'EXPIRED', Default: 'ACTIVE')
- `created_at`, `expires_at`, `deleted_at` (DATETIME)

#### 6. `orders`
Core commercial and operational transaction records.
- `id` (VARCHAR(64), PK): Order number (such as "ORD-20261107-001").
- `user_id` (INT, FK -> users.id, Nullable)
- `roll_number` (VARCHAR(50), Nullable, Index): Student registration number.
- `department` (VARCHAR(100), Nullable, Index): Department name or code.
- `document_id` (VARCHAR(64), FK -> documents.id, Not Null)
- `print_server_id` (VARCHAR(64), FK -> print_servers.id, Not Null)
- `print_settings` (JSON, Not Null): Stores copies, page_range, color, duplex, paper_size, orientation, and printer_otps.
- `total_pages` (INT, Not Null): Calculated printable pages.
- `copies` (INT, Default: 1, Not Null)
- `amount` (NUMERIC(10, 2), Not Null): Authoritative billing amount in INR.
- `currency` (VARCHAR(10), Default: 'INR')
- `status` (ENUM: 'CREATED', 'PAID', 'JOB_QUEUED', 'WAITING_FOR_OTP', 'RELEASED', 'PRINTING', 'COMPLETED', 'FAILED', 'EXPIRED', 'CANCELLED', 'REFUNDED', Default: 'CREATED', Index)
- `created_at`, `updated_at` (DATETIME, UTC)

#### 7. `payments`
Financial transaction records linked to orders.
- `id` (VARCHAR(64), PK)
- `order_id` (VARCHAR(64), FK -> orders.id, Unique, Not Null)
- `user_id` (INT, FK -> users.id, Nullable)
- `razorpay_order_id` (VARCHAR(128), Unique, Not Null)
- `razorpay_payment_id` (VARCHAR(128), Unique, Nullable)
- `razorpay_signature` (VARCHAR(255), Nullable)
- `amount` (NUMERIC(10, 2), Not Null)
- `currency` (VARCHAR(10), Default: 'INR')
- `status` (ENUM: 'PENDING', 'CAPTURED', 'FAILED', 'REFUNDED', Default: 'PENDING')
- `raw_payload` (JSON, Nullable): Raw gateway callback payload for audit purposes.
- `created_at`, `updated_at` (DATETIME, UTC)

#### 8. `print_jobs`
Physical execution records tracking CUPS spooling state.
- `id` (VARCHAR(64), PK)
- `order_id` (VARCHAR(64), FK -> orders.id, Unique, Not Null)
- `server_id` (VARCHAR(64), FK -> print_servers.id, Not Null)
- `printer_id` (VARCHAR(64), FK -> printers.id, Nullable)
- `cups_job_id` (VARCHAR(128), Nullable): Native CUPS spool ID assigned by the daemon.
- `status` (ENUM: 'QUEUED', 'RELEASED', 'PRINTING', 'COMPLETED', 'FAILED', 'FINAL_FAILED', 'CANCELLED', Default: 'QUEUED')
- `retry_count` (INT, Default: 0)
- `error_code`, `error_message` (VARCHAR / TEXT, Nullable)
- `created_at`, `completed_at`, `updated_at` (DATETIME, UTC)

#### 9. `otps`
Cryptographic release PINs required to release jobs at physical stations.
- `id` (INT, PK, Auto-Increment)
- `order_id` (VARCHAR(64), FK -> orders.id, Unique, Not Null)
- `otp_hash` (VARCHAR(255), Not Null, Index): SHA-256 hash of the 6-digit release PIN.
- `encrypted_value` (VARCHAR(255), Nullable): Fernet-encrypted ciphertext of the PIN for customer retrieval.
- `expires_at` (DATETIME, Not Null): Retained for schema compatibility. Set to year 9999 for non-expiring release PINs.
- `attempt_count` (INT, Default: 0): Counter for rate-limiting brute-force attempts.
- `used_at` (DATETIME, Nullable)
- `active` (BOOLEAN, Default: True, Not Null)
- `created_at` (DATETIME, UTC)

#### 10. `refunds`
Automated refund tracking for failed or cancelled orders.
- `id` (VARCHAR(64), PK)
- `order_id` (VARCHAR(64), FK -> orders.id, Not Null)
- `payment_id` (VARCHAR(64), FK -> payments.id, Not Null)
- `amount` (NUMERIC(10, 2), Not Null)
- `reason` (VARCHAR(255), Not Null)
- `status` (ENUM: 'PENDING', 'PROCESSED', 'FAILED', Default: 'PENDING')
- `razorpay_refund_id` (VARCHAR(128), Nullable)
- `created_at`, `processed_at` (DATETIME, UTC)

#### 11. Additional Infrastructure Tables
- **`refresh_tokens`:** Stores hashed refresh tokens for student and administrator JWT session management.
- **`revoked_sessions`:** JWT blacklisting table storing revoked token identifiers (`jti`) for immediate session invalidation.
- **`discovered_printers`:** Discovered CUPS queues reported by print agents that have not yet been bound to a department.
- **`idempotency_keys`:** Tracks idempotency tokens on financial and job submission requests to prevent duplicate processing.
- **`audit_logs`:** System audit trail capturing actor, role, action, target resource, and IP address for compliance.
- **`platform_settings`:** Dynamic key-value configuration overrides (such as maintenance mode flags and per-page rates).
- **`email_notifications`:** Transactional email outbox queue processed asynchronously by the background worker.

---

## 10. End-to-End Request Flow

The following table traces a print request through the entire software stack:

| Step | Layer | Component / File | Function / Action | Database Interaction | Network / OS Event |
| --- | --- | --- | --- | --- | --- |
| **1. File Upload** | Client | `UploadScreen` | `ApiService.uploadDocument()` | None | Multi-part form stream via HTTPS POST to `/api/documents/upload`. |
| **2. Inspection** | Backend | `DocumentService` | `process_and_save_upload()` | `INSERT INTO documents (status='ACTIVE')` | Magic bytes verified; PyPDF counts pages; file saved to `./storage/documents/`. |
| **3. Order Quote** | Client | `PrintOptionsScreen` | `ApiService.createOrder()` | None | Client submits copies, duplex, color, and station ID via POST to `/api/orders`. |
| **4. Calculation** | Backend | `PricingService` | `calculate_price()` | `INSERT INTO orders (status='CREATED')` | Authoritative server price computed and stored with order record. |
| **5. Checkout** | Client | `PaymentScreen` | `ApiService.createPayment()` | `INSERT INTO payments (status='PENDING')` | Backend calls Razorpay REST API to create gateway order. |
| **6. Gateway UI** | Client | `RazorpayWebService` | Opens `checkout.js` modal | None | Student completes UPI payment on their mobile device. |
| **7. Verification** | Backend | `PaymentService` | `verify_payment()` | `UPDATE payments (status='CAPTURED')`<br/>`UPDATE orders (status='WAITING_FOR_OTP')` | HMAC-SHA256 signature verified; order marked as paid. |
| **8. PIN Creation** | Backend | `OTPService` | `generate_and_store_otp()` | `INSERT INTO otps (otp_hash=..., active=1)` | Unpredictable 6-digit PIN generated; SHA-256 hash stored. |
| **9. PIN Receipt** | Client | `OtpReleaseScreen` | Displays 6-digit PIN | None | PIN rendered on student mobile screen and queued for confirmation email. |
| **10. Kiosk Input** | Edge | `kiosk.js` / `local.py` | Student types PIN on touchscreen | None | Touch event dispatches POST to `http://127.0.0.1:5001/local/release`. |
| **11. Agent Relay** | Edge | `backend_client.py` | `release_job()` | None | Pi dispatches outbound HTTPS POST to `/api/agent/release` with station Bearer token. |
| **12. Auth & Match** | Backend | `OTPService` | `verify_and_consume_otp()` | `UPDATE otps (active=0)`<br/>`UPDATE orders (status='RELEASED')`<br/>`UPDATE print_jobs (status='RELEASED')` | Backend matches OTP hash, confirms target station, and releases job. |
| **13. Atomic Claim**| Edge | `job_poller.py` | `JobService.claim_job()` | `UPDATE print_jobs SET status='PRINTING'` | Conditional SQL update ensures no other worker processes the job. |
| **14. Spool Fetch** | Edge | `backend_client.py` | `download_file()` | None | Pi streams document binary from `/api/agent/documents/{key}` to `/tmp/spool_xxx.tmp`. |
| **15. Spool Submit**| Edge | `cups_service.py` | `print_file()` | None | CUPS options mapped; `cups.Connection.printFile()` invokes printer driver. |
| **16. Hardware Run**| Hardware | Network Printer | Printer ejects pages | None | JetDirect (raw port 9100) or IPP (port 631) receives raster data. |
| **17. Completion**  | Edge | `job_poller.py` | `backend_client.update_job_status()` | `UPDATE print_jobs (status='COMPLETED')`<br/>`UPDATE orders (status='COMPLETED')` | Agent reports success to `/api/agent/jobs/{id}/status`. |
| **18. Auto Purge**  | Worker | `cleanup_service.py`| `run_storage_cleanup()` | `UPDATE documents (status='DELETED')` | Async worker unlinks temporary spool files and marked documents from disk. |

---

## 11. Module Documentation

### 11.1 Backend Subsystems (`backend/app/`)

- **`api/routes/auth.py`:** Manages administrative authentication and student email OTP authentication. Generates JWT access tokens with strict TTL policies (60 minutes for students, 360 minutes for administrators) and persistent refresh tokens.
- **`api/routes/orders.py`:** Handles customer order creation, active order polling, student order history retrieval, and manual cancellation.
- **`api/routes/payments.py`:** Exposes payment initialization, Razorpay webhook listeners, signature verification, and manual payment recovery endpoints.
- **`api/routes/agent.py`:** Exposes agent communication endpoints: station heartbeats, released job polling, atomic job claims, document streaming, and job status callbacks.
- **`api/routes/admin.py`:** Administrative endpoints providing platform statistics, user management, station registration, printer-to-department mapping, and system log audits.
- **`api/routes/reports.py`:** Analytics reporting engine offering multi-variable filtering, summary calculation, and streaming downloads of Excel (`.xlsx`) and PDF (`.pdf`) reports.
- **`services/cleanup_service.py`:** Housekeeping service executing scheduled sweeps across `./storage/` to purge orphaned temporary upload chunks and documents whose retention window has elapsed.

### 11.2 Print Agent Subsystems (`print-agent/app/`)

- **`services/backend_client.py`:** Authenticated HTTP client that communicates with the central backend over TLS. Attaches station Bearer tokens, manages request timeouts, and flushes queued status updates.
- **`services/cups_service.py`:** Hardware abstraction layer interfacing with CUPS. Translates high-level job options (such as duplex, color mode, page range, and paper size) into CUPS PPD options, verifies printer socket availability, and submits spool jobs.
- **`services/printer_monitor.py`:** Queries the CUPS daemon to monitor printer queue health (`READY`, `BUSY`, `OFFLINE`, `ERROR`) and paper states (`AVAILABLE`, `LOW`, `EMPTY`), feeding telemetry into the heartbeat loop.
- **`services/job_journal.py`:** Local journal that records active spool submissions to disk (`print-agent/state/journal.json`), enabling job recovery if power is interrupted during printing.
- **`routes/local.py`:** Local Flask endpoints accessible exclusively via loopback (`127.0.0.1`), serving the touchscreen kiosk UI and handling virtual keypad PIN submissions.

---

## 12. Design Patterns

The codebase employs established software engineering design patterns to ensure reliability, separation of concerns, and maintainability:

1. **Service Pattern:** Business logic is encapsulated in singleton service classes (`DocumentService`, `PricingService`, `PaymentService`, `OTPService`) rather than embedded inside route controllers, keeping the API layer lightweight and testable.
2. **Repository / ORM Data Mapper:** SQLAlchemy models decouple relational database tables from business domain logic. Queries use session injection via FastAPI dependencies, ensuring proper connection cleanup.
3. **Outbox Pattern:** Transactional emails (such as order confirmation and OTP delivery) are written to the `email_notifications` table within the primary database transaction, rather than sent synchronously during the HTTP request. The background worker picks up and delivers pending notifications asynchronously, preventing external SMTP timeouts from blocking user requests.
4. **State Machine Pattern:** Order and print job lifecycles are governed by formal state machine validators (`validate_order_transition` and `validate_job_transition` in `backend/app/utils/state_machine.py`). Illegal state transitions (such as transitioning directly from `CREATED` to `COMPLETED` without payment) raise an `AppException` and are rejected.
5. **Adapter Pattern:** Hardware and platform interfaces use the Adapter pattern:
   - `CupsService` switches transparently between native Linux C-bindings (`pycups`), command-line tools (`lp`, `lpoptions`), and a simulated mock spooler (`MockCups`) when running on Windows development machines.
   - The frontend uses Dart conditional imports (`razorpay_platform_web.dart` vs. `razorpay_platform_mobile.dart`) to bridge the Razorpay JavaScript SDK on the web while maintaining compilation compatibility on Android.
6. **Optimistic and Pessimistic Concurrency:**
   - Critical payment verification and order updates use pessimistic row-level locking (`with_for_update()`) to prevent race conditions during rapid webhook callbacks.
   - Edge agent job claiming uses optimistic conditional updates (`UPDATE print_jobs WHERE id = :id AND status = 'RELEASED'`), ensuring that duplicate pollers or restarted agents never double-print an order.
7. **Factory Pattern:** The Print Agent application is initialized via a `create_app()` factory function in `print-agent/app/main.py`, allowing test suites to inject isolated configurations and mock services.

---

## 13. Configuration

### 13.1 Backend Configuration (`backend/.env`)

Configuration parameters are managed using Pydantic Settings (`backend/app/config/settings.py`), with validation on startup:

| Environment Variable | Default Value | Description | Production Requirement |
| --- | --- | --- | --- |
| `APP_NAME` | `Achuppori` | Application title reported in health checks and email headers. | Optional |
| `ENVIRONMENT` | `development` | Runtime environment (`development`, `test`, `production`). | Set to `production` on live server. |
| `ROOT_PATH` | `/achuppori` | ASGI root path prefix for reverse proxy mounting. | Required for Apache subpath routing. |
| `DATABASE_URL` | `sqlite:///./print_platform.db` | SQLAlchemy connection string. | Must point to MySQL (`mysql+pymysql://...`). |
| `JWT_SECRET_KEY` | None | High-entropy secret used for HMAC-SHA256 JWT signing. | Minimum 32 characters; non-default. |
| `JWT_ACCESS_TOKEN_EXPIRE_MINUTES` | `60` | Student access token TTL in minutes. | 60 minutes |
| `JWT_ADMIN_ACCESS_TOKEN_EXPIRE_MINUTES` | `360` | Admin access token TTL in minutes (6 hours). | 360 minutes |
| `STORAGE_ROOT` | `./storage` | Filesystem path for uploaded documents and spools. | Must be writable by the backend process. |
| `MAX_UPLOAD_MB` | `50` | Maximum allowable upload file size in megabytes. | Standard campus policy: 50 MB. |
| `PER_PAGE_RATE` | `2.00` | Default cost in INR per page for monochrome printing. | Configured per institution policy. |
| `EMAIL_PROVIDER` | `smtp` | Mailer provider (`smtp` or `mock`). | Must be `smtp` in production. |
| `SMTP_HOST` | `smtp.gmail.com` | Outbound mail server hostname. | Institution SMTP server. |
| `SMTP_PORT` | `587` | Outbound mail server port. | Typically 587 (TLS). |
| `SMTP_USER` | None | Authenticated SMTP username or email address. | Production service account email. |
| `SMTP_PASSWORD` | None | SMTP authentication password or App Password. | Secure application password. |
| `RAZORPAY_KEY_ID` | None | Razorpay API Key ID. | Live key (`rzp_live_...`). |
| `RAZORPAY_KEY_SECRET` | None | Razorpay API Secret Key. | Live API secret. |
| `ALLOWED_ORIGINS` | `["https://nec.edu.in"]` | CORS allowed origins list or JSON array string. | Must include the production domain. |
| `ADMIN_EMAIL` | `admin@example.com` | Root administrator account email. | System administrator email. |
| `ADMIN_PASSWORD` | None | Root administrator initial password. | Strong master administrative password. |
| `DEFAULT_PRINT_SERVER_ID` | `PRINT-SERVER-001` | Initial station identifier. | Default campus library station ID. |
| `INTERNAL_AGENT_TOKEN` | None | 32-byte secret token shared with the default agent. | High-entropy shared secret. |

### 13.2 Print Agent Configuration (`print-agent/.env`)

| Variable | Default Value | Description |
| --- | --- | --- |
| `AGENT_ID` | `PRINT-SERVER-001` | Must match the station identifier registered in the central database. |
| `AGENT_TOKEN` | None | 32-byte plain-text secret token validated against `print_servers.device_token_hash`. |
| `BACKEND_URL` | `http://127.0.0.1:8000` | Central backend base URL. Must use HTTPS (`https://nec.edu.in/achuppori`) in production. |
| `PRINTER_NAME` | None | Target CUPS queue name (such as `HP_Color_Laser_MFP_178_179`). |
| `PORT` | `5001` | Local Flask port on the Raspberry Pi for kiosk rendering. |
| `MOCK_CUPS` | `false` | When true, simulates printing without sending data to CUPS hardware. Must be false in production. |
| `POLL_INTERVAL_SECONDS` | `3` | Polling frequency in seconds for querying released jobs. |
| `HEARTBEAT_INTERVAL_SECONDS` | `15` | Frequency in seconds for sending telemetry heartbeats to the central server. |

---

## 14. Security Architecture

### 14.1 Threat Model & Mitigations

```mermaid
flowchart TD
    subgraph Threats["Threat Vectors"]
        T1["T1: Malicious File Upload (Web Shells / Decompression Bombs)"]
        T2["T2: Brute-Force PIN Guessing at Kiosk Touchscreen"]
        T3["T3: Rouge Agent Impersonation on Campus Network"]
        T4["T4: Unauthorized Cross-Student Order Access"]
        T5["T5: CSRF / Unauthorized Remote Triggering of Local Kiosk"]
    end

    subgraph Mitigations["Security Controls"]
        M1["Magic Byte Validation + Page Limits + Bounded Semaphore"]
        M2["Sliding-Window Rate Limiting (10 tries/min) + Cooldown"]
        M3["Hardware-Bound SHA-256 Token Hash Validation"]
        M4["Session Token Binding + Cryptographic Fernet PIN Encryption"]
        M5["Loopback IP Check (is_loopback) + Host Header Rejection"]
    end

    T1 --> M1
    T2 --> M2
    T3 --> M3
    T4 --> M4
    T5 --> M5
```

1. **Malicious File Uploads:**
   - Incoming files are validated by checking magic byte signatures (`%PDF-`, `\xFF\xD8\xFF`, `\x89PNG`). Files with mismatched MIME types or executable extensions (`.exe`, `.sh`, `.php`, `.py`) are immediately rejected.
   - A `BoundedSemaphore(2)` limits concurrent document parsing, preventing CPU exhaustion from complex PDFs.
   - Decompression bombs are mitigated by capping page counts at 1,000 pages and image resolutions at 16 megapixels.

2. **Kiosk Brute-Force PIN Protection:**
   - Both the local kiosk endpoint (`/local/release`) and the central verification endpoint (`/api/agent/release`) enforce sliding-window rate limiters.
   - After 10 failed attempts within a 60-second window, the system enters an automatic cooldown period, locking out further submissions from that station.

3. **Agent Authentication:**
   - Edge agents authenticate using high-entropy 32-byte secret tokens passed via the HTTP `Authorization: Bearer <TOKEN>` header.
   - Plain-text tokens are never stored in the database. Instead, incoming tokens are hashed using SHA-256 and matched against `print_servers.device_token_hash`.
   - The server validates that the station ID passed in the `X-Station-ID` header matches the registered token, preventing one station from acting on behalf of another.

4. **Kiosk Local Loopback Isolation:**
   - To prevent an attacker on the same local subnet from triggering print jobs remotely, `print-agent/app/main.py` uses `ipaddress.ip_address(request.remote_addr).is_loopback` to ensure requests to `/local/` originate exclusively from the local touchscreen interface (`127.0.0.1`).
   - Requests from external IP addresses are rejected with HTTP 403 Forbidden.

5. **Defense-in-Depth HTTP Response Headers:**
   All HTTP responses include security headers to protect against common web vulnerabilities:
   - `X-Content-Type-Options: nosniff` (prevents MIME-type sniffing)
   - `X-Frame-Options: DENY` (prevents clickjacking attacks)
   - `Referrer-Policy: no-referrer` (protects session tokens from leaking in referrer headers)
   - `Cache-Control: no-store` on all `/api/` endpoints (prevents sensitive document and user data from persisting in browser caches)

---

## 15. Deployment & Operations

### 15.1 Workstation Release Packaging

Workstation releases are compiled and packaged using `scripts/package_deployment.py`, which bundles backend source code, Docker configs, and compiled Flutter web assets into a clean deployment archive:

```powershell
# 1. Run full test verification across all suites
python -m pytest backend/tests -q
python -m pytest print-agent/tests -q
cd frontend && flutter test --no-pub && cd ..

# 2. Package production release archive
python scripts/package_deployment.py --release release-20261107-v1 --url https://nec.edu.in/achuppori
```

This script:
- Compiles Flutter web assets with the correct base href (`--base-href /achuppori/`).
- Packages backend source code, deployment templates, and Docker configurations.
- Excludes development caches (`.venv`, `__pycache__`, `.pytest_cache`, `.git`).
- Generates a SHA-256 checksum file (`achuppori-release-20261107-v1.zip.sha256`) for upload verification.

### 15.2 Server Deployment on Ubuntu Linux

On the production server (`nec.edu.in`), the release archive is unpacked and deployed using the Docker management wrapper (`deploy/docker/achuppori`):

```bash
# 1. Verify archive integrity
sha256sum -c achuppori-release-20261107-v1.zip.sha256
unzip achuppori-release-20261107-v1.zip -d ~/achuppori-release-20261107-v1

# 2. Install release into production directory
cd ~/achuppori-release-20261107-v1
sudo bash deploy/docker/achuppori install-release ~/achuppori-release-20261107-v1

# 3. Build container images and run database migrations
sudo bash deploy/docker/achuppori build
sudo bash deploy/docker/achuppori exec -T api python -m app.db.migrate

# 4. Start backend and worker services
sudo bash deploy/docker/achuppori up -d

# 5. Switch web frontend assets to the new release
sudo bash deploy/docker/achuppori switch-frontend release-20261107-v1
```

### 15.3 Apache HTTPD Reverse Proxy Configuration

Production routing is handled by Apache HTTPD via `deploy/apache/achuppori-subpath.conf`:

```apache
# Apache HTTPD Subpath Reverse Proxy Configuration
<Location /achuppori/api/>
    ProxyPass http://127.0.0.1:8010/achuppori/api/ retry=0 timeout=120
    ProxyPassReverse http://127.0.0.1:8010/achuppori/api/
    RequestHeader set X-Forwarded-Proto "https"
    RequestHeader set X-Forwarded-Port "443"
</Location>

# Serve compiled Flutter web assets
Alias /achuppori /var/www/achuppori/current/web
<Directory /var/www/achuppori/current/web>
    Options -Indexes +FollowSymLinks
    AllowOverride None
    Require all granted
    
    # Route HTML5 client paths to index.html
    RewriteEngine On
    RewriteBase /achuppori/
    RewriteCond %{REQUEST_FILENAME} !-f
    RewriteCond %{REQUEST_FILENAME} !-d
    RewriteRule ^ index.html [L]
</Directory>
```

### 15.4 Raspberry Pi Station Provisioning

To onboard a new Raspberry Pi 3 Model B edge station:

1. **Install Base OS:** Flash Raspberry Pi OS Lite (64-bit Debian Bookworm) to a 32GB+ Class 10 MicroSD card.
2. **Assign Static IP:** Configure a static IPv4 address outside the local DHCP pool via `nmcli` or `/etc/dhcpcd.conf` (such as `172.17.1.183/22`).
3. **Install Dependencies:**
   ```bash
   sudo apt-get update
   sudo apt-get install -y python3-pip python3-venv cups libcups2-dev chromium-browser
   ```
4. **Deploy Agent Source:** Copy the `print-agent/` directory to `/opt/print-agent/` and set up a virtual environment:
   ```bash
   cd /opt/print-agent
   python3 -m venv .venv
   .venv/bin/pip install -r requirements.txt
   ```
5. **Configure Station Environment:** Create `/opt/print-agent/.env` with station credentials:
   ```ini
   AGENT_ID=PRINT-SERVER-001
   AGENT_TOKEN=your_32_byte_station_token
   BACKEND_URL=https://nec.edu.in/achuppori
   PRINTER_NAME=HP_Color_Laser_MFP_178_179
   MOCK_CUPS=false
   ```
6. **Enable Systemd Services:** Install and enable the agent service and Chromium kiosk display service:
   ```bash
   sudo cp deploy/achuppori-agent.service /etc/systemd/system/
   sudo cp deploy/achuppori-kiosk.service /etc/systemd/system/
   sudo systemctl daemon-reload
   sudo systemctl enable --now achuppori-agent.service achuppori-kiosk.service
   ```

### 15.5 Backup and Disaster Recovery

Automated database and file spool backups are handled by `scripts/backup_production.py`:
- Dumps the MySQL database via `mysqldump` with transactional consistency flags (`--single-transaction --quick`).
- Creates an encrypted tarball archive containing the database dump and active spool documents in `/var/backups/achuppori/`.
- Maintains a rolling 30-day retention window, automatically purging older backup archives.
- Backups can be restored on a fresh server using `scripts/restore_production.py <BACKUP_FILE>`.

---

## 16. Scalability & Reliability Analysis

### 16.1 Current Architecture Boundaries

- **Single Database Node:** The current deployment uses a single MySQL 8.0 instance on the college server. While sufficient for campus peak loads (~50 concurrent users and 3,000 prints/day), multi-campus expansion will require a primary-replica configuration.
- **Local Filesystem Spooling:** Uploaded documents are spooled to local server storage (`./storage/`). Under horizontal scaling with multiple FastAPI containers across servers, a shared object store (such as MinIO or AWS S3) will be needed.
- **Synchronous CPU Spikes on Upload:** Inspecting large PDFs consumes CPU time. This is currently bounded by a `BoundedSemaphore(2)`, which protects system stability by rejecting excessive simultaneous uploads with HTTP 429 rather than allowing memory exhaustion.

### 16.2 Horizontal Scaling Strategy

To expand Achuppori across sister institutions or large multi-building campuses:

```mermaid
flowchart TD
    subgraph EdgeNodes["Distributed Edge Print Stations"]
        Pi1["ECE Dept Pi Station"]
        Pi2["CSE Dept Pi Station"]
        Pi3["Mech Dept Pi Station"]
        PiN["Hostel 24/7 Pi Station"]
    end

    subgraph LoadBalancer["Campus Gateway Layer"]
        HAProxy["HAProxy / Nginx Load Balancers"]
    end

    subgraph AppCluster["Stateless Backend Cluster"]
        API1["FastAPI Node 1 (Docker)"]
        API2["FastAPI Node 2 (Docker)"]
        APIN["FastAPI Node N (Docker)"]
    end

    subgraph DataTier["Data & Object Persistence Tier"]
        DBPrimary[("MySQL 8.0 Primary (Writes)")]
        DBReplica[("MySQL 8.0 Replica (Reports/Reads)")]
        ObjectStore[("Distributed S3 / MinIO Spool Storage")]
        RedisQueue[("Redis Pub/Sub & Queue Broker")]
    end

    EdgeNodes -->|Outbound HTTPS Long Poll| HAProxy
    HAProxy --> API1
    HAProxy --> API2
    HAProxy --> APIN

    API1 --> DBPrimary
    API2 --> DBPrimary
    APIN --> DBReplica
    
    API1 --> ObjectStore
    API2 --> ObjectStore
    
    API1 --> RedisQueue
    APIN --> RedisQueue
```

---

## 17. Debugging & Troubleshooting Guide

### 17.1 Common Issues & Resolution Matrix

| Issue & Symptoms | Root Cause | Investigation Steps | Resolution Procedure |
| --- | --- | --- | --- |
| **Printer shows OFFLINE in Admin Portal** | USB cable disconnected, printer powered off, or static IP lease expired on physical printer. | 1. Check station heartbeat logs: `journalctl -u achuppori-agent -n 50`.<br/>2. Verify ping reachability from the Pi: `ping -c 3 <PRINTER_IP>`.<br/>3. Check CUPS queue status: `lpstat -p -d`. | 1. Re-seat physical USB or Ethernet cable.<br/>2. Power cycle the printer.<br/>3. If IP changed, update the printer IP in `/admin` or rebind static DHCP reservation.<br/>4. Clear any paused CUPS queues: `cupsenable <PRINTER_NAME>`. |
| **Heartbeat Failure / 401 Unauthorized** | The token in `print-agent/.env` does not match the hash in the `print_servers` table. | 1. Inspect agent logs for `401 INVALID_TOKEN`.<br/>2. Query the database: `SELECT id, device_token_hash FROM print_servers WHERE id = 'PRINT-SERVER-001';`. | Run the pairing script on the server to generate and sync a new token:<br/>`python scripts/pair_college_agent.py --station-id PRINT-SERVER-001 --token <NEW_TOKEN>`.<br/>Update `AGENT_TOKEN` in `print-agent/.env` and restart the agent. |
| **Kiosk Touchscreen Displays "Connecting..."** | The Flask daemon is not running on port 5001 or crashed during startup. | 1. Verify agent process: `systemctl status achuppori-agent`.<br/>2. Check if port 5001 is listening: `ss -tulpn \| grep 5001`.<br/>3. Review crash traceback in systemd journal. | Restart the agent service: `sudo systemctl restart achuppori-agent`.<br/>If the database configuration changed, verify that the backend URL in `print-agent/.env` is reachable. |
| **OTP Rejected: "Invalid OTP" at Kiosk** | The student entered the wrong digits, or the order is not in `WAITING_FOR_OTP` state. | 1. Search the backend log for `[BACKEND_LOG] >>> POST /api/agent/release`.<br/>2. Query the order state: `SELECT id, status FROM orders WHERE id = '<ORDER_ID>';`.<br/>3. Check attempt counter: `SELECT attempt_count, active FROM otps WHERE order_id = '<ORDER_ID>';`. | 1. Check order status in `/admin` to ensure payment was captured.<br/>2. If attempts exceeded 5, reset the attempt counter or generate a new release PIN via the Admin Portal. |
| **Payment Captured but Order Stuck in CREATED** | Network dropped before the frontend called `/api/payments/verify`, or the Razorpay webhook was delayed. | 1. Check `payments` table for matching `razorpay_payment_id`.<br/>2. Review Razorpay dashboard to confirm payment status is `Captured`. | Run the reconciliation routine:<br/>The background worker (`worker.py`) will automatically reconcile pending payments within 15 seconds.<br/>Administrators can also manually click "Verify & Settle" on the order row in `/admin`. |
| **502 Bad Gateway on Campus URL** | The FastAPI container is down, or Apache is pointing to an incorrect local port. | 1. Check Docker container status: `docker ps`.<br/>2. Review container logs: `docker logs achuppori-api`.<br/>3. Verify backend responds locally: `curl -I http://127.0.0.1:8010/achuppori/api/health`. | Restart the Docker container: `sudo bash deploy/docker/achuppori restart api`.<br/>Verify Apache proxy configuration points to `127.0.0.1:8010`. |

---

## 18. Code Walkthrough

### 18.1 Backend Cold Start Execution Flow

```mermaid
flowchart TD
    Start["Startup: uvicorn app.main:app"] --> LoadConfig["1. Load Settings (backend/app/config/settings.py)"]
    LoadConfig --> ValidateSecrets{"Production Check: Are Secrets Secure?"}
    ValidateSecrets -- Insecure --> RaiseSecurityError["Raise Critical RuntimeError & Halt"]
    ValidateSecrets -- Valid --> InitLifespan["2. Run Lifespan Hook (backend/app/main.py)"]
    
    InitLifespan --> CreateTables["Base.metadata.create_all(engine)"]
    CreateTables --> SyncSchema["_sync_missing_columns()"]
    SyncSchema --> EnsureAdmin["_ensure_admin_user()"]
    EnsureAdmin --> EnsureStation["_ensure_default_station()"]
    EnsureStation --> EnsureStorage["storage_service._ensure_directories()"]
    EnsureStorage --> MountRoutes["3. Register API Routers (auth, orders, agent, etc.)"]
    MountRoutes --> MountStatic["4. Mount Flutter Web Assets (StaticFiles at /)"]
    MountStatic --> ListenHTTP["5. Begin Serving HTTP Requests"]
```

### 18.2 Critical Function Execution Reference

#### `DocumentService.inspect_and_count_pages`
- **File:** `backend/app/services/document_service.py`
- **Purpose:** Validates document structure and extracts the total page count for pricing calculations.
- **Inputs:** `file_path` (Path), `mime_type` (str)
- **Outputs:** `page_count` (int)
- **Caller:** `DocumentService.process_and_save_upload()`
- **Next Chain:** `PricingService.calculate_price()`

#### `JobService.claim_job`
- **File:** `backend/app/services/job_service.py`
- **Purpose:** Atomically claims a released job for an edge agent, preventing duplicate prints across parallel workers.
- **Inputs:** `db` (Session), `server_id` (str), `job_id` (str)
- **Outputs:** `claimed` (bool)
- **Caller:** `POST /api/agent/jobs/{job_id}/claim`
- **Next Chain:** `CupsService.print_file()`

#### `CupsService.build_cups_options`
- **File:** `print-agent/app/services/cups_service.py`
- **Purpose:** Translates business print settings into standard CUPS PPD options.
- **Inputs:** `settings` (Dict[str, Any])
- **Outputs:** `options` (Dict[str, str])
- **Caller:** `CupsService.print_file()`
- **Next Chain:** `cups.Connection.printFile()`

---

## 19. Complete API Reference

### 19.1 Authentication & Sessions

#### `POST /api/auth/student/send-otp`
Sends a 6-digit login verification code to an institutional email address.
- **Request Body:**
  ```json
  { "email": "student@nec.edu.in" }
  ```
- **Responses:**
  - `200 OK`: `{ "message": "OTP sent successfully.", "email": "student@nec.edu.in" }`
  - `400 Bad Request`: Email is not from an approved institutional domain.
  - `429 Too Many Requests`: Rate limit exceeded for this email address.

#### `POST /api/auth/student/verify-otp`
Validates the email login code and issues student JWT credentials.
- **Request Body:**
  ```json
  { "email": "student@nec.edu.in", "otp": "481920" }
  ```
- **Responses:**
  - `200 OK`:
    ```json
    {
      "access_token": "eyJhbGciOi...",
      "refresh_token": "eyJhbGciOi...",
      "token_type": "bearer",
      "user": { "id": 42, "email": "student@nec.edu.in", "role": "STUDENT" }
    }
    ```

#### `POST /api/auth/admin/login`
Authenticates administrators using email and password.
- **Request Body:**
  ```json
  { "email": "admin@nec.edu.in", "password": "SecurePassword123!" }
  ```
- **Responses:**
  - `200 OK`: Returns administrator JWT tokens with strict 6-hour TTL.
  - `401 Unauthorized`: Invalid email or password.

---

### 19.2 Documents & Orders

#### `POST /api/documents/upload`
Uploads a document for printing. Public endpoint; accepts optional user session headers.
- **Headers:** `X-Customer-Session` (optional session tracking token).
- **Form Data:** `file` (binary PDF, PNG, or JPEG; max 50 MB).
- **Responses:**
  - `201 Created`:
    ```json
    {
      "document_id": "doc_01JXYZ89",
      "original_filename": "Lab_Report.pdf",
      "page_count": 14,
      "file_size": 2048576,
      "mime_type": "application/pdf"
    }
    ```
  - `413 Payload Too Large`: File exceeds size or page count limits.
  - `429 Too Many Requests`: Upload processing busy; concurrency limit reached.

#### `POST /api/orders`
Creates a print order and calculates the authoritative price.
- **Request Body:**
  ```json
  {
    "document_id": "doc_01JXYZ89",
    "print_server_id": "PRINT-SERVER-001",
    "copies": 2,
    "page_range": "1-5",
    "is_color": false,
    "sides": "two-sided-long-edge",
    "paper_size": "A4",
    "roll_number": "21CS042",
    "department": "Computer Science and Engineering"
  }
  ```
- **Responses:**
  - `201 Created`:
    ```json
    {
      "id": "ORD-20261107-001",
      "document_id": "doc_01JXYZ89",
      "print_server_id": "PRINT-SERVER-001",
      "total_pages": 5,
      "copies": 2,
      "amount": 20.00,
      "currency": "INR",
      "status": "CREATED"
    }
    ```

---

### 19.3 Payments

#### `POST /api/payments/create`
Initializes a Razorpay payment order for a print request.
- **Request Body:**
  ```json
  { "order_id": "ORD-20261107-001" }
  ```
- **Responses:**
  - `200 OK`:
    ```json
    {
      "payment_id": "pay_01ABC",
      "order_id": "ORD-20261107-001",
      "razorpay_order_id": "order_NX82ndksp1",
      "amount": 20.00,
      "amount_paise": 2000,
      "currency": "INR",
      "key_id": "rzp_live_..."
    }
    ```
  - `409 Conflict`: Station printers are currently offline; payment blocked.

#### `POST /api/payments/verify`
Verifies payment completion via Razorpay signature verification and releases the order.
- **Request Body:**
  ```json
  {
    "order_id": "ORD-20261107-001",
    "razorpay_order_id": "order_NX82ndksp1",
    "razorpay_payment_id": "pay_NX83jkd92",
    "razorpay_signature": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  }
  ```
- **Responses:**
  - `200 OK`:
    ```json
    {
      "status": "PAID",
      "order_id": "ORD-20261107-001",
      "release_code": "819204",
      "message": "Payment verified successfully. Enter code at the station kiosk."
    }
    ```

---

### 19.4 Print Agent Operations

#### `POST /api/agent/heartbeat`
Telemetry heartbeat sent by edge stations every 15 seconds.
- **Headers:** `Authorization: Bearer <STATION_TOKEN>`, `X-Station-ID: PRINT-SERVER-001`.
- **Request Body:**
  ```json
  {
    "printerState": "READY",
    "paperState": "AVAILABLE",
    "version": "2.4.0",
    "printers": [
      {
        "cups_printer_name": "HP_LaserJet_Pro_M404dn",
        "status": "READY",
        "jobs": 0,
        "device_uri": "socket://172.17.3.8:9100",
        "ip_address": "172.17.3.8",
        "supports_color": false,
        "supports_duplex": true
      }
    ]
  }
  ```
- **Responses:**
  - `200 OK`: `{ "status": "acknowledged", "server_time": "2026-11-07T08:30:00Z" }`

#### `GET /api/agent/jobs`
Long-polling endpoint for stations to retrieve pending released print jobs.
- **Headers:** `Authorization: Bearer <STATION_TOKEN>`, `X-Station-ID: PRINT-SERVER-001`.
- **Responses:**
  - `200 OK`: Array of released print jobs awaiting processing:
    ```json
    [
      {
        "job_id": "job_01JXYZ",
        "order_id": "ORD-20261107-001",
        "storage_key": "documents/public/spool_8912.pdf",
        "settings": {
          "copies": 2,
          "page_range": "1-5",
          "colour": false,
          "sides": "two-sided-long-edge",
          "paper_size": "A4"
        }
      }
    ]
    ```

#### `POST /api/agent/release`
Validates a 6-digit release PIN entered at a physical station.
- **Headers:** `Authorization: Bearer <STATION_TOKEN>`, `X-Station-ID: PRINT-SERVER-001`.
- **Request Body:**
  ```json
  { "otp": "819204" }
  ```
- **Responses:**
  - `200 OK`: Job details and print settings returned for immediate hardware spooling.
  - `400 Bad Request`: Invalid OTP or maximum attempts exceeded.
  - `404 Not Found`: No active order matching this OTP for this station.

---

## 20. Future Architectural Roadmap

1. **RFID / NFC Student ID Card Authentication:**
   - Integrate RC522 RFID reader modules via SPI on the Raspberry Pi edge stations.
   - Map student smart ID cards to student profiles in the database, enabling tap-to-release functionality as an alternative to typing the 6-digit PIN.

2. **Hardware Paper-Jam & Telemetry Sensors:**
   - Add optical and mechanical limit switch sensors on the printer output tray, connected via Raspberry Pi GPIO pins.
   - Detect physical paper jams and feed failures in real time, triggering automatic refunds before students leave the station.

3. **Multi-Institution Tenancy:**
   - Partition database schemas using a tenant identifier (`college_id`) to support multi-campus deployments across sister institutions under a shared cloud control plane.

4. **MQTT / WebSocket Push Architecture:**
   - Replace HTTP long-polling from edge stations with an outbound MQTT or secure WebSocket connection broker, reducing idle network traffic across campus subnets.

---
*End of Autonomous Printer (Achuppori) Software Architecture & Developer Handbook.*

