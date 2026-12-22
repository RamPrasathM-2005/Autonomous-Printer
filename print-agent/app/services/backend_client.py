import requests
import time
import shutil
import uuid
from urllib.parse import quote
from pathlib import Path
from typing import List, Dict, Any, Optional
from requests.adapters import HTTPAdapter
from urllib3.util.retry import Retry
from app.config import config
from app.utils.errors import BackendCommunicationException, OTPReleaseException
from app.utils.logging import agent_logger
from app.services.job_journal import job_journal

class BackendClient:
    def __init__(self):
        self._heartbeat = (None, False)
        self.base_url = config.BACKEND_URL
        self.token = config.AGENT_TOKEN
        self.session = requests.Session()
        
        # Configure connection pooling and HTTP keep-alive reuse for low CPU overhead
        retries = Retry(
            total=2,
            backoff_factor=0.3,
            status_forcelist=[502, 503, 504],
            raise_on_status=False
        )
        adapter = HTTPAdapter(
            pool_connections=5,
            pool_maxsize=10,
            max_retries=retries
        )
        self.session.mount("http://", adapter)
        self.session.mount("https://", adapter)
        self.session.headers.update({
            "Authorization": f"Bearer {self.token}",
            "Content-Type": "application/json",
            "User-Agent": f"PrintAgent/{config.AGENT_ID}",
            "X-Print-Simulation": "true" if config.MOCK_CUPS else "false",
            "X-Station-ID": config.AGENT_ID,
        })


    def connection_status(self):
        last, accepted = self._heartbeat
        if last is None:
            return "waiting"
        if not accepted or time.monotonic() - last > max(30, 3 * config.HEARTBEAT_INTERVAL_SECONDS):
            return "disconnected"
        return "connected"

    def send_heartbeat(self, printer_state: str = "READY", paper_state: str = "AVAILABLE", force=False) -> bool:
        url = f"{self.base_url}/agent/heartbeat"
        try:
            from app.services.cups_service import cups_service
            from datetime import datetime, timezone
            detected = cups_service.get_detected_printers(force=True) if force else cups_service.get_detected_printers()
            payload = {
                "printerState": printer_state,
                "paperState": paper_state,
                "printers": detected,
                "version": getattr(config, "VERSION", "1.0.0"),
                "timestamp": datetime.now(timezone.utc).isoformat(),
            }
            resp = self.session.post(url, json=payload, timeout=5, allow_redirects=False)
            data = resp.json() if resp.status_code == 200 else {}
            if data.get("status") == "OK":
                self._heartbeat = (time.monotonic(), True)
                if not config.MOCK_CUPS:
                    from app.services.printer_discovery import printer_discovery
                    installed = {p['cups_printer_name'] for p in detected if p['status'] != 'DISCOVERED'}
                    printer_discovery.provision(data.get('assignments', []), installed)
                return True
            agent_logger.warning(f"Heartbeat responded with status code: {resp.status_code}")
        except Exception as e:
            agent_logger.warning(f"Heartbeat error: {e}")
        self._heartbeat = (time.monotonic(), False)
        return False


    def poll_jobs(self) -> List[Dict[str, Any]]:
        url = f"{self.base_url}/agent/jobs"
        try:
            resp = self.session.get(url, timeout=10)
            if resp.status_code == 200:
                return resp.json()
            raise BackendCommunicationException(f"Job polling rejected with HTTP {resp.status_code}")

        except Exception as e:
            raise BackendCommunicationException("Job polling unavailable; retrying with backoff") from e

    def claim_job(self, job_id: str, token: str) -> Optional[bool]:
        try:
            resp = self.session.post(f"{self.base_url}/agent/jobs/{job_id}/claim",
                                     headers={"X-Print-Claim": token}, timeout=10)
            if resp.status_code in (404, 409, 410):
                return False
            resp.raise_for_status()
            claimed = resp.json()["claimed"]
            return claimed if isinstance(claimed, bool) else None
        except Exception as exc:
            agent_logger.warning(f"Cannot confirm claim for job {job_id}: {exc}")
            return None

    def release_job(self, otp: str) -> Optional[Dict[str, Any]]:
        url = f"{self.base_url}/agent/release"
        agent_logger.info("Submitting OTP verification request to central backend...")
        try:
            resp = self.session.post(url, json={"otp": otp}, timeout=10)
            if resp.status_code == 200:
                agent_logger.info("Backend verified OTP successfully. Job released.")
                return resp.json()
            else:
                agent_logger.warning(f"Backend OTP verification failed with status {resp.status_code}")
                try:
                    err_payload = resp.json()
                    err_code = err_payload.get("error") or err_payload.get("error_code") or err_payload.get("detail", {}).get("error") or "RELEASE_FAILED"
                    err_msg = err_payload.get("message") or err_payload.get("detail", {}).get("message") or "OTP verification failed."
                except Exception:
                    err_code = "RELEASE_FAILED"
                    err_msg = "OTP verification failed."
                raise OTPReleaseException(message=err_msg, error_code=err_code, status_code=resp.status_code)
        except requests.exceptions.Timeout:
            agent_logger.error("Timeout connecting to backend for OTP release.")
            raise BackendCommunicationException("Backend communication timed out. Please try again.", error_code="NETWORK_TIMEOUT", status_code=504)
        except requests.exceptions.ConnectionError:
            agent_logger.error("FastAPI backend connection refused for OTP release.")
            raise BackendCommunicationException("FastAPI backend is unavailable. Please ensure the backend is running.", error_code="BACKEND_UNAVAILABLE", status_code=503)
        except (OTPReleaseException, BackendCommunicationException):
            raise
        except Exception as e:
            agent_logger.error(f"Unexpected error communicating with backend: {e}")
            raise BackendCommunicationException(str(e), error_code="COMMUNICATION_ERROR", status_code=500)

    def update_job_status(
        self,
        job_id: str,
        status: str,
        cups_job_id: Optional[str] = None,
        error_code: Optional[str] = None,
        message: Optional[str] = None,
        pages_printed: Optional[int] = None,
        journal_source=None
    ) -> bool:
        url = f"{self.base_url}/agent/jobs/{job_id}/status"
        payload = {"status": status, "eventId": uuid.uuid4().hex}
        if pages_printed is not None:
            payload["pagesPrinted"] = int(pages_printed)
        if cups_job_id:
            payload["cupsJobId"] = str(cups_job_id)
        if error_code:
            payload["errorCode"] = error_code
        if message:
            payload["message"] = message

        if journal_source is None:
            job_journal.put("pending", job_id, payload)
        elif not job_journal.stage_status(job_id, payload, journal_source):
            return False
        return self._deliver_status(job_id, payload)

    def _deliver_status(self, job_id, payload):
        url = f"{self.base_url}/agent/jobs/{job_id}/status"
        try:
            resp = self.session.post(url, json=payload, timeout=10)
            if resp.status_code == 200:
                if payload["status"] == "FAILED" and payload.get("cupsJobId"):
                    from app.services.print_service import print_service
                    completed = resp.json().get("status") == "COMPLETED"
                    print_service.set_job_state(job_id, {"job_id": job_id,
                        "status": "COMPLETED" if completed else "FAILED",
                        "progress": 100 if completed else 0,
                        "message": None if completed else "Printing stopped. Check your order for refund details."})
                job_journal.remove("pending", job_id, payload)
                agent_logger.info(f"Updated job {job_id} status to {payload['status']}")
                return True
            if resp.status_code in (400, 404, 409, 410, 422):
                # The backend refused this event for good; retrying it can never succeed.
                job_journal.remove("pending", job_id, payload)
                agent_logger.error(f"Backend rejected job {job_id} status {payload['status']} ({resp.status_code}): {resp.text}")
                return False
            agent_logger.error(f"Failed to update job status ({resp.status_code}): {resp.text}")
            return False

        except Exception as e:
            agent_logger.error(f"Error reporting job status to backend: {e}")
            return False

    def flush_status_updates(self):
        for job_id, payload in job_journal.entries("pending"):
            self._deliver_status(job_id, payload)

    def download_file(self, storage_key: str, dest_path: Path) -> bool:
        clean_key = storage_key.lstrip("/\\")
        url = f"{self.base_url}/agent/file/{quote(clean_key, safe='/')}"
        partial_path = dest_path.with_name(dest_path.name + ".part")
        try:
            dest_dir = dest_path.parent
            dest_dir.mkdir(parents=True, exist_ok=True)

            # Prevent SSD exhaustion: Check available disk space before download
            free_space_bytes = shutil.disk_usage(dest_dir).free
            required_space_bytes = config.MIN_FREE_DISK_MB * 1024 * 1024
            if free_space_bytes < required_space_bytes:
                agent_logger.critical(
                    f"Download aborted: Insufficient disk space on station SSD! "
                    f"Free: {free_space_bytes // (1024 * 1024)}MB, Required: {config.MIN_FREE_DISK_MB}MB"
                )
                return False

            resp = self.session.get(url, timeout=60, stream=True)
            if resp.status_code == 200:
                with open(partial_path, "wb") as f:
                    for chunk in resp.iter_content(chunk_size=8192):
                        if chunk:
                            f.write(chunk)
                partial_path.replace(dest_path)
                resp.close()
                agent_logger.info(f"Downloaded document file from backend: {dest_path}")
                return True
            resp.close()
            agent_logger.error(f"Failed to download document from backend ({resp.status_code}): {resp.text[:200]}")
            return False
        except Exception as e:
            agent_logger.error(f"Error downloading document file from backend: {e}")
            return False
        finally:
            partial_path.unlink(missing_ok=True)


backend_client = BackendClient()
