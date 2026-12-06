"""Small durable spool journal: status delivery survives outages and Pi restarts."""
import json
import sqlite3
import uuid
from contextlib import contextmanager
from app.config import config


class JobJournal:
    def __init__(self, path=None):
        self.path = path or config.STORAGE_ROOT / "agent-journal.sqlite3"
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self.connect() as db:
            db.execute("CREATE TABLE IF NOT EXISTS claims (job_id TEXT PRIMARY KEY, payload TEXT NOT NULL)")
            db.execute("CREATE TABLE IF NOT EXISTS pending (job_id TEXT PRIMARY KEY, payload TEXT NOT NULL)")
            db.execute("CREATE TABLE IF NOT EXISTS submissions (job_id TEXT PRIMARY KEY, payload TEXT NOT NULL)")

    @contextmanager
    def connect(self):
        connection = sqlite3.connect(str(self.path), timeout=10)
        try:
            with connection:
                yield connection
        finally:
            connection.close()

    def claim_intent(self, job_id, job):
        with self.connect() as db:
            intent = {"token": str(uuid.uuid4()), "job": job}
            db.execute("INSERT OR IGNORE INTO claims VALUES (?, ?)", (job_id, json.dumps(intent)))
            return json.loads(db.execute("SELECT payload FROM claims WHERE job_id = ?", (job_id,)).fetchone()[0])

    def begin_submission(self, job_id, intent, entry):
        # One transaction crosses the boundary from safe replay to possible paper output.
        with self.connect() as db:
            removed = db.execute("DELETE FROM claims WHERE job_id = ? AND payload = ?", (job_id, json.dumps(intent)))
            if removed.rowcount != 1:
                return False
            db.execute("INSERT INTO submissions VALUES (?, ?)", (job_id, json.dumps(entry)))
            return True

    def stage_status(self, job_id, payload, source):
        # Retire the previous recovery action and queue its outcome together.
        table, previous = source
        assert table in ("claims", "submissions")
        with self.connect() as db:
            removed = db.execute(f"DELETE FROM {table} WHERE job_id = ? AND payload = ?",
                                 (job_id, json.dumps(previous)))
            if removed.rowcount != 1:
                return False
            db.execute("INSERT OR REPLACE INTO pending VALUES (?, ?)", (job_id, json.dumps(payload)))
            return True

    def put(self, table, job_id, payload):
        assert table in ("claims", "pending", "submissions")
        with self.connect() as db:
            db.execute(f"INSERT OR REPLACE INTO {table} VALUES (?, ?)", (job_id, json.dumps(payload)))

    def entries(self, table):
        assert table in ("claims", "pending", "submissions")
        with self.connect() as db:
            return [(key, json.loads(value)) for key, value in db.execute(f"SELECT * FROM {table}")]

    def remove(self, table, job_id, payload=None):
        assert table in ("claims", "pending", "submissions")
        with self.connect() as db:
            if payload is None:
                db.execute(f"DELETE FROM {table} WHERE job_id = ?", (job_id,))
            else:
                # Do not erase a newer event written while an HTTP call was in flight.
                db.execute(f"DELETE FROM {table} WHERE job_id = ? AND payload = ?", (job_id, json.dumps(payload)))


job_journal = JobJournal()
