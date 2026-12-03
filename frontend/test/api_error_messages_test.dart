import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/api_error.dart';

void main() {
  test(
    'checkout can resume only on an open order with a retryable outcome',
    () {
      for (final status in ['FAILED', 'NOT_STARTED', 'NOT_ATTEMPTED']) {
        expect(
          canStartCheckout({'orderStatus': 'CREATED', 'status': status}),
          isTrue,
        );
        expect(
          canStartCheckout({'orderStatus': 'CANCELLED', 'status': status}),
          isFalse,
        );
      }
      for (final status in [
        'AUTHORIZED',
        'PENDING',
        'SUCCESS',
        'REVIEW_REQUIRED',
        null,
      ]) {
        expect(
          canStartCheckout({'orderStatus': 'CREATED', 'status': status}),
          isFalse,
        );
      }
    },
  );
  test('validation names the field without echoing server payloads', () {
    final error = ApiError.fromResponse({
      'error': 'VALIDATION_ERROR',
      'message': 'secret-password',
      'details': [
        {
          'loc': ['body', 'email'],
          'type': 'value_error',
          'msg': 'secret-password',
        },
      ],
    });
    expect(error.message, 'Check the email address and try again.');
    expect(
      ApiError.fromResponse({
        'error': 'VALIDATION_ERROR',
        'details': [
          {
            'loc': ['body', 'secret-field'],
            'type': 'missing',
          },
        ],
      }).message,
      isNot(contains('secret-field')),
    );
  });
  test('sign-in expiry does not recommend paid-order recovery', () {
    expect(
      ApiError.fromResponse({
        'error': 'OTP_EXPIRED',
      }, authentication: true).message,
      'Verification code expired. Request a new code.',
    );
    expect(ApiError.fromCode('OTP_EXPIRED').message, contains('Open your order'));
  });
  test('refund and release errors do not assert unconfirmed outcomes', () {
    expect(
      ApiError.fromCode('REFUND_FAILED').message,
      isNot(contains('cancelled')),
    );
    expect(ApiError.fromCode('ALREADY_PRINTED').message, contains('released'));
    expect(
      ApiError.fromCode('STATION_UNAVAILABLE').message,
      contains('maintenance'),
    );
    expect(ApiError.fromCode('ORDER_TOO_LARGE').message, contains('1,000'));
  });
  test('proxy errors and unknown codes never expose raw diagnostics', () {
    expect(
      ApiError.fromResponse(null, statusCode: 503).message,
      contains('temporarily unavailable'),
    );
    expect(
      ApiError.fromResponse({
        'error': 'UNKNOWN',
        'message': '/private/key secret',
      }).message,
      'Unable to complete the request. Try again.',
    );
  });
}
