# Printer workflow retest · 7 December 2026

Tested commit `d6517d3` using the real backend API, isolated SQLite fixtures, simulated stations and printers, and a fake payment gateway. The 51 historical runs comprise 48 workflow recordings and three five-file demos. The recording harness can capture exceptions without failing pytest, so its JSON output was also checked for exceptions, missing cases and changes from the previous run.

## Results

| Check | Result |
| --- | --- |
| Historical workflow recordings and five-file demos | 51 ran, zero recorded exceptions or outcome regressions |
| New binding scenarios | 2 passed |
| Backend workflow regression tests | 36 passed |
| Full print-agent suite | 97 passed, 1 skipped |
| Targeted Flutter upload, retry and layout tests | 24 passed |

Compared with the previous recordings, 12 cases gained a job status field in successful status-update responses. HTTP responses, order outcomes and refund amounts otherwise matched after ignoring generated IDs.

## Scenario results

| Cases | Observed behaviour |
| --- | --- |
| A1–A3 | CSE black-and-white and both ECE printer types completed on their matching queues. |
| A4–A6 | Custom pages with two duplex copies completed, MECH colour completed, and EEE black-and-white completed via its online station. |
| B1–B2 | CSE refused colour without a colour printer. MECH refused black-and-white with only a colour printer. |
| B3–B6 | Unsupported duplex was refused. Offline stations were excluded and the department eligibility matrix matched the previous run. The matrix mirrors the frontend rule using backend station data. |
| C1–C4 | Page ranges, empty even selections, copy limits and colour versus black-and-white pricing matched the previous run. |
| D1–D5 | Only eligible printers could be selected. A code could release only at its assigned station after printer confirmation. Changing the locked printer and reusing the released code were rejected. Two students could release separate jobs for the same queue. |
| E1–E2 | The simulated jam after CUPS acceptance ended the job. Download failure exhausted its retries. |
| E3–E5 | Loss of a printer before or after selection produced a clear error. Reloading paper allowed release. A locked printer could not be switched, and cancellation before release produced a refund. |
| E6–E9 | Offline and maintenance states blocked new orders. Invalid codes, unpaid orders and cancelled orders could not release. |
| E10–E13 | Cancellation after release was blocked. Disabled, changed and missing printers were rejected or exposed as unavailable. |
| E14–E15 | Duplicate completion was accepted without changing the final state. A later failure was refused. Invalid payment verification left the order unpaid. |
| F1–F4 | Mixed colour was rejected. Mixed simplex and duplex, and custom ranges with copies, kept their previous output settings. Colour multi-file checkout was blocked at CSE. |
| G1–G4 | Jam after 3 of 10 pages refunded ₹14 of ₹20. Zero and unknown page counts gave full refunds. A failure report after all pages printed completed the order without refund. |
| G5–G8 | Mixed colour was rejected, report totals excluded blank padding, a correct release code worked after invalid inputs, and a paid order showed when no suitable printer remained. |
| Five-file demos | Two colour plus three black-and-white files were refused before payment. All five as black-and-white completed on ECE-BW for ₹24. All five as colour completed on ECE-CLR for ₹120. Both completed simulations accounted for 12 pages. |
| New binding cases | A mixed long-edge and short-edge order returned `MIXED_BINDING`. A short-edge plus single-sided order reached station release with `two-sided-short-edge` intact. |

The backend regression run also checked stale events, changes after payment or release, mismatched CUPS job IDs, partial-print reporting, shared-document recovery and retention. Physical printer output, page counters during jams or power loss, and live gateway behaviour remain unverified.
