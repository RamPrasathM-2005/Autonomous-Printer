from concurrent.futures import ThreadPoolExecutor
from threading import Barrier

import pytest

from app.utils import parser_sandbox
from tests.conftest import create_sample_pdf


def test_five_pdf_previews_can_share_two_parser_slots(tmp_path):
    sources = [tmp_path / f"input-{index}.pdf" for index in range(5)]
    for source in sources:
        source.write_bytes(create_sample_pdf(2))
    start = Barrier(len(sources), timeout=5)

    def render(source):
        output = source.with_suffix(".png")
        start.wait()
        parser_sandbox.run_parser(
            {"operation": "preview", "path": source, "page": 1, "dpi": 120},
            output,
        )
        return output.read_bytes()[:8]

    with ThreadPoolExecutor(max_workers=len(sources)) as executor:
        assert list(executor.map(render, sources)) == [b"\x89PNG\r\n\x1a\n"] * len(sources)


@pytest.mark.parametrize(
    ("failure", "status_code", "code"),
    [
        (parser_sandbox.ParserBusyError("Busy"), 503, "PREVIEW_BUSY"),
        (ValueError("Render limit exceeded"), 413, "PREVIEW_TOO_LARGE"),
    ],
)
def test_preview_distinguishes_busy_from_render_limit(client, monkeypatch, failure, status_code, code):
    uploaded = client.post(
        "/api/documents/upload",
        files={"file": ("preview.pdf", create_sample_pdf(2), "application/pdf")},
    )
    assert uploaded.status_code == 201
    document_id = uploaded.json()["documentId"]

    def fail(*args, **kwargs):
        raise failure

    monkeypatch.setattr(parser_sandbox, "run_parser", fail)
    response = client.get(f"/api/documents/{document_id}/preview")
    assert response.status_code == status_code
    assert response.json()["error"] == code
