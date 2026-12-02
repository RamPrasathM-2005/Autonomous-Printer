"""Verify document inspection and merging inside the actual Linux sandbox."""
import tempfile
from pathlib import Path


def check_parser():
    from pypdf import PdfReader, PdfWriter
    from app.utils.parser_sandbox import run_parser
    with tempfile.TemporaryDirectory(prefix='achuppori-parser-check-') as folder:
        source = Path(folder) / 'input.pdf'
        output = Path(folder) / 'merged.pdf'
        writer = PdfWriter()
        writer.add_blank_page(width=595, height=842)
        writer.write(source)
        assert run_parser({'operation': 'inspect', 'path': source, 'mime': 'application/pdf'})['pages'] == 1
        result = run_parser({'operation': 'merge', 'items': [{
            'path': source, 'is_image': False, 'pages': [1], 'copies': 1,
            'orientation': 'portrait', 'sides': 'one-sided',
        }]}, output)
        if result['pages'] != 1 or len(PdfReader(output).pages) != 1:
            raise RuntimeError('Document parser produced an unexpected result.')


if __name__ == '__main__':
    check_parser()
    print('PDF inspection and merging passed inside the document sandbox. No page printed.')
