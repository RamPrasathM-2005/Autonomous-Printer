"""Keep deliberate API errors from silently becoming generic client messages."""
import ast
import re
from pathlib import Path


def test_all_literal_application_error_codes_have_client_messages():
    root = Path(__file__).resolve().parents[2]
    mapped = set(re.findall(r"'([A-Z][A-Z_]+)'", (root / 'frontend/lib/services/api_error.dart').read_text(encoding='utf-8')))
    missing = []
    for source in (root / 'backend/app').rglob('*.py'):
        for node in ast.walk(ast.parse(source.read_text(encoding='utf-8-sig'))):
            if not isinstance(node, ast.Call) or getattr(node.func, 'id', '') != 'AppException':
                continue
            keywords = {item.arg: item.value for item in node.keywords}
            code = keywords.get('error_code', node.args[1] if len(node.args) > 1 else None)
            if isinstance(code, ast.Constant) and isinstance(code.value, str) and code.value not in mapped:
                missing.append((str(source.relative_to(root)), node.lineno, code.value))
    assert not missing, missing
