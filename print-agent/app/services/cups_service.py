from app.services.printer_security import validate_queue
import re
import uuid
import threading
from pathlib import Path
from typing import Callable, Dict, Any, Optional
from app.config import config
from app.utils.errors import CupsException
from app.utils.logging import agent_logger
from app.services.file_service import file_service


class CupsService:
    @staticmethod
    def resolve_queue_name(requested, printers):
        if requested in printers:
            return requested
        matches = [name for name in printers if name.casefold() == requested.casefold()]
        return matches[0] if len(matches) == 1 else requested

    @staticmethod
    def is_physical_uri(uri: str) -> bool:
        """Reject file sinks and missing devices in physical mode."""
        return str(uri or "").lower().startswith(("usb://", "hp:/", "hpfax:/", "ipp://", "ipps://", "socket://", "lpd://", "dnssd://", "parallel:/", "serial:/"))

    def pages_completed(self, cups_job_id) -> Optional[int]:
        """Sheet sides the printer reported as printed for a job, or None when unknown."""
        if self.mock_mode or not self.has_pycups or not cups_job_id:
            return None
        try:
            conn = self.cups.Connection(host=config.CUPS_SERVER)
            job_id = int(str(cups_job_id).rsplit("-", 1)[-1])
            attrs = conn.getJobAttributes(job_id, requested_attributes=["job-impressions-completed"])
            value = attrs.get("job-impressions-completed")
            return int(value) if value is not None else None
        except Exception as exc:
            agent_logger.warning(f"Printed page count unavailable for CUPS job {cups_job_id}: {exc}")
            return None

    def __init__(self):
        self._local = threading.local()
        self.printer_name = config.PRINTER_NAME
        self.mock_mode = config.MOCK_CUPS

        # Try pycups if available (native on Linux / Raspberry Pi OS)
        self.has_pycups = False
        try:
            import importlib
            self.cups = importlib.import_module("cups")
            self.has_pycups = True
        except (ImportError, ModuleNotFoundError):
            self.cups = None

    @property
    def last_prepared_file(self):
        return getattr(self._local, "prepared_file", None)

    @last_prepared_file.setter
    def last_prepared_file(self, value):
        self._local.prepared_file = value

    def build_cups_options(self, settings: Dict[str, Any]) -> Dict[str, str]:
        """Maps business print settings to standard CUPS PPD options."""
        options: Dict[str, str] = {}

        # Copies
        copies = settings.get("copies", 1)
        try:
            copies = max(1, int(copies))
        except (ValueError, TypeError):
            copies = 1
        options["copies"] = str(copies)

        # Page ranges (CUPS page-ranges fails with 'Bad page-ranges values 0-0.' if 'all' is passed)
        raw_range = settings.get("pageRange") or settings.get("page_range")
        if raw_range:
            range_str = str(raw_range).strip()
            range_lower = range_str.lower()
            if range_lower in ("odd", "odds"):
                options["page-set"] = "odd"
            elif range_lower in ("even", "evens"):
                options["page-set"] = "even"
            elif range_lower not in ("all", "all pages", "none", "", "*") and re.match(r'^[0-9\s,\-]+$', range_str):
                options["page-ranges"] = range_str.replace(" ", "")

        # Color mode: Color vs Grayscale (Monochrome)
        raw_colour = settings.get("colour")
        if raw_colour is None:
            raw_colour = settings.get("isColor")
        if raw_colour is None:
            c_mode = str(settings.get("colorMode") or settings.get("color_mode") or "").strip().upper()
            raw_colour = (c_mode in ("COLOR", "COLOUR", "RGB"))

        is_color = False
        if isinstance(raw_colour, bool):
            is_color = raw_colour
        elif isinstance(raw_colour, (int, float)):
            is_color = bool(raw_colour)
        elif isinstance(raw_colour, str):
            is_color = raw_colour.strip().lower() in ("true", "1", "color", "colour", "rgb", "yes")

        # Color mode
        options["print-color-mode"] = "color" if is_color else "monochrome"

        # Duplex / Sides
        sides = settings.get("sides", "one-sided")
        if sides in ["two-sided-long-edge", "two-sided-short-edge", "duplex"]:
            options["sides"] = "two-sided-long-edge" if sides in ["two-sided-long-edge", "duplex"] else "two-sided-short-edge"
            options["Duplex"] = "DuplexNoTumble" if sides in ["two-sided-long-edge", "duplex"] else "DuplexTumble"
        else:
            options["sides"] = "one-sided"
            options["Duplex"] = "None"

        # Media / Paper Size (A4, A5, A6, Letter, Legal, Executive)
        raw_paper = str(settings.get("paperSize") or settings.get("paper_size", "A4")).strip()
        paper_map = {
            "a4": "A4",
            "a5": "A5",
            "a6": "A6",
            "letter": "Letter",
            "legal": "Legal",
            "executive": "Executive"
        }
        paper_size = paper_map.get(raw_paper.lower(), raw_paper)
        options["media"] = paper_size
        options["PageSize"] = paper_size
        options["fit-to-page"] = "True"

        # Paper tray: Auto selection by default so it picks whichever tray has paper
        tray = settings.get("tray") or settings.get("inputSlot") or settings.get("input_slot") or settings.get("paper_source")
        if tray:
            tray_str = str(tray).strip().lower()
            if "1" in tray_str:
                options["InputSlot"] = "Tray1"
            elif "2" in tray_str:
                options["InputSlot"] = "Tray2"
            elif "3" in tray_str:
                options["InputSlot"] = "Tray3"
            else:
                options["InputSlot"] = "Auto"
        else:
            options["InputSlot"] = "Auto"

        # Print Resolution / Quality (FastRes1200, 600dpi, ProRes1200)
        res = settings.get("resolution") or settings.get("printQuality") or settings.get("print_quality")
        if res:
            res_str = str(res).strip().lower()
            if "prores" in res_str or "1200x1200" in res_str:
                options["Resolution"] = "1200x1200dpi"
                options["HPResolution"] = "ProRes1200"
            elif "fastres" in res_str:
                options["Resolution"] = "600x600dpi"
                options["HPResolution"] = "FastRes1200"
            elif "600" in res_str:
                options["Resolution"] = "600x600dpi"
                options["HPResolution"] = "600dpi"

        # Orientation
        orientation = settings.get("orientation", "portrait").lower()
        if orientation == "landscape":
            options["orientation-requested"] = "4" # CUPS standard for 90 deg / landscape
        else:
            options["orientation-requested"] = "3" # Portrait

        return options

    def prepare_printable_file(self, file_path: Path, settings: Dict[str, Any]) -> Path:
        """
        Prepares a physical print-ready file:
        - If odd/even or custom page ranges are specified, creates a sliced PDF.
        - Rotates pages if landscape or portrait orientation is requested.
        - If image, converts to PDF with proper orientation.
        """
        from app.services.parser_sandbox import run_parser
        out_path = file_service.processed_dir / f"proc_{uuid.uuid4().hex}.pdf"
        out_path.parent.mkdir(parents=True, exist_ok=True)
        try:
            run_parser({'operation': 'prepare', 'path': Path(file_path), 'settings': settings}, out_path)
            return out_path
        except Exception as exc:
            out_path.unlink(missing_ok=True)
            raise CupsException('Document preparation failed. ' + str(exc), error_code='DOCUMENT_PREPARATION_FAILED') from exc

    def is_printer_out_of_paper(self, printer_name=None) -> bool:
        """Checks if the printer currently has a media-empty or paper-out condition."""
        printer_name = printer_name or self.printer_name
        validate_queue(printer_name)
        if self.has_pycups:
            try:
                conn = self.cups.Connection(host=config.CUPS_SERVER)
                attrs = conn.getPrinterAttributes(printer_name)
                reasons = [str(r).lower() for r in attrs.get("printer-state-reasons", [])]
                msg = str(attrs.get("printer-state-message") or "").lower()
                return any(
                    r in reasons for r in ["media-empty", "media-needed", "media-empty-warning", "media-empty-error", "input-tray-missing"]
                ) or ("out of paper" in msg or "tray empty" in msg or "load paper" in msg or "media empty" in msg)
            except Exception:
                pass
        return False

    def resume_printer_queue(self, printer_name: str) -> bool:
        """
        Ensures a printer queue is enabled and accepting jobs.
        Recovers printers from stopped/paused state after USB reconnects or post-jam recovery.
        """
        if self.mock_mode or not printer_name:
            return True

        validate_queue(printer_name)
        resumed = False
        if self.has_pycups:
            try:
                conn = self.cups.Connection(host=config.CUPS_SERVER)
                conn.enablePrinter(printer_name)
                conn.acceptJobs(printer_name)
                agent_logger.info(f"Auto-resumed CUPS queue '{printer_name}' via pycups.")
                resumed = True
            except Exception as e:
                agent_logger.warning(f"Failed to auto-resume queue '{printer_name}' via pycups: {e}")

        return resumed

    def submit_job(self, file_path: Path, settings: Dict[str, Any],
                   before_submit: Optional[Callable[[], bool]] = None) -> Optional[str]:
        """
        Submits file to CUPS printer with formatted options.
        Supports dynamic selection between multiple printers connected to the station.
        Returns the CUPS Job ID.
        """
        self.last_prepared_file = None
        printable_file = self.prepare_printable_file(file_path, settings)
        self.last_prepared_file = printable_file if printable_file != file_path else None
        options = self.build_cups_options(settings)
        # The prepared PDF already carries the requested orientation per page.
        if printable_file != file_path:
            options.pop("orientation-requested", None)

        # Dynamic printer selection
        target_printer = settings.get("cups_printer_name") or settings.get("printer_name") or self.printer_name
        validate_queue(target_printer)
        if not target_printer:
            raise CupsException("No CUPS printer is assigned to this job.")
        if self.has_pycups and not self.mock_mode:
            conn = self.cups.Connection(host=config.CUPS_SERVER)
            printers = conn.getPrinters()
            target_printer = self.resolve_queue_name(target_printer, printers)
            if target_printer not in printers:
                raise CupsException(f"Assigned printer '{target_printer}' does not exist in CUPS.")
            if not self.is_physical_uri(printers[target_printer].get("device-uri")):
                raise CupsException(f"Assigned printer '{target_printer}' has no physical device URI. Correct its CUPS queue.", error_code="INVALID_PRINTER_URI")
            from app.services.printer_health import observe, queue_attributes
            state, message = observe(queue_attributes(conn, target_printer, printers[target_printer]), force=True)
            if state == "STOPPED":
                # Auto-resume queue after USB reconnect or temporary pause
                self.resume_printer_queue(target_printer)
                attrs = conn.getPrinterAttributes(target_printer)
                state, message = observe(attrs if isinstance(attrs, dict) else printers[target_printer], force=True)
            if state not in ("READY", "BUSY"):
                raise CupsException(message, error_code="PRINTER_UNAVAILABLE")

        # If printable_file was already sliced with custom/odd/even ranges, remove page-ranges / page-set from CUPS options
        if printable_file != file_path:
            options.pop("page-ranges", None)
            options.pop("page-set", None)

        agent_logger.info(f"Submitting {printable_file.name} to target printer '{target_printer}' with options: {options}")

        self.last_prepared_file = printable_file if printable_file != file_path else None

        # File preparation and printer checks are replayable until the spooler call.
        if before_submit is not None and not before_submit():
            return None

        # If in Mock mode or Windows without native CUPS
        if self.mock_mode:
            mock_id = f"cups-{uuid.uuid4().hex[:8]}"
            agent_logger.info(f"[MOCK_CUPS] Successfully submitted simulated print job ID: {mock_id} to '{target_printer}'")
            return mock_id

        # 1. Native pycups submission if installed
        if self.has_pycups:
            try:
                conn = self.cups.Connection(host=config.CUPS_SERVER)
                job_id = conn.printFile(
                    target_printer,
                    str(printable_file),
                    f"Job_{printable_file.name}",
                    options
                )
                agent_logger.info(f"pycups successfully submitted job ID: {job_id} to '{target_printer}'")
                return str(job_id)
            except Exception as e:
                raise CupsException(f"CUPS submission outcome is unknown: {e}. Inspect the queue before retrying.", error_code="SUBMISSION_UNKNOWN") from e

        raise CupsException("CUPS is not available on this station. Install python3-cups.",
                             error_code="CUPS_UNAVAILABLE")

    def monitor_job(self, cups_job_id: str, on_status_callback=None, target_printer: str = None) -> str:
        """
        Checks status of CUPS job until completion, failure, or out-of-paper.
        Calls on_status_callback(status, error_code, message) when paper is empty.
        Returns: COMPLETED, OUT_OF_PAPER, or FAILED
        """
        import time

        printer_name = target_printer or self.printer_name
        validate_queue(printer_name)

        if self.mock_mode:
            time.sleep(2)
            return "COMPLETED"

        # Missing queue entries and timeouts are not proof of completion.
        last_reported = None
        started = time.monotonic()
        while True:
            try:
                if self.has_pycups:
                    conn = self.cups.Connection(host=config.CUPS_SERVER)
                    job_id = int(str(cups_job_id).rsplit("-", 1)[-1])
                    attrs = conn.getJobAttributes(job_id)
                    job_state = attrs.get("job-state")
                    if job_state == 9:
                        return "COMPLETED"
                    if job_state in (7, 8):
                        return "FAILED"
                    from app.services.printer_health import observe
                    info = conn.getPrinterAttributes(printer_name)
                    state, message = observe(info)
                    error_code = None if state in ("READY", "BUSY") else state
                    if job_state == 4 and not error_code:
                        error_code, message = "JOB_HELD", "Print job held. Ask the attendant to resume it."
                    if time.monotonic() - started > 300 and not error_code:
                        error_code, message = "PRINT_DELAYED", "Printer has not confirmed completion. Ask the attendant to check it."
                    observation = (error_code, message)
                    if on_status_callback and observation != last_reported:
                        on_status_callback(status="PRINTING", error_code=error_code, message=message)
                        last_reported = observation
                    time.sleep(2)
                    continue
                raise CupsException("CUPS is not available on this station.")
            except Exception as exc:
                agent_logger.warning(f"Cannot confirm CUPS job {cups_job_id}: {exc}")
                return "STATUS_UNKNOWN"
            time.sleep(2)

    def get_detected_printers(self, force=False) -> list:
        """
        Scans CUPS for all installed and detected printers.
        Extracts CUPS queue name, device URI, IP address (if network-based), and state.
        Returns empty list when no physical/CUPS printers are available.
        """
        printers_list = []

        if self.has_pycups:
            try:
                conn = self.cups.Connection(host=config.CUPS_SERVER)
                cups_printers = conn.getPrinters()
                for name, info in cups_printers.items():
                    from app.services.printer_health import queue_attributes
                    from app.services.printer_problems import heartbeat_diagnostic
                    info = queue_attributes(conn, name, info)
                    uri = info.get("device-uri", "")
                    state_num = info.get("printer-state", 3)
                    state_str = "READY"
                    if state_num == 4:
                        state_str = "BUSY"
                    elif state_num == 5:
                        state_str = "OFFLINE"
                    if not self.mock_mode and not self.is_physical_uri(uri):
                        state_str = "OFFLINE"
                    elif not self.mock_mode:
                        from app.services.printer_health import observe
                        state_str, _ = observe(info, force=force)

                    ip = None
                    if uri:
                        ip_match = re.search(r"://([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+)", uri)
                        if ip_match:
                            ip = ip_match.group(1)

                    printers_list.append({
                        "cups_printer_name": name,
                        "device_uri": uri,
                        "ip_address": ip,
                        "status": state_str,
                        "diagnostic": heartbeat_diagnostic(info),
                        "jobs": 0,
                        "supports_color": info.get("color-supported") if isinstance(info.get("color-supported"), bool) else None,
                        "supports_duplex": any(s.startswith('two-sided') for s in info.get('sides-supported', [])) if 'sides-supported' in info else None,
                    })
                if not self.mock_mode:
                    from app.services.printer_discovery import printer_discovery
                    installed_uris = {p['device_uri'] for p in printers_list}
                    installed_ips = {p['ip_address'] for p in printers_list if p['ip_address']}
                    devices = printer_discovery.scan()
                    # A printer that moved to a new DHCP address keeps printing.
                    for printer in printers_list:
                        moved = printer_discovery.follow(printer['cups_printer_name'], printer['device_uri'], devices)
                        if moved:
                            printer['device_uri'], printer['ip_address'] = moved
                    installed_uris = {p['device_uri'] for p in printers_list}
                    installed_ips = {p['ip_address'] for p in printers_list if p['ip_address']}
                    printers_list.extend(p for p in devices if p['device_uri'] not in installed_uris and p['ip_address'] not in installed_ips)
                return printers_list
            except Exception as e:
                agent_logger.warning(f"Error querying pycups for detected printers: {e}")

        # If in Mock mode and mock fallback is active
        if self.mock_mode:
            # If default PRINTER_NAME is configured, return mock entries
            if self.printer_name:
                return [{
                    "cups_printer_name": self.printer_name,
                    "device_uri": "socket://127.0.0.1:9100",
                    "ip_address": "127.0.0.1",
                    "status": "READY",
                    "jobs": 0,
                }]

        return []

cups_service = CupsService()
