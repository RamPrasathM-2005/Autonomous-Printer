import '../config/order_limits.dart';

import 'dart:async';
import 'dart:io';

/// Error codes whose server message is shown as written.
const serverWorded = {
  // Reconciliation errors name the exact statement or settlement problem.
  'INVALID_STATEMENT',
  'SETTLEMENT_DATA_INVALID',
  'SETTLEMENT_NOT_PROCESSED',
  'INVALID_DATE',
  'INVALID_ISSUE',
  'COLOR_UNAVAILABLE',
  'BW_UNAVAILABLE',
  'DUPLEX_UNAVAILABLE',
  'UNSUPPORTED_OPTIONS',
  'MIXED_COLOUR',
  'MIXED_PAPER_SIZE',
  'MIXED_BINDING',
  'PRINTER_NO_LONGER_SUITABLE',
  'PRINTER_MISMATCH',
  'PRINTER_UNAVAILABLE',
  'PRINTER_LOCKED',
  'INVALID_PAGE_RANGE',
  'PRINT_SERVER_OFFLINE',
  'STATION_UNAVAILABLE',
  'NO_SUITABLE_PRINTER',
};

class ApiError implements Exception {
  final String message;
  final String? code;
  const ApiError(this.message, {this.code});

  factory ApiError.fromResponse(
    dynamic data, {
    int? statusCode,
    bool authentication = false,
  }) {
    final code = data is Map && data['error'] is String
        ? data['error'] as String
        : null;
    if (code == 'VALIDATION_ERROR' && data is Map) {
      final details = data['details'];
      if (details is List && details.isNotEmpty && details.first is Map) {
        final error = details.first as Map;
        final location = error['loc'];
        const labels = {
          'email': 'email address',
          'password': 'password',
          'otp': 'verification code',
          'copies': 'number of copies',
          'pageRange': 'page range',
          'page_range': 'page range',
          'paperSize': 'paper size',
          'paper_size': 'paper size',
          'sides': 'print sides',
          'orientation': 'orientation',
          'roll_number': 'roll number',
          'rollNumber': 'roll number',
          'full_name': 'name',
          'name': 'name',
          'department': 'department',
          'department_id': 'department',
          'printServerId': 'print station',
          'device_uri': 'printer address',
          'ip_address': 'printer IP address',
          'cups_printer_name': 'printer queue name',
          'price_per_page': 'page price',
          'role': 'account role',
          'phone': 'phone number',
          'items': 'files',
        };
        if (location is List && location.isNotEmpty) {
          final label = labels[location.last];
          if (label != null) {
            return ApiError(
              error['type'] == 'missing'
                  ? 'Enter your $label.'
                  : 'Check the $label and try again.',
              code: code,
            );
          }
        }
      }
    }
    if (authentication && code == 'UNAUTHENTICATED') {
      return const ApiError(
        'Sign-in failed. Check your credentials and try again.',
      );
    }
    if (authentication && code == 'OTP_EXPIRED') {
      return const ApiError('Verification code expired. Request a new code.');
    }
    // Print eligibility messages are written on the server, where the reason is
    // known (no such printer, printer not ready, wrong printer type).
    final serverMessage = data is Map && data['message'] is String
        ? (data['message'] as String).trim()
        : '';
    if (code != null &&
        serverWorded.contains(code) &&
        serverMessage.isNotEmpty) {
      return ApiError(serverMessage, code: code);
    }
    if (code != null) return ApiError.fromCode(code);
    return ApiError(switch (statusCode) {
      401 => 'Your session has expired. Sign in again.',
      403 => 'You do not have permission for this action.',
      413 => 'The request is too large. Upload fewer or smaller files.',
      429 => 'Too many requests. Wait before trying again.',
      502 ||
      503 ||
      504 => 'The service is temporarily unavailable. Try again shortly.',
      _ => 'Unable to complete the request. Try again.',
    });
  }

  factory ApiError.fromCode(String? code) => ApiError(switch (code) {
    'SESSION_EXPIRED' ||
    'UNAUTHENTICATED' => 'Session expired. Refresh to continue.',
    'RATE_LIMITED' => 'Too many attempts. Try again shortly.',
    'NOT_FOUND' => 'This item is no longer available.',
    'STATION_UNAVAILABLE' =>
      'This station is under maintenance. Choose another station.',
    'PRINT_SERVER_OFFLINE' =>
      'Print station offline. Please wait for it to reconnect.',
    'PRINT_SERVER_DISABLED' =>
      'This print station is disabled. Select another station.',
    'WRONG_STATION' => 'Enter the code at the station selected for this order.',
    'PRINTER_UNAVAILABLE' ||
    'INVALID_PRINTER' => 'The selected printer is unavailable at this station.',
    'STATION_RELEASE_REQUIRED' =>
      'Enter your code on the department touchscreen.',
    'PAYMENT_NOT_COMPLETED' =>
      'Complete payment before requesting a release code.',
    'REFUND_DELAYED' =>
      'Order cancelled. Your refund will be processed automatically.',
    'REFUND_FAILED' || 'REFUND_REVIEW_REQUIRED' =>
      'The refund needs review. Check its status with the attendant.',
    'MISSING_DOCUMENT' => 'Select a document.',
    'UNSUPPORTED_TYPE' => 'Choose a PDF, PNG or JPG file.',
    'INVALID_FILENAME' => 'Rename the file and try again.',
    'INVALID_FILE' ||
    'DOCUMENT_TIMEOUT' => 'Unable to process this file. Choose another.',
    'FILE_TOO_LARGE' => 'File exceeds the upload limit. Choose a smaller file.',
    'STORAGE_QUOTA' =>
      'Storage limit reached. Remove unused documents or try again later.',
    'DOCUMENT_EXPIRED' => 'The document retention period has ended. Contact the helpdesk about an existing paid order.',
    'DOCUMENT_INTEGRITY' => 'Document unavailable. Contact the station.',
    'DOCUMENT_IN_USE' => 'This document belongs to an existing order.',
    'INVALID_PAGE_RANGE' => 'Check the page range against this document.',
    'INVALID_QUANTITY' => 'Choose 1 to 100 copies.',
    'ORDER_TOO_LARGE' => 'An order can contain up to 1,000 printed pages, including copies. Reduce the pages or copies.',
    'INCONSISTENT_LAYOUT' =>
      'Use the same paper size, orientation and sides for all files.',
    'DUPLEX_UNAVAILABLE' => 'No black and white printer here prints double-sided. Choose single-sided or another department.',
    'COLOR_UNAVAILABLE' => "This department doesn't have a colour printer available. Choose another department.",
    'BW_UNAVAILABLE' => "This department doesn't have a black and white printer available. Choose another department.",
    'UNSUPPORTED_OPTIONS' => 'No colour printer here prints double-sided. Choose single-sided or another department.',
    'MIXED_COLOUR' => 'Colour and black and white files need separate orders. Use one colour setting for all files.',
    'MIXED_BINDING' => 'Choose the same binding edge for all two-sided files.',
    'MIXED_PAPER_SIZE' => 'Files with different paper sizes need separate orders. Use one paper size for all files.',
    'PRINTER_NO_LONGER_SUITABLE' => 'Your printer can no longer print this order. Cancel for a full refund.',
    'CUPS_JOB_MISMATCH' => 'The printer status could not be confirmed. Ask the attendant.',
    'PRINTER_MISMATCH' =>
      'This printer does not match your order. Choose another printer.',
    'INVALID_EMAIL_DOMAIN' =>
      'Only institutional email addresses ending with @nec.edu.in are allowed.',
    'ORDER_FILE_LIMIT' => orderFileLimitMessage,
    'ADMIN_PASSWORD_REQUIRED' => 'Use administrator password sign-in.',
    'STAFF_VERIFICATION_REQUIRED' =>
      'Open the college staff sign-in page and verify your identity.',
    'STAFF_SIGN_IN_UNAVAILABLE' =>
      'Staff sign-in is unavailable. Contact the helpdesk.',
    'ADMIN_SIGN_IN_REQUIRED' => 'Sign in again with administrator credentials.',
    'ALREADY_PRINTED' =>
      'This job has already been released. Check its print status.',
    'APK_NOT_FOUND' => 'The Android app download is currently unavailable.',
    'CODE_GENERATION_UNAVAILABLE' =>
      'Unable to issue a release code. Try again shortly.',
    'DEPARTMENT_CODE_EXISTS' =>
      'This department code is already in use. Choose another.',
    'DEPARTMENT_NAME_EXISTS' => 'This department name is already in use.',
    'DEPARTMENT_HAS_PRINTERS' =>
      'Reassign the department?s printers before deleting it.',
    'DEPARTMENT_NOT_FOUND' => 'This department is no longer available.',
    'DOCUMENT_PROCESSING_FAILED' =>
      'Unable to prepare these documents. Try fewer or smaller files.',
    'EMAIL_DELIVERY_FAILED' =>
      'Unable to send the verification email. Try again shortly.',
    'EMAIL_EXISTS' =>
      'This email is already registered. Sign in or use another email.',
    'EMAIL_REQUIRED' => 'Enter your email address.',
    'FILE_NOT_FOUND' => 'The stored document is unavailable. Open your order for recovery options.',
    'FORBIDDEN' => 'You do not have permission for this action.',
    'SUPER_ADMIN_REQUIRED' =>
      'Only a super administrator can manage this account.',
    'LAST_SUPER_ADMIN' => 'Keep at least one active super administrator.',
    'INVALID_DEPARTMENT_DATA' => 'Enter a department code and name.',
    'INVALID_ORIGIN' => 'This page cannot submit the request. Reopen the application from its official address.',
    'INVALID_PAYLOAD' =>
      'The request could not be processed. Refresh and try again.',
    'INVALID_PRINTER_URI' => 'Enter a supported printer address and port.',
    'INVALID_REPORT_DATE' => 'Enter a valid report date.',
    'INVALID_ROSTER' => 'Choose a CSV or XLSX file up to 5 MB, with no more than 5,000 rows and 30 columns.',
    'INVALID_TOKEN' => 'Your session is invalid or expired. Sign in again.',
    'JOB_ALREADY_STARTED' =>
      'Printing has started. Ask the attendant before stopping the job.',
    'MAX_ATTEMPTS_EXCEEDED' =>
      'Too many incorrect codes. Request a new verification code.',
    'MISSING_ORDER_ID' => 'Select an order before continuing.',
    'ORDER_CANCELLED' => 'This order was cancelled. Check its refund status.',
    'ORDER_CLOSED' =>
      'This order is closed. Check its payment or refund status.',
    'ORDER_NOT_CANCELLABLE' =>
      'Printing has started or completed. This order cannot be cancelled.',
    'OTP_ALREADY_USED' =>
      'This code has already been used. Check your order status.',
    'OTP_INVALIDATED' => 'Printing has started or completed. This release code is no longer valid.',
    'OTP_NOT_ACTIVE' => 'This order is no longer active. Check its status.',
    'OTP_NOT_FOUND' => 'Request a verification code before continuing.',
    'PATH_TRAVERSAL_DETECTED' =>
      'This file cannot be accessed. Select a valid document.',
    'PREVIEW_BUSY' => 'Previews are busy. Try again shortly.',
    'PREVIEW_TOO_LARGE' =>
      'This document is too large to preview. Try a smaller file.',
    'PRINTER_LOCKED' =>
      'Your printer selection is locked. Use the selected printer.',
    'PRINTER_NOT_FOUND' =>
      'This printer is no longer available. Refresh the printer list.',
    'PRINTER_SELECTION_REQUIRED' =>
      'Confirm a printer in your order before entering the release code.',
    'PRINT_JOB_NOT_FOUND' =>
      'This print job is no longer available. Refresh the job list.',
    'RATE_LIMIT_EXCEEDED' => 'Too many requests. Wait before trying again.',
    'REFUND_NOT_ELIGIBLE' => 'This order is not eligible for a refund. Check its payment and print status.',
    'REQUEST_TOO_LARGE' =>
      'The upload request is too large. Upload fewer or smaller files.',
    'ROLL_EXISTS' =>
      'This roll number is already registered. Sign in or check the number.',
    'SESSION_REVOKED' => 'Your session has ended. Sign in again.',
    'SIMULATION_FORBIDDEN' => 'A simulated station cannot print production orders. Contact the attendant.',
    'STATION_ID_MISMATCH' => 'Station configuration does not match its credentials. Contact the attendant.',
    'STATION_REQUIRED' =>
      'Use an authenticated print station to release this order.',
    'STORAGE_ERROR' =>
      'The document could not be saved. Try uploading again shortly.',
    'STORAGE_FULL' =>
      'Document storage is temporarily unavailable. Try again later.',
    'TOKEN_EXPIRED' => 'Your session has expired. Sign in again.',
    'TOO_MANY_ATTEMPTS' => 'Too many code attempts. Wait before trying again.',
    'UPLOAD_BUSY' => 'Document processing is busy. Try again shortly.',
    'UPLOAD_SIZE_CHANGED' =>
      'The file changed during upload. Select it again and retry.',
    'USER_INACTIVE' => 'Your account is inactive. Contact the administrator.',
    'USER_NOT_FOUND' =>
      'No account was found for this email. Check it or sign up.',
    'INTERNAL_SERVER_ERROR' =>
      'The service encountered a problem. Try again shortly.',
    'VALIDATION_ERROR' => 'Check your entries and try again.',
    'INVALID_OTP' ||
    'RELEASE_FAILED' => 'Code invalid, expired or already used.',
    'OTP_EXPIRED' =>
      'This code was refreshed. Open your order to see the new code.',
    'OTP_NOT_AVAILABLE' ||
    'OTP_ALREADY_ISSUED' => 'Release code unavailable. Check your order.',
    'OTP_UNAVAILABLE' => 'Unable to load the release code. Try again.',
    'PAYMENTS_UNAVAILABLE' =>
      'Online payment is unavailable at this station. Contact the helpdesk.',
    'GATEWAY_UNAVAILABLE' => 'The payment provider could not be reached. Payment status is unknown. Do not pay again if money was debited; check again shortly.',
    'PAYMENT_PROCESSING' => 'Payment confirmation is pending. Check payment status before paying again.',
    'PAYMENT_ALREADY_CONFIRMED' =>
      'Payment is confirmed. Use Check payment status to open your order.',
    'PAYMENT_RECONCILING' || 'PAYMENT_NOT_CAPTURED' || 'PAYMENT_REQUIRED' => 'Payment confirmation is pending. Do not pay again if money was debited. Use Check payment status.',
    'PAYMENT_REFUNDED' => 'Payment refunded.',
    'PAYMENT_MODE_CHANGED' =>
      'This checkout has closed. Check your payment status before placing a new order.',
    'PAYMENT_CONFIGURATION_CHANGED' ||
    'PAYMENT_CONFLICT' ||
    'RECONCILIATION_REVIEW' =>
      'Payment needs review. Contact the station before paying again.',
    'PAYMENT_MISMATCH' ||
    'PAYMENT_REUSED' ||
    'INVALID_SIGNATURE' ||
    'INVALID_GATEWAY_ID' =>
      'Payment could not be verified. Check payment status.',
    'PAYMENT_NOT_CREATED' => 'Payment not started. Retry checkout.',
    'INVALID_MONTH' => 'Select the current month or an earlier one.',
    'INVALID_STATEMENT' => 'The bank statement could not be read.',
    'SETTLEMENT_DATA_INVALID' =>
      'Razorpay returned unexpected data. Try the sync again later.',
    'IDEMPOTENCY_CONFLICT' => 'Order options changed. Review your order.',
    'INVALID_STATE' ||
    'JOB_ALREADY_CLAIMED' => 'Order updated. Check its status.',
    'REPRINT_ALREADY_USED' =>
      'The free reprint has already been used. Contact the helpdesk.',
    'REPRINT_EXPIRED' =>
      'The 24-hour recovery period has ended. Contact the helpdesk.',
    'PRINT_REVIEW_REQUIRED' => 'The print outcome is unconfirmed. Ask the attendant to check the existing job.',
    'REPRINT_PAYMENT_CONFLICT' =>
      'The payment or refund needs review. Contact the helpdesk.',
    'DOCUMENT_MISSING' =>
      'Upload the same document again to recover this order.',
    'DOCUMENT_MISMATCH' => 'Choose the exact same file used for this order.',
    'DOCUMENT_AVAILABLE' => 'The original document is still available.',
    _ => 'Unable to complete the request. Try again.',
  }, code: code);

  @override
  String toString() => message;
}

String userError(
  Object error, {
  String fallback = 'Unable to connect. Try again.',
}) {
  if (error is ApiError) return error.message;
  final errStr = error.toString().toLowerCase();
  if (error is TimeoutException || errStr.contains('timeout')) {
    return 'Connection timed out. Server may be unreachable or busy.';
  }
  if (error is SocketException ||
      errStr.contains('socketexception') ||
      errStr.contains('connection refused') ||
      errStr.contains('failed host lookup') ||
      errStr.contains('network is unreachable')) {
    return 'Server unreachable. Check your Wi-Fi/cellular connection and server address.';
  }
  return fallback;
}

bool canStartCheckout(Map<String, dynamic> result) =>
    result['orderStatus'] == 'CREATED' &&
    const {'NOT_STARTED', 'NOT_ATTEMPTED', 'FAILED'}.contains(result['status']);

String paymentStatusMessage(
  Map<String, dynamic> result, {
  String? checkoutMessage,
}) => switch (result['status']) {
  'NOT_STARTED' =>
    'Checkout has not started for this order. You can try payment again.',
  'REVIEW_REQUIRED' => 'Payment needs review. Contact the helpdesk with your order ID before paying again.',
  'AUTHORIZED' => 'Your bank approved the payment, but confirmation is still pending. Do not pay again. Check again shortly.',
  'NOT_ATTEMPTED' =>
    checkoutMessage == null
        ? 'No payment was recorded. If money was debited, check again before retrying.'
        : '$checkoutMessage If money was debited, check again before retrying.',
  'FAILED' => 'The payment provider reports that this payment failed. You can retry checkout. If money was debited, contact the helpdesk with your order ID.',
  'REFUNDED' => 'This payment has been refunded. Check your payment account for the credit.',
  'CANCELLED' || 'EXPIRED' =>
    'This order is closed. Check its refund status in Your Print Orders.',
  _ => 'Payment confirmation is still pending. Do not pay again if money was debited. Check again shortly or contact the helpdesk with your order ID.',
};
