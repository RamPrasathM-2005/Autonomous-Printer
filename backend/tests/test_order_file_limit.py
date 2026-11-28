def test_excess_order_files_have_actionable_error(client):
    from tests.conftest import create_sample_pdf
    uploaded = client.post('/api/documents/upload', files={
        'file': ('sample.pdf', create_sample_pdf(1), 'application/pdf')})
    assert uploaded.status_code == 201
    document_id = uploaded.json()['documentId']
    response = client.post('/api/orders', json={
        'printServerId': 'station',
        'items': [{'documentId': document_id} for _ in range(18)],
    })
    assert response.status_code == 422
    assert response.json()['error'] == 'ORDER_FILE_LIMIT'
    assert response.json()['message'] == (
        'An order can contain up to 10 files. Remove extra files or split them into separate orders.')
