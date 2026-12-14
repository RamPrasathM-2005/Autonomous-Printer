"""Verify deployed-schema upgrade and duplicate claims using disposable MySQL containers."""
import argparse
import io
import subprocess
import tempfile
import time
import uuid
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

SEED = '''
import sys
sys.path.insert(0, '/legacy/backend')
from datetime import datetime
from app.config.database import engine, SessionLocal
from app.db.base import Base
from app.db.models.print_server import PrintServer
from app.db.models.document import Document
from app.db.models.order import Order, OrderStatus
from app.db.models.payment import Payment, PaymentStatus
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.db.models.otp import OTP
from app.utils.crypto import encrypt_value, hash_sha256
Base.metadata.create_all(engine)
db=SessionLocal()
db.add(PrintServer(id='existing-station',name='Preserved station',is_enabled=False,device_token_hash='preserved-token-hash'))
db.commit()
db.add(Document(id='existing-doc',original_filename='existing.pdf',stored_filename='existing.pdf',storage_key='documents/existing.pdf',mime_type='application/pdf',file_size=123,sha256='a'*64,page_count=2))
db.commit()
db.add(Order(id='existing-order',document_id='existing-doc',print_server_id='existing-station',print_settings={'copies':1},total_pages=2,copies=1,amount=4,status=OrderStatus.WAITING_FOR_OTP))
db.commit()
db.add(Payment(id='existing-payment',order_id='existing-order',razorpay_order_id='order_isolated',razorpay_payment_id='pay_isolated',amount=4,status=PaymentStatus.CAPTURED))
db.add(PrintJob(id='existing-job',order_id='existing-order',server_id='existing-station',status=PrintJobStatus.QUEUED))
db.add(OTP(order_id='existing-order',otp_hash=hash_sha256('123456'),encrypted_value=encrypt_value('123456'),expires_at=datetime(9999,12,31),active=True))
db.commit()
print('Deployed schema and synthetic paid order created.')
'''

VERIFY = '''
import asyncio
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from sqlalchemy import inspect
from app.main import app, lifespan
from app.config.database import engine, SessionLocal
from app.db.models.print_server import PrintServer
from app.db.models.order import Order, OrderStatus
from app.db.models.payment import Payment, PaymentStatus
from app.db.models.otp import OTP
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.utils.crypto import decrypt_value
from app.db.migrate import migrate
from app.services.job_service import job_service
from app.services.report_service import report_service
from app.services.export_service import export_service
async def startup():
    async with lifespan(app):
        pass
migrate()
migrate()
asyncio.run(startup())
asyncio.run(startup())
assert 'email_notifications' in inspect(engine).get_table_names()
assert {'settlements', 'settlement_items', 'settlement_syncs', 'reconciliation_reviews'} <= set(inspect(engine).get_table_names())
assert {'captured_at', 'gateway_mode', 'review_code'} <= {c['name'] for c in inspect(engine).get_columns('payments')}
assert {'claim_token', 'status_events', 'pages_printed'} <= {c['name'] for c in inspect(engine).get_columns('print_jobs')}
db=SessionLocal()
station=db.get(PrintServer,'existing-station')
assert station.device_token_hash=='preserved-token-hash' and not station.is_enabled
payment=db.get(Payment,'existing-payment')
assert payment.amount==Decimal('4.00') and payment.status==PaymentStatus.CAPTURED
assert decrypt_value(db.query(OTP).filter_by(order_id='existing-order').one().encrypted_value)=='123456'
order=db.get(Order,'existing-order')
assert order.status==OrderStatus.WAITING_FOR_OTP
analytics=report_service.generate_analytics_report(db)
assert analytics.summary.total_jobs==1
assert export_service.generate_pdf_report(db).startswith(b'%PDF')
assert export_service.generate_excel_report(db).startswith(b'PK')
order.status=OrderStatus.RELEASED
job=db.get(PrintJob,'existing-job');job.status=PrintJobStatus.RELEASED
db.commit();db.close()
def claim(_):
    with SessionLocal() as session:
        return job_service.claim_job(session,'existing-station','existing-job')
with ThreadPoolExecutor(max_workers=2) as executor:
    results=list(executor.map(claim,range(2)))
assert sorted(results)==[False,True], results
from threading import Event
from types import SimpleNamespace
from app.services.payment_service import payment_service
from app.services.refund_service import refund_service
from app.services.admin_service import admin_service
from app.utils.errors import AppException
entered, finish = Event(), Event()
def gateway_refund(*args, **kwargs):
    entered.set()
    assert finish.wait(10)
    return {'id':'rfnd_Isolated','payment_id':'pay_isolated','amount':400,'currency':'INR','status':'processed'}
payment_service._gateway_client=lambda: SimpleNamespace(payment=SimpleNamespace(refund=gateway_refund))
db=SessionLocal()
db.get(Order,'existing-order').status=OrderStatus.FAILED
db.get(PrintJob,'existing-job').status=PrintJobStatus.FINAL_FAILED
db.commit();db.close()
def refund():
    with SessionLocal() as session:
        refund_service.process_refund(session,'existing-order')
with ThreadPoolExecutor(max_workers=1) as executor:
    future=executor.submit(refund)
    assert entered.wait(10)
    try:
        with SessionLocal() as session:
            try:
                admin_service.retry_print_job('existing-job',None,session)
                raise AssertionError('Retry accepted while a refund was in flight')
            except AppException as exc:
                assert exc.error_code=='REFUND_REVIEW_REQUIRED'
    finally:
        finish.set()
    future.result(timeout=15)
db=SessionLocal()
assert db.get(Order,'existing-order').status==OrderStatus.REFUNDED
assert db.get(Payment,'existing-payment').status==PaymentStatus.REFUNDED
db.close()
print('PASS: MySQL deployed-schema upgrade twice, preserved payment/release code/device token/disabled station, PDF/XLSX reports, one concurrent claim, retry blocked during in-flight refund.')
'''


def run(*args, check=True):
    return subprocess.run(args, check=check, capture_output=True, text=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--image', required=True, help='Backend image built from the revision under test')
    baseline = parser.add_mutually_exclusive_group(required=True)
    baseline.add_argument('--baseline', help='Git revision supplying the previous schema')
    baseline.add_argument('--baseline-zip', type=Path, help='Previous deployed source ZIP')
    args = parser.parse_args()
    suffix = uuid.uuid4().hex[:12]
    network, mysql = 'achuppori-check-' + suffix, 'achuppori-mysql-' + suffix
    password = uuid.uuid4().hex
    try:
        run('docker', 'network', 'create', network)
        run('docker', 'run', '-d', '--name', mysql, '--network', network,
            '-e', 'MYSQL_ROOT_PASSWORD=' + password, '-e', 'MYSQL_ROOT_HOST=%',
            '-e', 'MYSQL_DATABASE=upgrade_check', '-e', 'MYSQL_USER=checker',
            '-e', 'MYSQL_PASSWORD=' + password, 'mysql:8.4')
        # The image's temporary initialization server exposes a Unix socket
        # before the real TCP listener is ready for sibling containers.
        for _ in range(120):
            probe = run('docker', 'exec', '-e', 'MYSQL_PWD=' + password, mysql,
                        'mysql', '--protocol=TCP', '-h127.0.0.1', '-uroot', '-e', 'SELECT 1', check=False)
            if probe.returncode == 0:
                break
            time.sleep(1)
        else:
            raise RuntimeError('Disposable MySQL did not start.')
        jwt_secret = uuid.uuid4().hex + uuid.uuid4().hex
        environment = ['-e', f'DATABASE_URL=mysql+pymysql://checker:{password}@{mysql}:3306/upgrade_check',
                       '-e', 'JWT_SECRET_KEY=' + jwt_secret,
                       '-e', 'OTP_KEYRING_FILE=/tmp/otp-keys.json',
                       '-e', 'ENVIRONMENT=production', '-e', 'ADMIN_EMAIL=', '-e', 'ADMIN_PASSWORD=',
                       '-e', 'STORAGE_ROOT=/tmp/storage', '-e', 'DEFAULT_PRINT_SERVER_ID=existing-station',
                       '-e', 'INTERNAL_AGENT_TOKEN=must-not-replace-station-token']
        base = ['docker', 'run', '--rm', '--network', network, '--read-only',
                '--tmpfs', '/tmp:rw,noexec,nosuid,size=256m', '--cap-drop=ALL',
                '--security-opt=no-new-privileges:true', *environment]
        with tempfile.TemporaryDirectory(prefix='achuppori-legacy-') as folder:
            from initialize_security_keys import initialize
            keys = Path(folder) / 'keys'
            legacy_env = Path(folder) / 'legacy.env'
            legacy_env.write_text('JWT_SECRET_KEY=' + jwt_secret + '\n', encoding='utf-8')
            initialize(keys, legacy_env)
            def check_image(command, mounts=()):
                setup = ("import os,sys; p=os.environ['OTP_KEYRING_FILE']; "
                         "fd=os.open(p,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600); "
                         "f=os.fdopen(fd,'w'); f.write(sys.stdin.read()); f.close()\n")
                return subprocess.run([*base, '-i', *mounts, args.image, 'python', '-c', setup + command],
                                      input=(keys / 'otp-keys.json').read_text(), text=True,
                                      check=True, capture_output=True)
            archive = args.baseline_zip or io.BytesIO(subprocess.check_output(
                ['git', 'archive', '--format=zip', args.baseline, 'backend/app'], cwd=ROOT))
            with zipfile.ZipFile(archive) as z:
                z.getinfo('backend/app/db/base.py')
                z.extractall(folder, [n for n in z.namelist() if n.startswith('backend/app/') and n.endswith('.py')])
            seeded = check_image(SEED, ('-v', f'{Path(folder) / "backend"}:/legacy/backend:ro'))
            print(seeded.stdout.strip())
            verified = check_image(VERIFY)
            print(verified.stdout.strip())
    except subprocess.CalledProcessError as exc:
        message = (exc.stderr or exc.stdout or '').replace(password, '[redacted]')
        raise RuntimeError(message[-6000:]) from None
    finally:
        run('docker', 'rm', '-fv', mysql, check=False)
        run('docker', 'network', 'rm', network, check=False)


if __name__ == '__main__':
    main()
