# Printer payment security review

Achuppori handles its own checkouts, refunds and admin reporting. The NEC Fee Portal uses its own student and payment records.

## Changes

- Refresh order/payment records under locks before capture decisions, including webhook delivery.
- Validate captured amount and currency against both local payment and order records.
- Validate refund ID, payment ID, amount, currency and provider status before recording completion. Reconcile pending refunds under the same order/refund lock order used by refund creation.
- Record and refund valid captures arriving after cancellation, expiry or failure without generating print jobs or OTPs. Duplicate completed-refund notifications are harmless. Closed checkouts cannot advance the frontend.
- Keep only reconciliation fields in new stored gateway payloads; omit payer contact/card data and remove payment-route debug prints. Existing historical payloads are not rewritten.
- Add printer/source labels to new gateway orders for merchant identification only.

## Operational requirements and limits

- Keep backend keys private and use a separately configured printer webhook secret. Replace credentials previously shared publicly or committed; no credentials were changed by this review.
- Configure the deployed HTTPS webhook for payment.captured and order.paid and monitor unsuccessful delivery. Unknown gateway orders are ignored, allowing the merchant account to serve separate applications.
- Keep the API and reconciliation worker running. The worker polls pending gateway orders after a browser closes and reconciles outstanding refunds. A pending order requires provider confirmation before the app releases a print code.
- Checkout retries use a stable merchant receipt. When order creation returns an uncertain result, recovery checks the receipt, application, local order, amount and currency.
- New refunds use a durable request ID and the same request body on retry. After an interruption, the worker checks provider records first. Ambiguous matches, legacy submissions without a known idempotency key, and definitive gateway failures require admin review.
- In Admin → Reports, export the Excel report and open **Payments**. It includes pending checkouts before a print job exists. Timestamps are displayed in IST (UTC+05:30); storage and filtering use UTC. The period uses checkout creation time. Requested, captured, refunded and net captured are application records. Use Razorpay settlement data to check bank deposits.
- Refunds initiated directly in the merchant dashboard are not automatically imported by this change. Reconcile those operationally before retrying/releasing any affected order.
- Local tests use an isolated SQLite database and a mocked provider. They do not prove MySQL row-lock concurrency, production webhook delivery, live capture/refund, SMTP or physical printing. Validate those in staging before production rollout.
- This update uses the existing database schema. On a team laptop run `python run-local.py setup` to sync pinned dependencies, then `python run-local.py run --build`.
