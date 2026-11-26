import 'dart:async';
import 'dart:io';

class ApiError implements Exception {
  final String message;
  final String? code;
  const ApiError(this.message, {this.code});

  factory ApiError.fromCode(String? code) => ApiError(switch (code) {
    'SESSION_EXPIRED' ||
    'UNAUTHENTICATED' => 'Session expired. Refresh to continue.',
    'RATE_LIMITED' => 'Too many attempts. Try again shortly.',
    'NOT_FOUND' => 'This item is no longer available.',
    'STATION_UNAVAILABLE' || 'PRINT_SERVER_OFFLINE' =>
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
    'REFUND_FAILED' || 'REFUND_REVIEW_REQUIRED' =>
      'Order cancelled. Refund needs review by the attendant.',
    'MISSING_DOCUMENT' => 'Select a document.',
    'UNSUPPORTED_TYPE' => 'Choose a PDF, PNG or JPG file.',
    'INVALID_FILENAME' => 'Rename the file and try again.',
    'INVALID_FILE' ||
    'DOCUMENT_TIMEOUT' => 'Unable to process this file. Choose another.',
    'FILE_TOO_LARGE' => 'File exceeds the upload limit. Choose a smaller file.',
    'STORAGE_QUOTA' => 'Upload limit reached. Contact the station.',
    'DOCUMENT_EXPIRED' => 'Document expired. Upload it again.',
    'DOCUMENT_INTEGRITY' => 'Document unavailable. Contact the station.',
    'DOCUMENT_IN_USE' => 'This document belongs to an existing order.',
    'INVALID_PAGE_RANGE' => 'Check the page range against this document.',
    'INVALID_QUANTITY' => 'Choose 1 to 100 copies.',
    'ORDER_TOO_LARGE' => 'Too many pages. Reduce the selection or copies.',
    'INCONSISTENT_LAYOUT' =>
      'Use the same paper size, orientation and sides for all files.',
    'DUPLEX_UNAVAILABLE' => 'No ready printer supports double-sided printing. Choose single-sided or another station.',
    'COLOR_UNAVAILABLE' =>
      'No ready colour printer. Choose black and white or another station.',
    'UNSUPPORTED_OPTIONS' => 'No ready printer supports colour and double-sided together. Change either option.',
    'INVALID_EMAIL_DOMAIN' =>
      'Only institutional email addresses ending with @nec.edu.in are allowed.',
    'VALIDATION_ERROR' => 'Check your entries and try again.',
    'INVALID_OTP' ||
    'RELEASE_FAILED' => 'Code invalid, expired or already used.',
    'OTP_EXPIRED' => 'Code expired. Reopen your paid order for a new code.',
    'OTP_NOT_AVAILABLE' ||
    'OTP_ALREADY_ISSUED' => 'Release code unavailable. Check your order.',
    'OTP_UNAVAILABLE' => 'Unable to load the release code. Try again.',
    'PAYMENTS_UNAVAILABLE' => 'Payments unavailable. Try again later.',
    'GATEWAY_UNAVAILABLE' => 'The payment provider could not be reached. Payment status is unknown. Do not pay again if money was debited; check again shortly.',
    'PAYMENT_PROCESSING' => 'Your bank approved the payment, but confirmation is pending. Do not pay again. Use Check payment status.',
    'PAYMENT_ALREADY_CONFIRMED' =>
      'Payment is confirmed. Use Check payment status to open your order.',
    'PAYMENT_RECONCILING' || 'PAYMENT_NOT_CAPTURED' || 'PAYMENT_REQUIRED' => 'Payment confirmation is pending. Do not pay again if money was debited. Use Check payment status.',
    'PAYMENT_REFUNDED' => 'Payment refunded.',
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
    'IDEMPOTENCY_CONFLICT' => 'Order options changed. Review your order.',
    'INVALID_STATE' ||
    'JOB_ALREADY_CLAIMED' => 'Order updated. Check its status.',
    'REPRINT_ALREADY_USED' =>
      'The free reprint has already been used. Contact the helpdesk.',
    'REPRINT_EXPIRED' || 'DOCUMENT_EXPIRED' =>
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
  if (errStr.contains('nec.edu.in') || errStr.contains('institutional email')) {
    return 'Only institutional email addresses ending with @nec.edu.in are allowed.';
  }
  return fallback;
}

String paymentStatusMessage(Map<String, dynamic> result) =>
    switch (result['status']) {
      'NOT_STARTED' =>
        'Checkout has not started for this order. You can try payment again.',
      'REVIEW_REQUIRED' => 'Payment needs review. Contact the helpdesk with your order ID before paying again.',
      'AUTHORIZED' => 'Your bank approved the payment, but confirmation is still pending. Do not pay again. Check again shortly.',
      'NOT_ATTEMPTED' => 'No payment attempt was found for this order. You can continue with payment. If money was debited, wait and check again.',
      'FAILED' => 'The payment provider reports that this payment failed. You can retry checkout. If money was debited, contact the helpdesk with your order ID.',
      'REFUNDED' => 'This payment has been refunded. Check your payment account for the credit.',
      'CANCELLED' || 'EXPIRED' =>
        'This order is closed. Check its refund status in Your Print Orders.',
      _ => 'Payment confirmation is still pending. Do not pay again if money was debited. Check again shortly or contact the helpdesk with your order ID.',
    };
