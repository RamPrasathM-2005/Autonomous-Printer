# Printer payment security review

Scope: printer backend only. Fee Portal remains independent; no shared database or student integration was introduced.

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
- Keep the reconciliation worker running for pending refunds. Capture recovery currently uses checkout verification, the reconcile endpoint and webhooks; there is no periodic sweep of all abandoned gateway orders.
- A timeout or crash during refund submission can leave an uncertain outcome. Review Razorpay before retrying; the application deliberately does not issue another automatic refund.
- Refunds initiated directly in the merchant dashboard are not automatically imported by this change. Reconcile those operationally before retrying/releasing any affected order.
- Local tests use an isolated SQLite database and a mocked provider. They do not prove MySQL row-lock concurrency, production webhook delivery, live capture/refund, SMTP or physical printing. Validate those in staging before production rollout.
- No database schema changes, deployment, commits, pushes or service startup are included.
