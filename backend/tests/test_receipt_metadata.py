import pytest
from tests.conftest import create_sample_pdf
from app.db.models.order import Order


@pytest.mark.parametrize("category", ["upload", "scan"])
def test_receipt_retains_original_document_and_category(client, test_print_server, db_session, category):
    uploaded = client.post('/api/documents/upload', files={'file': ('Question Bank.pdf', create_sample_pdf(2), 'application/pdf')}).json()
    response = client.post('/api/orders', json={'printServerId': test_print_server.id,
        'items': [{'documentId': uploaded['documentId'], 'sourceCategory': category}]})
    assert response.status_code == 201
    order_id = response.json()['id']
    reopened = client.get(f'/api/orders/{order_id}').json()['printSettings']
    assert reopened['document_filename'] == 'Question Bank.pdf'
    assert reopened['source_category'] == category
    row = db_session.get(Order, order_id)
    cfg = dict(row.print_settings)
    cfg.pop('document_filename')
    row.print_settings = cfg
    db_session.commit()
    assert client.get(f'/api/orders/{order_id}').json()['printSettings']['document_filename'] == 'Question Bank.pdf'
