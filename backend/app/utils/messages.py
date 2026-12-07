"""User-facing messages for print eligibility, page ranges and printing outcomes.

Kept in one place so wording stays consistent across checkout, printer
selection, release and refunds.
"""

MESSAGES = {
    "PREVIEW_BUSY": "Previews are busy. Try again shortly.",
    # One order is printed by one printer type.
    "MIXED_COLOUR": "Colour and black and white files need separate orders. Use one colour setting for all files.",
    "MIXED_PAPER_SIZE": "Files with different paper sizes need separate orders. Use one paper size for all files.",

    # Department and station capability, checked before payment.
    "COLOUR_NOT_OFFERED": "This department has no colour printer. Choose another department or switch to black and white.",
    "BW_NOT_OFFERED": "This department has only a colour printer. Choose another department or switch to colour.",
    "COLOUR_NOT_READY": "The colour printer here is not ready. Choose another department or try again later.",
    "BW_NOT_READY": "The black and white printer here is not ready. Choose another department or try again later.",
    "DUPLEX_NOT_OFFERED_BW": "The black and white printer here prints single-sided only. Choose single-sided or another department.",
    "DUPLEX_NOT_OFFERED_COLOUR": "The colour printer here prints single-sided only. Choose single-sided or another department.",
    "NO_PRINTER_READY": "No printer is ready at this station. Choose another department or try again later.",

    # Stations.
    "STATION_OFFLINE": "This station is offline. Choose another department or try again later.",
    "STATION_MAINTENANCE": "This station is under maintenance. Choose another department.",
    "PRINTER_ALREADY_CONFIRMED": "Your printer is already confirmed for this order. To use another printer, cancel for a full refund and order again.",

    # Page ranges.
    "PAGE_FORMAT": "Enter pages like 1-3, 5.",
    "PAGE_START_AT_ONE": "Page numbers start at 1.",
    "PAGE_ORDER": "The first page of a range must come before the last.",
    "PAGE_OUT_OF_RANGE": "This document has {pages} pages.",
    "NO_EVEN_PAGES": "This document has no even pages. Choose another page range.",
    "NO_ODD_PAGES": "This document has no odd pages. Choose another page range.",

    # Printer selection after payment.
    "PRINTER_BW_ONLY": "This printer prints black and white only. Your order is in colour.",
    "PRINTER_COLOUR_ONLY": "This printer is for colour prints only. Your order is black and white.",
    "PRINTER_SINGLE_SIDED": "This printer prints single-sided only. Your order is double-sided.",
    "PRINTER_NOT_READY": "This printer is not ready. Choose another printer or try again later.",
    "NO_SUITABLE_PRINTER": "No suitable printer is ready at this station. Wait for it, or cancel for a full refund.",
    "PRINTER_NO_LONGER_SUITABLE": "Your printer can no longer print this order. Cancel for a full refund.",
}

# Admin console: why a mapped printer is not validated or not ready.
PRINTER_STATUS_REASONS = {
    "STATION_MISSING": "Assigned station not found.",
    "STATION_DISABLED": "Station disabled.",
    "STATION_MAINTENANCE": "Station under maintenance.",
    "STATION_NEVER_CONNECTED": "Station has not connected yet. Start the print agent.",
    "STATION_OFFLINE": "Station offline. Check the print agent and its network.",
    "PRINTER_DISABLED": "Disabled by admin.",
    "QUEUE_NOT_FOUND": "Queue not found on the station. Check the CUPS queue name.",
    "IP_MISMATCH": "IP address differs from the station's CUPS queue.",
    "URI_MISMATCH": "Device URI differs from the station's CUPS queue.",
    "AWAITING_REPORT": "Waiting for the first report from the station.",
    "NOT_REPORTED": "Station stopped reporting this printer.",
    "NOT_PHYSICAL_DEVICE": "Queue is not linked to a physical printer. Check the device URI.",
    "PRINTER_ASLEEP": "Printer in sleep mode. Wake it or turn off sleep.",
    "PRINTER_OFFLINE": "Printer offline, powered off or asleep. Check power and network.",
    "OUT_OF_PAPER": "Out of paper. Load paper.",
    "PAPER_JAM": "Paper jam. Clear the jam.",
    "COVER_OPEN": "Cover open. Close it.",
    "TRAY_MISSING": "Paper tray missing.",
    "OUTPUT_FULL": "Output tray full.",
    "TONER_EMPTY": "Toner empty. Replace the cartridge.",
    "DRIVER_ERROR": "Print filter failed. Check the printer driver.",
    "PRINTER_ERROR": "Printer needs attention.",
    "QUEUE_STOPPED": "Queue paused or not accepting jobs. Resume it in CUPS.",
    "CONFIGURING": "Station is setting up this printer.",
    "UNKNOWN_STATE": "Printer status unknown.",
    "VALIDATING": "Ready. Validates on the next station report.",
    "VALIDATION_FAILED": "Last test failed. Test the connection again.",
    "INACTIVE": "Ready but inactive.",
}

# The availability helper returns these short reasons for printer cards.
PRINTER_REASON_KEYS = {
    "Black and white only": "PRINTER_BW_ONLY",
    "Colour prints only": "PRINTER_COLOUR_ONLY",
    "Single-sided only": "PRINTER_SINGLE_SIDED",
}


def message(key: str, **values) -> str:
    return MESSAGES[key].format(**values) if values else MESSAGES[key]
