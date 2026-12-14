# Payments and reconciliation

Students pay through Razorpay. The college's Razorpay account is shared with the fee portal, so its settlements to the bank contain both fee and printing money. Achuppori identifies its own transactions by the `printer_` receipt prefix and its stored payment IDs.

## How a payment is confirmed

1. The server prices the order and creates a Razorpay order for that exact amount, with receipt `printer_<hash of order id>` and notes `source_app=achuppori`, `collection_head=PRINTER`. The browser never supplies the amount.
2. After checkout the browser sends the payment ID and signature. The server checks the HMAC signature against the order ID it stored, then fetches the payment from Razorpay and requires `captured`, the same order, amount and currency, and no refund.
3. Only then does the order get its release code and print job. A capture is applied once; the same payment cannot pay for a second order.
4. If the browser is closed before step 2, the worker confirms the payment itself, and the Razorpay webhook (`payment.captured`, `order.paid`) does the same. All three paths run the same checks.
5. A payment captured after the order was cancelled or its document expired is refunded automatically; no release code is issued.

Unconfirmed checkouts are checked every 15 seconds for 48 hours, then every six hours until 15 days old, then no longer. A payment whose Razorpay record contradicts ours (different amount, already refunded, used by another order) is marked for review, audited, and shown on the Reconciliation page; it does not mark the worker unhealthy.

## Refunds

Refunds are requested with an idempotency key, so a retry never creates a second refund. Rejections (for example a low Razorpay balance) are retried every 30 minutes up to 48 times, then listed for review. Paid orders not printed within 7 days are cancelled and refunded automatically.

A full refund made in the Razorpay dashboard reaches Achuppori through the `refund.created` or `refund.processed` webhook or the next settlement sync. For an unreleased order, the refund record, job cancellation and code revocation commit together. A refund cannot recall a job that has already been released to the printer.

On older installations, the worker repairs queued orders with a recorded full gateway refund. The station checks for a refund before accepting a code even while repair is pending. Partial dashboard refunds still require staff review.

## Reconciliation page

For the December 14 upgrade, use test credentials and keep `RAZORPAY_LEGACY_MODE=live` for the previous release's records. New checkouts store their gateway mode. The worker skips checkouts and refunds from the other mode. Finish live transactions before changing credentials. An old checkout cannot be resumed with a test key.

Use only the test dashboard during this window. Switching keys does not create a separate database. Orders, general reports and station history can include test activity. Test-mode statements cannot verify actual college deposits.

Admin console, **Reconciliation**. It follows every printing payment from the order to the college bank account for one month (dates in IST).

The collection month uses the first confirmed capture time. An earlier signed `payment.captured` event can correct a delayed confirmation. For historical payments without a capture time, the report uses the synced gateway transaction date when available and otherwise falls back to checkout creation. The separate Payments sheet in the general reports export still lists checkouts by creation date.

| Figure | Meaning |
|---|---|
| Collected | Captured printing payments in the month; refunds shown below it |
| Bank verified | Net amount (after Razorpay fee and tax) in settlements matched to a bank credit |
| Settled, bank not checked | Paid out by Razorpay, not yet matched to the bank statement |
| Awaiting settlement | Not yet paid out by Razorpay (normally two to three working days) |

**Sync** downloads the month's settlement report from Razorpay (read-only). The worker also syncs the current and previous month every hour. A payment made late in a month is settled the next month; that month is synced too.

**Upload bank statement** accepts CSV or XLSX. Convert Excel `.xls` files first. A UTR (Unique Transaction Reference) identifies the bank transfer. The importer looks for a complete reference in a credit row and compares the amount in paise. It skips ambiguous references, unrecognized transaction types and amounts with more than two decimal places. A matching reference with a different amount appears under Differences. Unrelated rows are discarded.

**Upgrade note.** Run the normal schema upgrade before starting the new API and worker. It adds the nullable `payments.captured_at` column. Existing statement matches are preserved. If statements were imported with the older matcher, recheck them against the original bank export. Clear any suspect verification before uploading again, since a verified match is skipped on reimport.

**Enter bank credit** (row menu on a settlement) records the credit date and reference by hand when no statement export is available. Every verification is audited with the administrator's name. If Razorpay later changes a settlement's amount, UTR or status, its bank verification is cleared and must be checked again.

**Export** produces an Excel workbook (Summary, Differences, Settlements, Transactions) for the accounts office.

### Differences

| Difference | What to do |
|---|---|
| Paid at Razorpay, order not confirmed | The worker normally confirms it within minutes. If it stays, open the order and check its status. |
| Paid at Razorpay, no matching order | A `printer_` payment with no order record. Find it in Razorpay and refund it. |
| Payment does not match Razorpay | Compare the payment in Razorpay with the order; refund or contact the student. |
| Payment / refund amount differs | Razorpay and Achuppori disagree on an amount; check both records. |
| Payment not settled | A live payment is not in any settlement 7 days after capture; ask Razorpay support. |
| Refunded at Razorpay, not recorded | Usually recorded automatically on the next sync; if it stays, check the order. |
| Refund missing from settlements | A completed refund was not deducted in any settlement after 7 days. |
| Refund needs review | Razorpay rejected or failed the refund repeatedly; refund manually, then mark reviewed. |
| Settlement failed | Razorpay could not pay the bank; check the bank account details in Razorpay. |
| Settlement differs from its transactions | Razorpay's settlement total differs from the sum of its transactions (adjustments, holds); check the settlement in Razorpay. |
| Bank credit differs from settlement | The bank credited a different amount than Razorpay settled. |

After investigating, **Review** records the resolution; the difference stays listed as reviewed with that note.

## Monthly routine for accounts

1. In the first week of the month, open Reconciliation for the previous month and press **Sync**.
2. Download that month's bank statement and upload it. Upload the next month's statement too if settlements fall in its first days.
3. Resolve or review every difference, then **Export** and file the workbook.

## Security

- Razorpay keys and the webhook secret are only in `/etc/achuppori/backend.env` on the server. The browser receives only the public key ID.
- The webhook verifies its signature over the raw body and runs off the request loop, so a slow gateway call cannot stall the API.
- Payment create, verify and status calls are rate limited per order (60 a minute).
- Reconciliation endpoints require an administrator, are audited, rate limited (sync and statement upload) and never cached. Statement uploads are limited to 5 MB and 20,000 lines, with ZIP size checks for XLSX.
- Exported spreadsheets neutralise formulas in text cells.
