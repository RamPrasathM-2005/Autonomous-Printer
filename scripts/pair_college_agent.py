"""Run in the deployed backend environment; preview by default, --apply to pair."""
import argparse
import json
import os
import re
from datetime import datetime, timezone
from pathlib import Path

from sqlalchemy import MetaData, Table, create_engine, select, update
from sqlalchemy.pool import NullPool
from app.config.settings import settings

STATION_ID = "AGENT-CSE-47F265"
ADDRESS = "172.17.1.183"
TOKEN_SHA256 = "0808c3c0e65d93877981b8f5b98dd1e70be5cbfbe12dd82bcafab3489db5a456"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{64}", TOKEN_SHA256):
        raise SystemExit("Pairing hash has not been prepared.")
    engine = create_engine(settings.DATABASE_URL, poolclass=NullPool)
    table = Table("print_servers", MetaData(), autoload_with=engine)
    with engine.begin() as conn:
        row = conn.execute(select(table).where(table.c.id == STATION_ID).with_for_update()).mappings().one_or_none()
        if row is None:
            raise SystemExit("Expected station does not exist; no changes made.")
        if not row["is_enabled"] or row["status"] in ("DISABLED", "MAINTENANCE"):
            raise SystemExit("Station is disabled or under maintenance; no changes made.")
        duplicate = conn.execute(select(table.c.id).where(
            table.c.device_token_hash == TOKEN_SHA256, table.c.id != STATION_ID
        )).first()
        if duplicate:
            raise SystemExit("Token belongs to another station; no changes made.")
        print(f"Station: {STATION_ID}; name: {row['name']}; new IP: {ADDRESS}")
        if not args.apply:
            print("Preview only. Run with --apply to pair this station with the Pi.")
            return
        if row["device_token_hash"] == TOKEN_SHA256 and row["ip_address"] == ADDRESS:
            print("Already paired. Check the agent heartbeat.")
            return
        folder = Path(settings.STORAGE_ROOT) / "admin-backups"
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
        backup = folder / f"station-pairing-{stamp}.json"
        old = {key: row[key] for key in ("id", "device_token_hash", "ip_address")}
        fd = os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(old, stream, indent=2)
            stream.flush()
            os.fsync(stream.fileno())
        result = conn.execute(update(table).where(table.c.id == STATION_ID).values(
            device_token_hash=TOKEN_SHA256, ip_address=ADDRESS
        ))
        if result.rowcount != 1:
            raise RuntimeError("Unexpected row count; transaction rolled back.")
    print(f"Pairing saved. Previous values: {backup}")
    print("Status is unchanged; the Pi must send an authenticated heartbeat to come online.")


if __name__ == "__main__":
    main()
