# Development

Works on Windows and Ubuntu. Needs Python 3.12+, Flutter 3.47.5 and Git.

## Run everything locally

```bash
python run-local.py setup      # once: virtual environment, packages, local .env files
python run-local.py            # backend, worker, website and a simulated print agent
python run-local.py --hot      # same, rebuilding the website on save
python run-server.py           # backend, worker and website only (a real Pi connects to it)
```

The website opens on `http://localhost:3000`, the admin console at `/#/admin`. Local settings live in `backend/.env` and `print-agent/.env` (both ignored by Git). Use Razorpay test keys locally.

## Tests

Run these before pushing; GitHub Actions runs the same on every push.

```bash
cd backend && python -m pytest tests -q
cd print-agent && python -m pytest tests -q
python -m pytest scripts/tests -q
cd frontend && flutter analyze && flutter test
```

## Shipping a change

1. Commit and push to `main` (or merge a pull request).
2. On the server: `sudo achuppori web` for website changes, or `sudo achuppori update` for a reviewed backend release. On each Pi, if the agent changed: `sudo achuppori-agent update`.

No ZIP files and nothing to copy. Never commit `.env` files, keys, database dumps or signed APKs.

## Database changes

Add columns and tables in the SQLAlchemy models; `app/db/migrate.py` creates them on update. Keep changes additive: new columns must be nullable or have a default, and never rename or drop a column in the same release that stops using it. This keeps `achuppori rollback` safe.

## Dependencies

Python locks are hashed. To change one, edit `requirements.in`, regenerate `requirements.txt` with `pip-compile --generate-hashes`, and run the tests. The server build installs exactly the lock.

## Local tools

`scripts/reset_data.py` resets a local database (stop services first). `scripts/demo_printers.py up` starts demo stations with simulated printers.
