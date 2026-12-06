(function() {
    const assetRoot = new URL('./', document.currentScript.src);
    const active = new Map();
    let library;
    let attempts = 0;

    function loadLibrary() {
        if (!library) {
            const url = new URL('vendor/pdfjs/bootstrap.mjs', assetRoot);
            if (attempts++) url.searchParams.set('retry', String(attempts));
            library = import(url.href).then(() => {
                window.pdfjsLib.GlobalWorkerOptions.workerSrc =
                    new URL('vendor/pdfjs/pdf.worker.min.mjs', assetRoot).href;
                return window.pdfjsLib;
            }).catch(error => {
                library = null;
                throw error;
            });
        }
        return library;
    }

    function findElementInDomOrShadow(id) {
        var el = document.getElementById(id);
        if (el) return el;
        function search(root) {
            if (!root) return null;
            if (root.shadowRoot) {
                var found = root.shadowRoot.getElementById(id);
                if (found) return found;
                var deeper = search(root.shadowRoot);
                if (deeper) return deeper;
            }
            var children = root.children || [];
            for (var i = 0; i < children.length; i++) {
                var res = search(children[i]);
                if (res) return res;
            }
            return null;
        }
        return search(document.body);
    }

    window.cancelPdfPreview = function(id) {
        const previous = active.get(id);
        active.delete(id);
        previous?.render?.cancel();
        const canvas = findElementInDomOrShadow(id);
        if (canvas) canvas.width = 0;
    };

    window.renderPdfToCanvas = async function(id, data, number, landscape) {
        window.cancelPdfPreview(id);
        const request = {};
        active.set(id, request);
        const current = () => active.get(id) === request;
        try {
            const pdfjs = await loadLibrary();
            if (!current()) return false;
            const raw = atob(data);
            const bytes = new Uint8Array(raw.length);
            for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
            request.document = pdfjs.getDocument({
                data: bytes, isEvalSupported: false, enableScripting: false,
                disableRange: true, disableStream: true
            });
            const pdf = await request.document.promise;
            if (!current()) return false;
            const page = await pdf.getPage(number);
            let canvas = findElementInDomOrShadow(id);
            for (let i = 0; current() && !canvas && i < 50; i++) {
                await new Promise(resolve => setTimeout(resolve, 50));
                canvas = findElementInDomOrShadow(id);
            }
            if (!current() || !canvas) return false;
            const {width, height} = page.getViewport({scale: 1});
            const pixels = width * height;
            if (!Number.isFinite(pixels) || pixels <= 0) return false;
            const scale = Math.min(1.5, 8192 / width, 8192 / height, Math.sqrt(16000000 / pixels));
            const rotate = typeof landscape === 'boolean' && width !== height && (width > height) !== landscape;
            const rotation = (page.rotate + (rotate ? 90 : 0)) % 360;
            const viewport = page.getViewport({scale, rotation});
            canvas.width = Math.max(1, Math.floor(viewport.width));
            canvas.height = Math.max(1, Math.floor(viewport.height));
            Object.assign(canvas.style, {width: '100%', height: 'auto', maxHeight: '100%', objectFit: 'contain'});
            request.render = page.render({canvasContext: canvas.getContext('2d'), viewport});
            await request.render.promise;
            return current();
        } catch {
            return false;
        } finally {
            if (current()) active.delete(id);
            await request.document?.destroy().catch(() => {});
        }
    };
})();
