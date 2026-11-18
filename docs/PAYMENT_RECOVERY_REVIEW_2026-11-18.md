# Payment recovery review, November 18

## Confirmed incident

Order ORD-20261118-90C5FD remained CREATED after the browser closed. Razorpay test API reported a captured INR 3200-paise payment. Normal server reconciliation recovered it to WAITING_FOR_OTP without another payment. No real debit or refund was initiated.

## Fixed

- Background worker now reconciles pending payments independently of the browser. Bounded batches rotate by last check time; failed lookups leave payments pending for retry.
- Checkout checks provider status when reopened and before each pay attempt. Cached checkout details no longer skip the server retry gate.
- Backend checks existing payment evidence before returning checkout, including when the printer is offline. Captured payments are fulfilled rather than offered again. Authorized payments block retry pending capture. Provider failures block retry rather than imply unpaid.
- SQLite payment mutations acquire a write lock because SQLite ignores SELECT FOR UPDATE. MySQL keeps per-order row locks. Existing unique payment/order constraints remain.
- Existing signature, amount/currency checks, duplicate fulfillment protection, and late-capture refund policy remain intact.

## Failure cases checked

Lost browser callback; repeated checkout; simultaneous checkout; simultaneous reconciliation; captured-payment retry; authorization awaiting capture; gateway outage; repeated verification/webhooks; wrong signature/amount/currency; cancellation/late capture and refund behavior covered by payment regression suite.

## Operational requirements and limits

Restart the local launcher to restart its non-reloading worker; refresh the browser after the web build. Production must run the worker and configure signed payment.captured/order.paid webhooks. Localhost cannot directly receive public webhooks; worker polling is the recovery route. Automatic capture must be configured in Razorpay; authorized is not captured and never authorizes printing.

Tests use simulated provider failures and file-backed SQLite concurrency. MySQL concurrency, real network interruption, mobile process death and production webhook delivery still need deployment acceptance testing. These checks do not prove absence of every possible payment flaw. Existing APK/release archives predate these changes.

## Sources

- https://razorpay.com/docs/webhooks/best-practices/ : asynchronous delivery, duplicates, unordered events, polling.
- https://razorpay.com/docs/api/payments/fetch-payments-orders/ : recover provider payment state by order.
- User-supplied DeviQA payment-testing article was reviewed as context; implementation decisions use provider documentation. The supplied YouTube video could not be fetched.
