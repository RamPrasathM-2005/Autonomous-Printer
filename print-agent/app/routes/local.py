import re
import hmac
from flask import Blueprint, jsonify, request
from app.config import config
from app.services.printer_monitor import printer_monitor
from app.services.job_poller import job_poller
from app.services.backend_client import backend_client
from app.services.print_service import print_service
from app.utils.errors import BackendCommunicationException, OTPReleaseException
from app.utils.logging import agent_logger

local_bp = Blueprint("local", __name__, url_prefix="/local")

@local_bp.route("/status", methods=["GET", "OPTIONS"])
def get_local_status():
    if request.method == "OPTIONS":
        return "", 200
    printer_state, paper_state = printer_monitor.get_printer_status()
    return jsonify({
        "agent_id": config.AGENT_ID,
        "printer_name": config.PRINTER_NAME,
        "printer_state": printer_state,
        "paper_state": paper_state,
        "active_jobs_count": len(job_poller.processing_jobs)
    }), 200

@local_bp.route("/printer-problems", methods=["GET", "OPTIONS"])
def get_printer_problems():
    if request.method == "OPTIONS":
        return "", 200
    from app.services.printer_problems import printer_problem_service
    try:
        return jsonify({"printers": printer_problem_service.current()}), 200
    except RuntimeError:
        return jsonify(error="PRINTER_STATUS_UNAVAILABLE"), 503

@local_bp.route("/release", methods=["POST", "OPTIONS"])
def local_station_otp_release():
    if request.method == "OPTIONS":
        return "", 200
    """
    Endpoint for station touchscreen/keypad input.
    Receives OTP entered physically at the print kiosk.
    """
    data = request.get_json(silent=True) or {}
    if not isinstance(data, dict):
        return jsonify(error='INVALID_REQUEST'), 400
    otp = str(data.get("otp", "")).strip()

    # OTP validation: exactly 6 digits
    if not otp or not re.match(r"^\d{6}$", otp):
        return jsonify({
            "error": "INVALID_OTP",
            "message": "Invalid OTP. Please check the OTP and try again."
        }), 400

    # Verify physical printer is online
    printer_state, _ = printer_monitor.get_printer_status()
    if printer_state == "OUT_OF_PAPER":
        return jsonify(error="OUT_OF_PAPER", message="Load paper and try again."), 503
    if printer_state in {"ERROR", "STOPPED"}:
        return jsonify(error="PRINTER_UNAVAILABLE", message="Check the printer warning on this station."), 503
    if printer_state not in {"READY", "BUSY"}:
        return jsonify({
            "error": "PRINTER_OFFLINE",
            "message": "Printer is currently offline or in an error state. Please notify station attendant."
        }), 503

    try:
        if not backend_client.send_heartbeat(printer_state=printer_state, force=True):
            raise BackendCommunicationException("Cannot confirm printer availability. Please retry.", error_code="BACKEND_UNAVAILABLE", status_code=503)
        # Submit to central FastAPI backend
        release_data = backend_client.release_job(otp)
    except OTPReleaseException as e:
        err_code = e.error_code
        err_msg = e.message
        if err_code == "INVALID_OTP":
            err_msg = "Invalid OTP. Please check the OTP and try again."
        elif err_code == "OTP_EXPIRED":
            err_msg = "This code was refreshed. Open your order to see the new code."
        elif err_code == "DOCUMENT_MISSING":
            err_msg = "Document unavailable. Open your order to upload it again or cancel for a refund."
        elif err_code in ("ORDER_ALREADY_COMPLETED", "ALREADY_PRINTED"):
            err_msg = "This order has already been printed."
        elif err_code == "TOO_MANY_ATTEMPTS":
            err_msg = "Maximum OTP attempts exceeded. Please generate/request a new OTP."
        return jsonify({"error": err_code, "message": err_msg}), e.status_code
    except BackendCommunicationException as e:
        return jsonify({"error": e.error_code, "message": e.message}), e.status_code
    except Exception as e:
        agent_logger.error(f"Unexpected local release error: {e}")
        return jsonify({
            "error": "RELEASE_FAILED",
            "message": "An unexpected error occurred while processing OTP."
        }), 500

    if not release_data:
        return jsonify({
            "error": "RELEASE_FAILED",
            "message": "OTP verification failed or no queued job."
        }), 400

    # Start printing immediately if not already active or completed
    job_id = release_data.get("jobId") or release_data.get("job_id")
    order_id = release_data.get("orderId") or release_data.get("order_id")
    settings = release_data.get("settings") or {}
    raw_printer = settings.get("cups_printer_name") or settings.get("printer_name") or settings.get("selected_printer") or config.PRINTER_NAME
    friendly_printer = settings.get("printer_name") or (raw_printer.replace("_", " ") if raw_printer else "Station Printer")

    if job_id and not print_service.is_job_active_or_done(job_id):
        print_service.set_job_state(job_id, {
            "job_id": job_id,
            "order_id": order_id,
            "status": "PREPARING",
            "progress": 25,
            "printer_name": raw_printer,
            "friendly_printer": friendly_printer,
            "message": f"Preparing document for {friendly_printer}..."
        })
        job_poller.enqueue_job(release_data)

    return jsonify({
        "status": "RELEASED",
        "message": f"OTP Verified. Printing Started. Please collect your document from {friendly_printer}.",
        "jobId": job_id,
        "orderId": order_id,
        "printerName": raw_printer,
        "friendlyPrinter": friendly_printer
    }), 200

@local_bp.route("/cups-printers", methods=["GET", "OPTIONS"])
@local_bp.route("/detected-printers", methods=["GET", "OPTIONS"])
def get_cups_printers():
    if request.method == "OPTIONS":
        return "", 200

    is_valid, err_msg = _verify_internal_token()
    if not is_valid:
        return jsonify({
            "error": "UNAUTHORIZED",
            "message": err_msg
        }), 401

    from app.services.cups_service import cups_service
    detected = cups_service.get_detected_printers()
    return jsonify(detected), 200

@local_bp.route("/job-status/<job_id>", methods=["GET", "OPTIONS"])
def get_job_progress(job_id: str):
    if request.method == "OPTIONS":
        return "", 200
    state = print_service.get_job_state(job_id)
    return jsonify(state), 200

def _verify_internal_token() -> tuple[bool, str]:
    """Validates the internal communication token sent by the backend."""
    auth_header = request.headers.get("Authorization", "")
    token = ""
    if auth_header.startswith("Bearer "):
        token = auth_header[7:].strip()
    elif request.headers.get("X-Internal-Token"):
        token = request.headers.get("X-Internal-Token", "").strip()

    expected = config.INTERNAL_AGENT_TOKEN
    if not token:
        agent_logger.warning(f"[SECURITY] Unauthorized request to {request.path}: Missing internal token from {request.remote_addr}")
        return False, "Missing internal authentication token."
    if not expected or not hmac.compare_digest(token, expected):
        agent_logger.warning(f"[SECURITY] Unauthorized request to {request.path}: Invalid token provided from {request.remote_addr}")
        return False, "Invalid internal authentication token."
    return True, ""

@local_bp.route("/print-job", methods=["POST", "OPTIONS"])
def direct_print_job():
    if request.method == "OPTIONS":
        return "", 200

    is_valid, err_msg = _verify_internal_token()
    if not is_valid:
        return jsonify({
            "error": "UNAUTHORIZED",
            "message": err_msg
        }), 401

    data = request.get_json(silent=True) or {}
    job_id = data.get("jobId") or data.get("job_id")
    if not job_id:
        return jsonify({"error": "MISSING_JOB_ID"}), 400

    if not print_service.is_job_active_or_done(job_id):
        # Use the backend's authoritative document and settings, never caller replacements.
        try:
            canonical = next((job for job in backend_client.poll_jobs() if (job.get("jobId") or job.get("job_id")) == job_id), None)
        except BackendCommunicationException:
            return jsonify({"error": "BACKEND_UNAVAILABLE"}), 503
        if canonical is None:
            return jsonify({"error": "JOB_NOT_RELEASED", "message": "No released job at this station."}), 409
        job_poller.enqueue_job(canonical)
        return jsonify({"status": "PRINTING", "job_id": job_id}), 200
    return jsonify({"status": "ALREADY_ACTIVE", "job_id": job_id}), 200

@local_bp.route("/test-printer", methods=["POST", "OPTIONS"])
def test_printer_connection():
    if request.method == "OPTIONS":
        return "", 200

    is_valid, err_msg = _verify_internal_token()
    if not is_valid:
        return jsonify({
            "error": "UNAUTHORIZED",
            "message": err_msg
        }), 401

    data = request.get_json(silent=True) or {}
    cups_name = data.get("cups_printer_name") or data.get("cups_name") or ""
    ip_addr = data.get("ip_address") or ""
    device_uri = data.get("device_uri") or ""
    protocol = data.get("protocol") or "Socket"

    from app.services.cups_service import cups_service
    res = cups_service.verify_printer(
        cups_printer_name=cups_name,
        ip_address=ip_addr,
        device_uri=device_uri,
        protocol=protocol
    )
    return jsonify(res), 200
