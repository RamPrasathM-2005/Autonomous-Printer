"""Disposable document parser. No database, credentials, or network operations."""
import json
import sys


def inspect(path, mime):
    if sys.platform != 'win32':
        import resource
        resource.setrlimit(resource.RLIMIT_AS, (512 * 1024 * 1024,) * 2)
        resource.setrlimit(resource.RLIMIT_CPU, (15, 15))
    if mime.startswith('preview:'):
        import fitz
        _, page, dpi, output = mime.split(':', 3)
        with fitz.open(path) as pdf:
            selected = pdf.load_page(max(0, min(int(page) - 1, len(pdf) - 1)))
            if selected.rect.width * selected.rect.height * (int(dpi) / 72) ** 2 > 16000000:
                raise ValueError('Preview dimensions exceed limits.')
            from pathlib import Path
            Path(output).write_bytes(selected.get_pixmap(dpi=int(dpi)).tobytes('png'))
        return 1
    if mime == 'application/pdf':
        from pypdf import PdfReader
        from pypdf.generic import IndirectObject, DictionaryObject, ArrayObject
        reader = PdfReader(path, strict=True)
        if reader.is_encrypted:
            raise ValueError('Password-protected PDFs are not supported.')
        stack = [reader.trailer]
        seen = set()
        count = 0
        forbidden = {'/JS', '/JavaScript', '/AA', '/Launch', '/EmbeddedFiles',
                     '/RichMedia', '/XFA', '/SubmitForm', '/ImportData', '/GoToR'}
        while stack:
            value = stack.pop()
            if isinstance(value, IndirectObject):
                identity = (value.idnum, value.generation)
                if identity in seen:
                    continue
                seen.add(identity)
                value = value.get_object()
            count += 1
            if count > 100000:
                raise ValueError('PDF structure exceeds the processing limit.')
            if isinstance(value, DictionaryObject):
                if forbidden.intersection(value.keys()) or str(value.get('/S', '')) in forbidden:
                    raise ValueError('PDF contains active content. Export a flattened PDF before uploading.')
                stack.extend(value.values())
            elif isinstance(value, ArrayObject):
                stack.extend(value)
        pages = len(reader.pages)
        if not 1 <= pages <= 1000:
            raise ValueError('PDF must contain between 1 and 1000 pages.')
        for page in reader.pages:
            if not 0 < float(page.mediabox.width) <= 14400 or not 0 < float(page.mediabox.height) <= 14400:
                raise ValueError('PDF page dimensions exceed the processing limit.')
        return pages
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = 16000000
    with Image.open(path) as img:
        if img.width * img.height > 16000000:
            raise ValueError('Image exceeds the 16 megapixel limit.')
        img.verify()
    return 1



def restrict(workspace, filesystem_isolated=False):
    if sys.platform == 'win32':
        return  # Development tests only; production runs Linux.
    import os, ctypes, ctypes.util, resource, platform
    if os.geteuid() == 0:
        raise RuntimeError('Document worker must run as a non-root identity.')
    resource.setrlimit(resource.RLIMIT_AS, (768 * 1024 * 1024,) * 2)
    resource.setrlimit(resource.RLIMIT_CPU, (20, 20))
    resource.setrlimit(resource.RLIMIT_FSIZE, (100 * 1024 * 1024,) * 2)
    resource.setrlimit(resource.RLIMIT_NOFILE, (64, 64))
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    lib = ctypes.CDLL(ctypes.util.find_library('seccomp') or 'libseccomp.so.2')
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.prctl(38, 1, 0, 0, 0) != 0:
        raise RuntimeError('Cannot enable no_new_privs.')
    if platform.machine().lower() not in ('x86_64', 'aarch64', 'arm64'):
        raise RuntimeError('Unsupported document sandbox architecture.')
    if not filesystem_isolated:
        # Landlock ABI 1 filesystem rights; unsupported kernels fail closed.
        class Ruleset(ctypes.Structure):
            _fields_ = [('handled_access_fs', ctypes.c_uint64)]
        class PathRule(ctypes.Structure):
            _fields_ = [('allowed_access', ctypes.c_uint64), ('parent_fd', ctypes.c_int32)]
        rights = (1 << 13) - 1
        rules = Ruleset(rights)
        fd = libc.syscall(444, ctypes.byref(rules), ctypes.sizeof(rules), 0)
        if fd < 0:
            raise RuntimeError('Landlock is required for document processing.')
        try:
            from pathlib import Path
            paths = [(str(workspace), rights)]
            read = (1 << 0) | (1 << 2) | (1 << 3)
            for path in {sys.prefix, sys.base_prefix, '/usr', '/lib', '/lib64', '/etc/fonts', '/etc/ld.so.cache', '/dev/urandom'}:
                if Path(path).exists():
                    paths.append((path, read if Path(path).is_dir() else (1 << 2)))
            for path, access in paths:
                handle = os.open(path, os.O_PATH | os.O_CLOEXEC)
                try:
                    rule = PathRule(access, handle)
                    if libc.syscall(445, fd, 1, ctypes.byref(rule), 0) != 0:
                        raise RuntimeError('Cannot restrict document filesystem.')
                finally:
                    os.close(handle)
            if libc.syscall(446, fd, 0) != 0:
                raise RuntimeError('Cannot activate document filesystem restriction.')
        finally:
            os.close(fd)
    lib.seccomp_init.restype = ctypes.c_void_p
    lib.seccomp_rule_add.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_int, ctypes.c_uint]
    lib.seccomp_load.argtypes = [ctypes.c_void_p]
    lib.seccomp_release.argtypes = [ctypes.c_void_p]
    context = lib.seccomp_init(0x7fff0000)
    if not context:
        raise RuntimeError('Cannot initialize syscall filter.')
    try:
        for name in ('socket', 'connect', 'bind', 'listen', 'accept', 'accept4', 'sendto', 'recvfrom',
                     'ptrace', 'execve', 'execveat', 'fork', 'vfork', 'clone', 'clone3', 'kill', 'tkill', 'tgkill', 'mount', 'umount2', 'bpf',
                     'process_vm_readv', 'process_vm_writev', 'open_by_handle_at', 'io_uring_setup'):
            number = lib.seccomp_syscall_resolve_name(name.encode())
            if number >= 0 and lib.seccomp_rule_add(context, 0x50001, number, 0) != 0:
                raise RuntimeError('Cannot install syscall restriction.')
        if lib.seccomp_load(context) != 0:
            raise RuntimeError('Cannot activate syscall restrictions.')
    finally:
        lib.seccomp_release(context)


def merge(items, output):
    from pypdf import PdfReader, PdfWriter
    from PIL import Image
    import io
    Image.MAX_IMAGE_PIXELS = 16000000
    writer = PdfWriter()
    any_duplex = any(d['sides'] in ('two-sided-long-edge', 'two-sided-short-edge', 'duplex') for d in items)
    for item in items:
        orientation = item['orientation'].lower()
        duplex = item['sides'] in ('two-sided-long-edge', 'two-sided-short-edge', 'duplex')
        for _ in range(item['copies']):
            if any_duplex and len(writer.pages) % 2:
                writer.add_blank_page()
            if item['is_image']:
                with Image.open(item['path']) as image:
                    if image.width * image.height > 16000000:
                        raise ValueError('Image too large')
                    if (orientation == 'landscape' and image.width < image.height) or (orientation == 'portrait' and image.width > image.height):
                        image = image.rotate(90, expand=True)
                    buf = io.BytesIO()
                    image.convert('RGB').save(buf, format='PDF')
                    buf.seek(0)
                    reader = PdfReader(buf)
                    pages = [1]
            else:
                reader = PdfReader(item['path'])
                pages = item['pages'] or list(range(1, len(reader.pages) + 1))
            for number in pages:
                if 1 <= number <= len(reader.pages):
                    page = reader.pages[number - 1]
                    # PDF rotation changes displayed dimensions without changing the media box.
                    w, h = float(page.cropbox.width), float(page.cropbox.height)
                    if page.rotation % 180:
                        w, h = h, w
                    if (orientation == 'landscape' and w < h) or (orientation == 'portrait' and w > h):
                        page.rotate(90)
                    writer.add_page(page)
                    if any_duplex and not duplex:
                        writer.add_blank_page()
                if len(writer.pages) > 2000:
                    raise ValueError('Too many output pages')
    if not writer.pages:
        raise ValueError('No selected pages')
    writer.write(output)
    return len(writer.pages)


def process(request):
    operation = request['operation']
    if operation == 'inspect':
        return inspect(request['path'], request['mime'])
    if operation == 'preview':
        return inspect(request['path'], f"preview:{request['page']}:{request['dpi']}:{request['output']}")
    if operation == 'merge':
        return merge(request['items'], request['output'])
    if operation == 'prepare':
        from pathlib import Path
        from pypdf import PdfReader
        path = request['path']
        settings = request['settings']
        image = Path(path).suffix.lower() != '.pdf'
        total = 1 if image else len(PdfReader(path).pages)
        if total > 2000:
            raise ValueError('Too many pages')
        raw = str(settings.get('pageRange') or settings.get('page_range') or 'all').lower().strip()
        pages = list(range(1, total + 1))
        if raw in ('odd', 'odds', 'even', 'evens'):
            pages = [p for p in pages if p % 2 == (1 if raw.startswith('odd') else 0)]
        elif raw not in ('all', 'all pages', 'none', '', '*'):
            chosen = set()
            for part in raw.split(','):
                bounds = part.strip().split('-')
                start = int(bounds[0]); end = int(bounds[-1])
                if start < 1 or end < start or end > total:
                    raise ValueError('Invalid page range')
                chosen.update(range(start, end + 1))
            pages = sorted(chosen)
        if not pages:
            raise ValueError('No selected pages')
        return merge([{'path': path, 'is_image': image, 'pages': pages, 'copies': 1,
                       'orientation': 'preserve' if settings.get('items') else settings.get('orientation', 'portrait'), 'sides': 'one-sided'}], request['output'])
    raise ValueError('Unknown operation')


if __name__ == '__main__':
    from pathlib import Path
    manifest = Path(sys.argv[1]).resolve()
    stage = 'sandbox'
    try:
        request = json.loads(manifest.read_text())
        restrict(manifest.parent, filesystem_isolated=sys.argv[2:] == ['--filesystem-isolated'])
        stage = 'document'
        result = process(request)
        (manifest.parent / 'result.json').write_text(json.dumps({'pages': result}))
    except Exception as exc:
        error = ('SANDBOX_UNAVAILABLE' if stage == 'sandbox' else
                 'DEPENDENCY_MISSING' if isinstance(exc, ImportError) else 'DOCUMENT_INVALID')
        try:
            (manifest.parent / 'result.json').write_text(json.dumps({'error': error}))
        except OSError:
            pass
        sys.exit(1)
