"""Non-printing startup check for real PDF parsing inside the production sandbox."""
import tempfile
from pathlib import Path
from pypdf import PdfReader, PdfWriter
from app.services import parser_sandbox


def main():
    with tempfile.TemporaryDirectory(prefix='achuppori-selftest-') as folder:
        source = Path(folder) / 'input.pdf'
        output = Path(folder) / 'prepared.pdf'
        writer = PdfWriter()
        for _ in range(2):
            writer.add_blank_page(width=595, height=842)
        writer.write(source)
        result = parser_sandbox.run_parser({'operation': 'prepare', 'path': source,
                             'settings': {'pageRange': '2', 'orientation': 'portrait'}}, output)
        if result.get('pages') != 1 or len(PdfReader(output).pages) != 1:
            raise RuntimeError('Parser self-test produced an invalid document.')
    print('Document parser self-test PASSED (' + ('Landlock' if parser_sandbox.landlock_available() else 'Bubblewrap + seccomp') + '). No page printed.')


if __name__ == '__main__':
    main()
