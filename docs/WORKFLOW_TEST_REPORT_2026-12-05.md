# Print Workflow Simulation Report (2026-12-05)

Round 1 (the sections after "Round 2") changed no code; Round 2 lists the fixes and re-runs every scenario. Every scenario was run through the real backend API (upload, order, payment, printer selection, station release, agent claim and status) against an in-memory database with demo stations and printers. Payments used the test Razorpay double already used by the backend test suite. The station agent's mock (demo) mode was checked separately.

## Round 2: after fixes (same day)

Decisions applied:

- One order is one printer type. Colour and black and white files in the same order are refused before payment (`MIXED_COLOUR`); the student places two orders and pays twice. In the app, colour is a single global switch on the file configuration page; the per-file settings only show it as a read-only label (`frontend/lib/screens/print_options_screen.dart`, `frontend/lib/screens/document_editor_screen.dart`).
- B&W prints use B&W printers only and colour prints use colour printers only (unchanged).
- After payment the chosen printer stays locked. If it stops working before release, the student cancels for a full refund.
- Wrong release codes are never throttled. The 5-attempt lockout on the server and the 10-attempt limit on the station keypad are removed.
- A failed print refunds only pages that did not come out. The station reads `job-impressions-completed` from CUPS and sends it as `pagesPrinted`. Refund = (amount - base fee) x unprinted / total; nothing printed gives a full refund including the base fee; an unknown count gives a full refund; a "failure" after every page came out is treated as completed with no refund.
- Blank pages added to keep single-sided files one-sided in a mixed order are no longer counted. `total_pages` (used by reports) is the real page count; the file sent to the printer, blanks included, is stored as `output_pages` and used only for refund maths.
- `odd` / `even` with no matching pages is refused ("This document has no even pages.").
- Messages before payment say why: no printer of that type in the department, printer of that type not ready, or single-sided only. Station offline and maintenance messages and page-range messages were reworded. Backend messages live in `backend/app/utils/messages.py`, app messages in `frontend/lib/config/messages.dart`, and the app shows the server's wording for print-eligibility errors.
- Front page: a department dropdown again shows how many stations are ready. Choosing a department lists its stations as Ready, Offline, Maintenance, No printer, or Printer not ready ("Station online, but its printer is not ready."). A station counts as ready only when one of its printers can take a job.
- Printer choice after payment: cards show the type (B&W / COLOUR), double-sided support, and a plain status (Available, Busy, Out of paper, Offline). The queue-name tag and the extra helper text were removed. Picking a printer of the wrong type returns the reason ("This printer prints black and white only. Your order is in colour.").
- Demo printers (`MOCK_CUPS=true`): with nothing set, the station reports two demo printers, `Demo_BW` (B&W, double-sided) and `Demo_Colour` (colour, single-sided), with their capabilities. `MOCK_PRINTERS` sets any list, e.g. `Lab_BW:bw:duplex,Lab_Colour:colour:simplex:offline`. `MOCK_JOB_RESULT` simulates `completed`, `failed`, `failed_after:N` or `out_of_paper`. Setting only `PRINTER_NAME` keeps the old single demo printer.

Round 2 results (all 40 original scenarios plus 8 new ones and the 5-file demo; 51 runs, no errors):

| # | Before | After |
| --- | --- | --- |
| B1 | Colour at CSE: "No colour printer is available at this location." | "This department has no colour printer. Choose another department or switch to black and white." |
| B2 | B&W at MECH: "No black and white printer is available at this location." | "This department has only a colour printer. Choose another department or switch to colour." |
| B3, B4 | "No colour printer here supports double-sided printing." | "The colour printer here prints single-sided only. Choose single-sided or another department." |
| E13 | Colour printer unplugged: "No colour printer is available" | "The colour printer here is not ready. Choose another department or try again later." |
| C1 | `abc`: "Non-numeric page token: 'abc'"; `6`: "Page 6 exceeds document total page count of 5." | "Enter pages like 1-3, 5."; "This document has 5 pages." |
| C2 | `even` on 1 page: printed page 1, charged Rs 2 | Refused: "This document has no even pages." |
| D2, E5 | "Printer selection has already been locked and cannot be switched again." | "Your printer is already confirmed for this order. To use another printer, cancel for a full refund and order again." |
| D3 | "Choose a registered printer at this station." | "This printer prints black and white only. Your order is in colour." |
| E3, E12 | Paid order with no usable printer showed no error (E12) | "No suitable printer is ready at this station. Wait for it, or cancel for a full refund." |
| E6, E7, B5 | "The station has not reported a recent heartbeat." | "This station is offline. Choose another department or try again later." |
| E8 | Locked after 5 wrong codes for 60 s | 12 wrong codes all answered "Invalid"; no lockout |
| F1 | Mixed colour order accepted, B&W printed in colour | Refused: "Colour and black and white files need separate orders. Use one colour setting for all files." |
| F2 | Order recorded 10 pages for 6 real pages | Records 6 pages; 10 sent to the printer |
| G1 | - | Jam after 3 of 10 B&W pages (Rs 20): refund Rs 14 |
| G2 | - | Failure with 0 pages out (Rs 40 colour): refund Rs 40 |
| G3 | - | Failure, page count unknown (Rs 8): refund Rs 8 |
| G4 | - | "Failure" after 6 of 6 pages: order COMPLETED, no refund |
| G5 | - | Mixed colour refused before payment |
| G6 | - | Mixed sides: reports count 6 pages; printer receives 10 |
| G7 | - | 25 wrong codes, then the real code at the same station: released immediately |
| G8 | - | Colour printer reported as non-colour after payment: order shows the "No suitable printer" message |
| 5-file demo | Mixed order printed all 12 pages on the colour printer | Mixed order refused; all-B&W goes to the B&W printer (Rs 24), all-colour to the colour printer (Rs 120) |

All other scenarios behave as before.

Not changed (decide after the printers are bought): a station's check-in still overwrites the admin's colour and double-sided settings with what CUPS reports (issue 2 below). The paid order is no longer silent about it (G8), but the capability still changes automatically. How accurate the printed-page count is depends on the printer model reporting `job-impressions-completed` to CUPS; this needs checking on the real printers.

## Demo setup

| Department | Station | Printers |
| --- | --- | --- |
| CSE | ST-CSE (online) | CSE_BW_Duplex (B&W, duplex), CSE_BW_Simplex (B&W, single-sided) |
| ECE | ST-ECE (online) | ECE_Colour (colour, duplex), ECE_BW (B&W, single-sided) |
| MECH | ST-MECH (online) | MECH_Colour (colour, single-sided), the only printer |
| EEE | ST-EEE1 (heartbeat lost) | EEE1_Colour (colour, duplex) |
| EEE | ST-EEE2 (online) | EEE2_BW (B&W, duplex) |
| LIB | ST-LIB (maintenance) | LIB_BW (B&W, duplex) |

Rates: B&W Rs 2.00 per page, colour Rs 10.00 per page, base fee Rs 0.

## Summary

- 40 scenarios run, grouped below as A to F. Happy paths for B&W, colour, custom pages, copies and double-sided all completed end to end with correct prices and the right printer.
- Capability mismatches (colour at a B&W-only department, double-sided on a single-sided printer) are blocked before payment, so nobody pays for a print that cannot happen.
- 11 problems or gaps found, listed under **Issues needing a decision**. Two are high priority: a paid order cannot move to another working printer when its chosen one breaks, and a station can silently change a printer's colour capability after payment.

## A. Basic flows (all passed)

| # | Scenario | Result |
| --- | --- | --- |
| A1 | CSE, B&W, 4 pages | Rs 8.00. Both B&W printers offered. Released, printed, COMPLETED. |
| A2 | ECE, colour, 3 pages | Rs 30.00. Only ECE_Colour selectable; ECE_BW shown as "Black and white only". Agent received `colour: true`. COMPLETED. |
| A3 | ECE, B&W, 3 pages | Rs 6.00. Only ECE_BW selectable; ECE_Colour shown as "Colour prints only". COMPLETED. |
| A4 | CSE, range `1-3,7`, 2 copies, double-sided | 4 pages x 2 = Rs 16.00. Only the duplex printer selectable. Agent received range, copies and sides correctly. COMPLETED. |
| A5 | MECH, colour, 2 pages | Rs 20.00 on the only (colour) printer. COMPLETED. |
| A6 | EEE, B&W, on the online station | Rs 4.00 on EEE2_BW. COMPLETED. |

## B. Capability mismatch: colour requested where the department has no colour printer

This is the scenario you asked about specifically.

**What happens now**

1. Upload, choose **Colour** on the print options screen.
2. On the order summary, the department dropdown shows CSE with the status **No colour** and the message "This department doesn't have a colour printer available." (`frontend/lib/widgets/department_picker.dart`).
3. The slide-to-pay control stays disabled, so the student cannot pay (`frontend/lib/screens/order_summary_screen.dart`).
4. If the app is bypassed and the API is called directly, the server refuses the order with `COLOR_UNAVAILABLE` "No colour printer is available at this location." No order or payment is created.
5. To continue, the student must either pick another department themselves, or go back and switch to B&W.

| # | Scenario | Server result |
| --- | --- | --- |
| B1 | Colour at CSE (B&W only) | 400 `COLOR_UNAVAILABLE` |
| B2 | B&W at MECH (colour only) | 400 `BW_UNAVAILABLE` (see issue 5) |
| B3 | Colour + double-sided at MECH (colour is single-sided) | 400 `UNSUPPORTED_OPTIONS` |
| B4 | B&W + double-sided at ECE (B&W printer is single-sided) | 400 `DUPLEX_UNAVAILABLE`. The colour printer can do duplex, but it is not used for B&W. |
| B5 | Colour at EEE (colour station offline, other station B&W) | Offline station: 409 `PRINT_SERVER_OFFLINE`. Online station: 400 `COLOR_UNAVAILABLE`. |

Department picker as the app evaluates it:

| Department | B&W | B&W duplex | Colour | Colour duplex |
| --- | --- | --- | --- | --- |
| CSE | Ready | Ready | No colour | No colour |
| ECE | Ready | No double-sided | Ready | Ready |
| MECH | No B&W | No B&W | Ready | No double-sided |
| EEE | Ready (EEE2) | Ready (EEE2) | No colour (EEE1 offline) | No colour |
| LIB | Offline | Offline | Offline | Offline |

Verdict: handled safely. The gap is guidance (issue 4): the student is not told which departments can print in colour.

## C. Custom pages and copies

| Input (5-page PDF) | Result |
| --- | --- |
| `1-3`, `1,3,5`, `odd` | 3 pages, Rs 6.00 |
| `even` | 2 pages, Rs 4.00 |
| `2-2` | 1 page |
| `1-3,2-4` | 4 pages (duplicates removed) |
| ` 1 - 2 , 4 ` | 3 pages (spaces accepted) |
| `all` | 5 pages |
| `0`, `5-2`, `6`, `1-6`, `abc`, `1--3`, `-3`, `3-`, `,` | Rejected with a clear `INVALID_PAGE_RANGE` message |
| `even` on a 1-page document | **Accepted, prints page 1 and charges Rs 2.00** (issue 7) |
| copies 0 or 101 | Rejected (allowed range is 1 to 100) |
| 20 pages x 100 copies, 50 pages x 21 copies | Rejected: 1000 printed pages maximum |
| 4 pages B&W vs colour | Rs 8.00 vs Rs 40.00 |

## D. Several printers at one station

| # | Scenario | Result |
| --- | --- | --- |
| D1 | Colour order at ECE | A release code is generated only for the colour printer. |
| D2 | Choose CSE_BW_Simplex, try to switch, use code at the wrong station, reuse code | Switch refused (`PRINTER_LOCKED`). Code at ECE: `INVALID_OTP`. At CSE: released to CSE-BW2. Reuse: `ALREADY_PRINTED`. |
| D3 | Select the B&W printer for a colour order | Refused, but with the wrong message, "Choose a registered printer at this station." (issue 10) |
| D4 | Codes before a printer is chosen | No codes are shown until the printer is confirmed. |
| D5 | Two students release on the same printer back to back | Both jobs queued and claimed; CUPS queues them in order. |

## E. Failures

| # | Scenario | Result |
| --- | --- | --- |
| E1 | Paper jam after the printer accepted the job | Job FINAL_FAILED, order REFUNDED, full Rs 10.00 refund (issue 6). Old code rejected. |
| E2 | Station cannot download the file | Retried twice, then FINAL_FAILED and refunded. |
| E3 | Colour printer goes offline after payment, before selection | Printer not selectable; order shows "Printer offline. Waiting for it to reconnect." Cancel gives a full refund. |
| E4 | Chosen printer out of paper at release | Release refused: "Printer unavailable. Your code remains valid". After paper is loaded the same code works. |
| E5 | Chosen printer jams permanently; another B&W printer is ready | Order shows "Paper jam. Ask the attendant to clear it." **Cannot move to the working printer** (`PRINTER_LOCKED`). Only option is cancel and refund (issue 1). |
| E6 | Station loses heartbeat after payment | Order shows "Print station offline. Waiting for it to reconnect." New orders at that station refused. |
| E7 | Order at an offline or maintenance station | Refused: `PRINT_SERVER_OFFLINE`, `STATION_UNAVAILABLE`. |
| E8 | 12 wrong codes typed at a station | From the 5th wrong code: `TOO_MANY_ATTEMPTS`, 60 s wait (issue 11). |
| E9 | Code for an unpaid order; code after cancelling | `PAYMENT_NOT_COMPLETED`; cancelled code rejected; refund completed. |
| E10 | Cancel after release, and while printing | Refused: `ORDER_NOT_CANCELLABLE`. |
| E11 | Admin disables the chosen printer after payment | Order shows "Printer unavailable. Ask the attendant for help."; release refused. Cannot switch printer (issue 1). |
| E12 | Station reports the colour printer as not colour-capable after a colour payment | Printer flips to B&W. **Paid order has no printer it can use and shows no error**; new colour orders refused (issue 2). |
| E13 | Printer unplugged or CUPS queue renamed | Marked OFFLINE with a mismatch note; colour orders at that department refused. |
| E14 | Duplicate "completed" events, then "failed" after "completed" | Duplicates ignored; failed-after-completed refused; no refund created. |
| E15 | Tampered payment signature | `INVALID_SIGNATURE`; order stays unpaid; printer selection refused. |

## F. Several files in one order

| # | Scenario | Result |
| --- | --- | --- |
| F1 | File A colour, file B B&W (direct API call) | Priced per file correctly (Rs 20 + Rs 6), but the whole job is sent in colour mode (issue 8). The app itself applies one colour setting to all files. |
| F2 | File A double-sided, file B single-sided | Handled: blank pages are inserted so B prints one-sided on a duplex printer. Order records 10 pages for 6 printed pages (issue 9). |
| F3 | File A pages 1-2 x 2 copies, file B page 4 | 5 pages merged, Rs 10.00, sent as one job with copies 1. Correct. |
| F4 | Colour files at CSE | Refused: `COLOR_UNAVAILABLE`. |

## G. One order with colour and B&W files (B&W printer + colour printer in one department)

Department ECE: ECE_BW (B&W only) and ECE_Colour (colour only). Five PDFs, 12 pages in total: 2 colour (2 + 3 pages), 3 B&W (1 + 4 + 2 pages).

| # | How the order is made | Result |
| --- | --- | --- |
| G1 | 2 colour + 3 B&W, sent directly to the server | Rs 64 (per-file prices correct). All 5 files merged into **one 12-page job in colour mode**. Only ECE_Colour gets a release code; ECE_BW is not selectable ("Black and white only"). One code, one printer. **All 7 B&W pages print on the colour printer.** |
| G2 | App, colour switch off | All 5 files become B&W. Rs 24. One job on ECE_BW. The 5 colour pages print in B&W. |
| G3 | App, colour switch on | All 5 files become colour. Rs 120 (B&W pages charged at the colour rate). One job on ECE_Colour. |

The app has one colour switch per order; the per-file editor cannot set colour per file (`frontend/lib/screens/print_options_screen.dart`). Files are never split between printers: an order is one merged job, one release code and one printer.

## Demo printer (agent mock mode)

Checked by running the station agent with `MOCK_CUPS=true`:

- With `PRINTER_NAME` empty, the demo agent reports **no printers**, so every printer registered for that station is marked OFFLINE.
- With `PRINTER_NAME` set, it reports **exactly one** printer and never reports colour or duplex support.
- Every demo job finishes as COMPLETED after 2 seconds.

So the demo printer cannot show a multi-printer station, a colour and B&W mix, or any failure (jam, out of paper, offline) (issue 3). The scenarios above were therefore run at the API level, acting as the agent.

## Issues needing a decision

| # | Priority | Issue | Seen in |
| --- | --- | --- | --- |
| 1 | High | After payment the chosen printer is locked. If it jams, runs out of toner or is disabled, the student cannot move to another working printer at the same station; the only option is cancel and refund. | E5, E11 |
| 2 | High | Each heartbeat overwrites the admin's colour and duplex settings with what CUPS reports (`backend/app/api/routes/agent.py`, heartbeat). A paid colour order then has no usable printer, the order shows no error, and it waits for a manual cancel or the 7-day auto-refund. | E12 |
| 3 | Medium | Demo (mock) agent supports only one printer, reports no capabilities and never fails, so multi-printer and failure scenarios cannot be demonstrated with demo printers. | Demo check |
| 4 | Medium | When the chosen department has no colour printer, the student sees "No colour" but is not told which departments can print colour, and is not offered a switch to B&W. | B1, B5 |
| 5 | Policy | B&W orders never go to colour printers, and colour printers are never used for B&W. A colour-only department (MECH) cannot print B&W at all, and a B&W double-sided order at ECE fails although the colour printer has duplex. | B2, B4 |
| 6 | Policy | A failure reported after the printer accepted the job gives a full automatic refund, even if some pages already printed. | E1 |
| 7 | Low | `even` on a 1-page document prints page 1 (an odd page) and charges for it, instead of rejecting the range. | C2 |
| 8 | Low | A multi-file order with mixed colour, sent directly to the API, prints the B&W file in colour mode. The app does not allow this mix. | F1 |
| 9 | Low | Blank pages added for mixed single and double-sided files are counted in the order's page total, which reports use for "pages printed". | F2 |
| 10 | Low | Choosing a printer that does not suit the order returns "Choose a registered printer at this station." instead of the real reason (for example, B&W only). | D3 |
| 11 | Low | Wrong codes are limited per station and network address. A kiosk is one address, so after about 5 wrong codes every student at that station waits 60 seconds. | E8 |

## Re-running the simulation

The script is kept outside the repository. From `backend/`:

```
..\.venv\Scripts\python.exe -m pytest -p tests.conftest <path-to>\test_scenarios.py -q
```

Results are written to `sim_results.json` beside the script.
