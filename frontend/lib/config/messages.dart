/// User-facing messages for printing eligibility and page selection.
///
/// Kept in one place so the wording matches across screens.
class AppMessages {
  AppMessages._();

  // Sign-in.
  static String codeSent(String email) =>
      'Code sent to $email. Not in your inbox? Check Spam.';

  // Cancelled orders. A refund is complete only when the order is refunded.
  static const orderRefunded = 'This order was cancelled and refunded.';
  static const refundInProgress =
      'This order was cancelled. Your refund is in progress.';

  // Page selection.
  static const noEvenPages = 'This document has no even pages.';
  static const noOddPages = 'This document has no odd pages.';
  static const invalidPages = 'Enter valid pages within this document.';
  static String noPagesIn(String file) => 'Choose valid pages for $file.';

  // Station and department status.
  static const ready = 'Ready';
  static const offline = 'Offline';
  static const maintenance = 'Maintenance';
  static const printerNotReady = 'Printer not ready';
  static const noPrinter = 'No printer';
  static const allDepartments = 'All Departments';
  static const allDepartmentsCampus = 'All Departments (Campus Wide)';
  static const allDepartmentsDetail = 'Show all stations across campus';
  static const selectDepartment = 'Select Department';
  static const loadingDepartments = 'Loading departments...';
  static const noStations = 'No print station';
  static String onlineCount(int ready) => '($ready online)';
  static const stationsFailed = 'Could not load stations.';
  static String readyCount(int ready, int total) =>
      '$ready of $total ${total == 1 ? 'station' : 'stations'} ready';

  static const stationOffline = 'Station offline.';
  static const stationMaintenance = 'Station under maintenance.';
  static const stationNoPrinter = 'No printer is set up at this station.';
  static const stationPrinterNotReady =
      'Station online, but its printer is not ready.';

  // Department choice before payment.
  static const departmentOffline =
      'Printers in this department are offline. Choose another department.';
  static const noColourPrinter =
      'This department has no colour printer. Choose another department or switch to black and white.';
  static const noBwPrinter =
      'This department has only a colour printer. Choose another department or switch to colour.';
  static const colourNotReady =
      'The colour printer here is not ready. Choose another department or try again later.';
  static const bwNotReady =
      'The black and white printer here is not ready. Choose another department or try again later.';
  static String noDuplex(bool colour) =>
      'The ${colour ? 'colour' : 'black and white'} printer here prints single-sided only. Choose single-sided or another department.';
  static const noColour = 'No colour';
  static const noBw = 'No B&W';
  static const noDoubleSided = 'Single-sided only';

  // Printer choice after payment.
  static const printerAvailable = 'Available';
  static const printerBusy = 'Busy';
  static const noMatchingPrinter =
      'No suitable printer is ready. Wait for it, or cancel for a full refund.';
  static const noPrintersAtStation = 'No printers at this station.';
  static const selectPrinter = 'Select a printer';
  static const confirmPrinter = 'Confirm printer';
  static const printerLocked = 'Locked';

  // Admin printer list: why a printer is not validated or not ready.
  static const _printerReasons = {
    'STATION_MISSING': 'Station not found',
    'STATION_DISABLED': 'Station disabled',
    'STATION_MAINTENANCE': 'Station under maintenance',
    'STATION_NEVER_CONNECTED': 'Station never connected',
    'STATION_OFFLINE': 'Station offline',
    'PRINTER_DISABLED': 'Disabled by admin',
    'QUEUE_NOT_FOUND': 'Queue not found on station',
    'IP_MISMATCH': 'IP address mismatch',
    'URI_MISMATCH': 'Device URI mismatch',
    'AWAITING_REPORT': 'Waiting for station report',
    'NOT_REPORTED': 'Not reported by station',
    'NOT_PHYSICAL_DEVICE': 'Not a physical printer',
    'PRINTER_ASLEEP': 'Printer asleep',
    'PRINTER_OFFLINE': 'Printer offline or asleep',
    'OUT_OF_PAPER': 'Out of paper',
    'PAPER_JAM': 'Paper jam',
    'COVER_OPEN': 'Cover open',
    'TRAY_MISSING': 'Paper tray missing',
    'OUTPUT_FULL': 'Output tray full',
    'TONER_EMPTY': 'Toner empty',
    'DRIVER_ERROR': 'Print filter failed',
    'PRINTER_ERROR': 'Needs attention',
    'QUEUE_STOPPED': 'Queue paused or rejecting jobs',
    'CONFIGURING': 'Setting up',
    'UNKNOWN_STATE': 'Status unknown',
    'VALIDATING': 'Validating',
    'VALIDATION_FAILED': 'Last test failed',
    'INACTIVE': 'Inactive',
  };

  static const _printerAlerts = {
    'OUT_OF_PAPER': 'Out of paper',
    'PAPER_LOW': 'Paper low',
    'TRAY_MISSING': 'Paper tray missing',
    'OUTPUT_FULL': 'Output tray full',
    'TONER_EMPTY': 'Toner empty',
    'TONER_LOW': 'Toner low',
    'PAPER_JAM': 'Paper jam',
    'COVER_OPEN': 'Cover open',
    'SLEEP': 'Sleep mode',
    'OFFLINE': 'Offline',
    'PAUSED': 'Paused',
    'NOT_ACCEPTING': 'Rejecting jobs',
    'DRIVER_ERROR': 'Filter failed',
  };

  /// Short label for a printer status reason code; null when ready.
  static String? printerReason(String? code) =>
      code == null ? null : _printerReasons[code] ?? 'Not ready';

  static String printerAlert(String code) => _printerAlerts[code] ?? code;

  static String printerState(String state) => switch (state.toUpperCase()) {
    'READY' => printerAvailable,
    'BUSY' => printerBusy,
    'OUT_OF_PAPER' => 'Out of paper',
    'OFFLINE' => offline,
    'DISABLED' => 'Disabled',
    'STOPPED' => 'Paused',
    'ERROR' => 'Needs attention',
    _ => 'Not ready',
  };
}
