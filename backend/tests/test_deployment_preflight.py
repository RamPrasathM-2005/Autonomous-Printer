from types import SimpleNamespace

import pytest
from sqlalchemy import create_engine, inspect
from sqlalchemy.orm import Session

from deployment_check import ConfigurationError, validate_configuration


def configuration(**overrides):
    values = dict(
        JWT_SECRET_KEY='test-only-private-value', ADMIN_EMAIL='admin@nec.edu.in',
        SMTP_HOST='smtp.example.com', SMTP_USER='mail', SMTP_PASSWORD='private-mail-value',
        SMTP_FROM_EMAIL='mail@nec.edu.in', STAFF_ACCESS_TEAM='college-team',
        STAFF_ACCESS_AUDIENCE='private-audience', RAZORPAY_KEY_ID='rzp_test_example123',
        RAZORPAY_KEY_SECRET='private-payment-value', RAZORPAY_WEBHOOK_SECRET='private-webhook-value',
        ENVIRONMENT='production', EMAIL_PROVIDER='smtp', ROOT_PATH='/achuppori',
        ALLOWED_ORIGINS=['https://nec.edu.in'], STORAGE_ROOT='/data/storage')
    values.update(overrides)
    return SimpleNamespace(**values)


def test_production_can_require_test_payments_without_development_mode():
    validate_configuration(configuration(), SimpleNamespace(dialect=SimpleNamespace(name='mysql')), 'test')


@pytest.mark.parametrize('changed', [
    {'RAZORPAY_KEY_ID': 'rzp_live_example123'},
    {'RAZORPAY_KEY_ID': 'rzp_test_key_id'},
    {'ENVIRONMENT': 'development'},
    {'EMAIL_PROVIDER': 'mock'},
    {'STORAGE_ROOT': './storage'},
    {'ROOT_PATH': ''},
    {'ALLOWED_ORIGINS': ['*']},
    {'ALLOWED_ORIGINS': []},
    {'STAFF_ACCESS_TEAM': 'https://college.cloudflareaccess.com'},
    {'STAFF_ACCESS_AUDIENCE': 'REPLACE_AUDIENCE'},
])
def test_preflight_rejects_wrong_launch_configuration_without_disclosing_secrets(changed):
    with pytest.raises(ConfigurationError) as error:
        validate_configuration(configuration(**changed),
                               SimpleNamespace(dialect=SimpleNamespace(name='mysql')), 'test')
    assert 'private-' not in str(error.value)


def test_capture_time_upgrade_preserves_legacy_payments():
    from app.db.migrate import sync_schema
    target = create_engine("sqlite:///:memory:")
    try:
        with target.begin() as conn:
            conn.exec_driver_sql("CREATE TABLE payments (id VARCHAR(64) PRIMARY KEY, amount NUMERIC(10,2))")
            conn.exec_driver_sql("INSERT INTO payments (id, amount) VALUES ('legacy', 4)")
        sync_schema(target)
        sync_schema(target)
        with target.connect() as conn:
            assert conn.exec_driver_sql("SELECT amount, captured_at FROM payments").one() == (4, None)
    finally:
        target.dispose()


def test_offline_migration_runs_data_phases_and_is_repeatable():
    from app.db.migrate import migrate
    from app.db.models.security_state import SecurityMigration, StorageBudget
    target = create_engine('sqlite:///:memory:')
    try:
        migrate(target, schema_only=True)
        assert 'worker_heartbeats' in inspect(target).get_table_names()
        with Session(target) as db:
            assert db.query(SecurityMigration).count() == 0
        migrate(target)
        migrate(target)
        with Session(target) as db:
            assert db.get(SecurityMigration, '20261128_scoped_keys_v2') is not None
            assert db.get(SecurityMigration, '20261127_storage_budget_v1') is not None
            assert db.get(StorageBudget, 'global').bytes_used == 0
    finally:
        target.dispose()


def test_migration_cli_failure_does_not_log_sql_or_secrets(monkeypatch, capsys):
    from app.db import migrate
    def fail(**kwargs):
        raise RuntimeError('secret-password SELECT private-data')
    monkeypatch.setattr(migrate, 'migrate', fail)
    assert migrate.main([]) == 1
    assert 'secret-password' not in capsys.readouterr().err


def test_preflight_allows_missing_access_settings_only_when_explicitly_disabled():
    mysql = SimpleNamespace(dialect=SimpleNamespace(name='mysql'))
    unset = dict(STAFF_ACCESS_TEAM='', STAFF_ACCESS_AUDIENCE='')
    validate_configuration(configuration(STAFF_ACCESS_REQUIRED=False, RAZORPAY_KEY_ID='rzp_live_example123', **unset), mysql, 'live')
    for flag in ({}, {'STAFF_ACCESS_REQUIRED': True}):
        with pytest.raises(ConfigurationError, match='STAFF_ACCESS_TEAM'):
            validate_configuration(configuration(**flag, **unset), mysql, 'test')
