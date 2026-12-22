# Achuppori: Self-Service Campus Printing

Achuppori lets students at National Engineering College print documents without waiting at a counter. A student uploads a file from their phone or laptop, pays online, walks to a department print station, enters a code on the touchscreen, and collects the pages. Nobody needs to staff the printer.

## The problem it solves

Printing on campus used to mean carrying a pen drive to a shop or a department office, waiting in a queue, and paying in cash. Staff had to handle files, collect money and keep records by hand. Achuppori moves all of that online:

- Students print from their own device, any time a station is open.
- Payment is online and recorded against each order, so there is no cash handling.
- Printing starts only when the student is standing at the printer, so nobody else picks up their pages.
- The college gets accurate records of pages printed and money collected per department, for its reports.

## Who uses it

| User | What they do |
| --- | --- |
| **Students** | Sign in with their college email, upload files, choose print options, pay, and release the print at a station. |
| **Department administrators** | Manage printers and stations, set prices, watch printer status, handle refunds, and download usage reports. |
| **Print stations** | A Raspberry Pi with a touchscreen beside each printer. It accepts release codes and sends jobs to the printer. |

## How a print works

1. **Sign in.** The student signs in with a one-time code sent to their college email. There are no passwords.
2. **Upload.** PDF, Word (.docx), JPG or PNG files, up to 10 per order. The student sees a preview and can pick pages, copies, colour and double-sided printing.
3. **Choose a station.** The app shows which departments have a printer ready.
4. **Pay.** The price comes from the page count and the rates the administrator set. Payment goes through Razorpay.
5. **Get the release code.** After payment the student picks a printer and receives a 6-digit code, both in the app and by email.
6. **Release at the printer.** At the station, the student types the code on the touchscreen. The station downloads the document and prints it.
7. **Done.** The order is marked complete and the student gets a "Print complete" email.

## What students can count on

- **The code works until the print is taken.** It does not expire. If it is not used within 24 hours, the app shows a fresh code; there is nothing to pay again.
- **Money is returned automatically.** If a print fails, the order is cancelled, or it is not printed within 7 days, the payment is refunded.
- **Files are not kept.** A printed document is deleted within 2 hours. An upload that was never paid for is deleted after 24 hours.
- **Clear updates.** Two emails per order: payment confirmed (with the code) and print complete. The bell in the app also shows cancellations and refunds.
- **Recovery when something goes wrong.** If a paid document goes missing, the student can upload the same file again or cancel for a full refund.

## What administrators get

- A dashboard of live printer and station status, including paper jams, empty toner and stations that are offline.
- Printer, station, department and user management with search and filters.
- Pricing control per page, for colour and black and white.
- Reports of completed prints only: pages and revenue per department and per printer, exportable for college records.
- Reconciliation of every payment with Razorpay settlements and the college bank statement.
- An audit log of payments, refunds and administrative actions.

## How the parts fit together

```text
Student phone / browser
        |  upload, pay, view code
        v
College server (nec.edu.in/achuppori)
  - Web app and API
  - Background worker: emails, refunds, cleanup
  - Database
        ^
        |  stations connect out to the server; the server never connects in
        v
Department print station (Raspberry Pi + touchscreen)
        |
        v
     Printer
```

| Part | Built with | Role |
| --- | --- | --- |
| Web and Android app | Flutter | Student ordering, payment and the administrator dashboard |
| Backend API | FastAPI (Python) | Orders, documents, payments, release codes, reports |
| Worker | Python | Payment and refund checks, settlements, emails, file cleanup |
| Print agent | Python, Flask, CUPS | Runs on each station, takes codes and drives the printer |

## Security in short

- Students sign in with email codes only; no passwords are stored.
- Each station has its own secret token, and stations only make outgoing connections, so department networks need no open ports.
- Release codes are stored hashed and are tied to one printer.
- Documents live only as long as the order needs them.

More detail is in [docs/SECURITY.md](docs/SECURITY.md).

## For developers

| Guide | For |
| --- | --- |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | How the parts work together |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Running and testing locally, shipping a change |
| [Website deployment](docs/DEPLOYMENT.md) | Frontend-only handoff, optional Git update and rollback |
| [NEC website release](docs/MANUAL_PRODUCTION_DEPLOYMENT.md) | Current ZIP handoff for the college server |
| [Previous NEC deployment](docs/MANUAL_PRODUCTION_DEPLOYMENT_release-20261214-r1.md) | December 14 full-release procedure for reference |
| [docs/PRINT_STATION.md](docs/PRINT_STATION.md) | Raspberry Pi stations: `achuppori-agent` |
| [docs/PAYMENTS.md](docs/PAYMENTS.md) | Payment checks, refunds and bank reconciliation |
| [docs/README.md](docs/README.md) | Index of every guide and record |

## License and ownership

Developed for National Engineering College (Autonomous), Kovilpatti. All rights reserved.
