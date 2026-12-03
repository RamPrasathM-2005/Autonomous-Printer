(() => {
  'use strict';

  const base = new URL('.', document.currentScript.src);
  const pageLimit = 12;
  const inputLimit = 20 * 1024 * 1024;
  const pixelLimit = 30_000_000;
  const outputLimit = 15 * 1024 * 1024;
  const cornersFor = () => [[0, 0], [1, 0], [1, 1], [0, 1]];
  const cornerNames = ['Top left', 'Top right', 'Bottom right', 'Bottom left'];
  const clamp = value => Math.max(0, Math.min(1, value));

  let stylesReady;
  function loadStyles() {
    if (stylesReady) return stylesReady;
    const link = document.createElement('link');
    link.rel = 'stylesheet';
    link.href = new URL('scanner.css', base);
    stylesReady = new Promise((resolve, reject) => {
      link.onload = resolve;
      link.onerror = () => {
        link.remove();
        stylesReady = null;
        reject(new Error('Scanner styles unavailable'));
      };
      document.head.append(link);
    });
    return stylesReady;
  }

  function canvasFor(width, height) {
    const canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = height;
    return canvas;
  }

  function copyImage(image, width, height, limit) {
    const scale = Math.min(1, limit / Math.max(width, height));
    const canvas = canvasFor(Math.max(1, Math.round(width * scale)),
      Math.max(1, Math.round(height * scale)));
    const context = canvas.getContext('2d', { alpha: false });
    context.fillStyle = '#fff';
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.drawImage(image, 0, 0, canvas.width, canvas.height);
    return canvas;
  }

  function encode(canvas) {
    return new Promise((resolve, reject) => {
      canvas.toBlob(blob => blob ? resolve(blob) : reject(new Error('Unable to encode page')),
        'image/jpeg', .92);
    });
  }

  function imageDimensions(bytes) {
    const data = new DataView(bytes);
    if (data.byteLength < 24) throw new Error('Invalid photo');
    if (data.getUint32(0) === 0x89504e47 && data.getUint32(4) === 0x0d0a1a0a &&
        data.getUint32(12) === 0x49484452) {
      return [data.getUint32(16), data.getUint32(20)];
    }
    if (data.getUint16(0) === 0xffd8) {
      let start = 2;
      while (start + 8 < data.byteLength && data.getUint8(start) === 255) {
        while (start < data.byteLength && data.getUint8(start) === 255) start++;
        if (start + 8 >= data.byteLength) break;
        const marker = data.getUint8(start++);
        if (marker === 0xda || marker === 0xd9) break;
        const length = data.getUint16(start);
        if (length < 2 || start + length > data.byteLength) break;
        if (marker >= 0xc0 && marker <= 0xcf &&
            ![0xc4, 0xc8, 0xcc].includes(marker) && length >= 8) {
          return [data.getUint16(start + 5), data.getUint16(start + 3)];
        }
        start += length;
      }
    }
    throw new Error('Unsupported photo');
  }

  function validCorners(points) {
    return Array.isArray(points) && points.length === 4 && points.every((a, index) => {
      const b = points[(index + 1) % 4], c = points[(index + 2) % 4];
      return (b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0]) > .002 &&
        Math.hypot(b[0] - a[0], b[1] - a[1]) > .045;
    });
  }

  function analyze(canvas, corners, signal) {
    return new Promise((resolve, reject) => {
      if (signal.aborted) {
        reject(signal.reason);
        return;
      }
      const worker = new Worker(new URL('geometry.js', base));
      function finish(callback, value) {
        worker.terminate();
        signal.removeEventListener('abort', abort);
        callback(value);
      }
      function abort() { finish(reject, signal.reason); }
      signal.addEventListener('abort', abort, { once: true });
      worker.onmessage = ({ data }) => data.error
        ? finish(reject, new Error('Unable to correct page'))
        : finish(resolve, data);
      worker.onerror = error => finish(reject, error);
      try {
        const image = canvas.getContext('2d').getImageData(0, 0, canvas.width, canvas.height);
        worker.postMessage({ image, corners }, [image.data.buffer]);
      } catch (error) {
        finish(reject, error);
      }
    });
  }

  let active = false;
  window.achupporiScanDocument = async () => {
    if (active) return null;
    active = true;
    try {
      await loadStyles();
      return await openScanner();
    } finally {
      active = false;
    }
  };

  function openScanner() {
    return new Promise((resolve, reject) => {
      const focusBefore = document.activeElement;
      const dialog = document.createElement('dialog');
      dialog.className = 'ap-scanner';
      dialog.setAttribute('aria-label', 'Scan document');
      dialog.innerHTML = [
        '<header><h2>Scan document</h2><button type="button" class="ap-close" aria-label="Close scanner">×</button></header>',
        '<div class="ap-body"></div>',
        '<p class="ap-status" role="status"></p>',
        '<footer></footer>',
        '<input type="file" accept="image/jpeg,image/png" hidden>',
      ].join('');
      const body = dialog.querySelector('.ap-body');
      const footer = dialog.querySelector('footer');
      const status = dialog.querySelector('.ap-status');
      const input = dialog.querySelector('input');
      const pages = [];
      const lifetime = new AbortController();
      let stream, video, source, corrected;
      let cameraRequest;
      let corners = cornersFor();
      let rotation = 0;
      let replacing = null;
      let stage;
      let busy = false;
      let closed = false;
      let confirmation;
      let busyImport = false;

      const message = text => { status.textContent = text; };
      const button = (text, handler, primary = false, parent = footer) => {
        const control = document.createElement('button');
        control.type = 'button';
        control.textContent = text;
        control.classList.toggle('ap-primary', primary);
        control.onclick = handler;
        parent.append(control);
        return control;
      };

      function stopCamera() {
        cameraRequest = null;
        stream?.getTracks().forEach(track => track.stop());
        stream = null;
        if (video) video.srcObject = null;
      }

      function setStage(next) {
        stage = next;
        dialog.dataset.stage = next;
        dialog.querySelector('h2').textContent = ({
          capture: replacing === null ? 'Scan a page' : 'Retake page ' + (replacing + 1),
          crop: 'Adjust corners', preview: 'Page preview', review: 'Scanned pages',
          processing: 'Preparing page', export: 'Creating PDF',
        })[next];
        stopCamera();
        body.replaceChildren();
        footer.replaceChildren();
        message('');
      }

      function close(result = null, error) {
        if (closed) return;
        closed = true;
        confirmation?.remove();
        lifetime.abort();
        stopCamera();
        pages.forEach(page => URL.revokeObjectURL(page.thumbnail));
        dialog.close();
        dialog.remove();
        if (focusBefore instanceof HTMLElement) focusBefore.focus();
        if (error) reject(error);
        else resolve(result);
      }

      function requestClose() {
        if (!pages.length && !source && !busy) {
          close();
          return;
        }
        if (confirmation) return;
        confirmation = document.createElement('dialog');
        confirmation.className = 'ap-scanner ap-confirm';
        confirmation.setAttribute('aria-label', 'Discard this scan?');
        const question = document.createElement('p');
        question.textContent = 'Discard this scan?';
        const actions = document.createElement('footer');
        button('Keep editing', () => confirmation.close(), true, actions);
        button('Discard scan', () => close(), false, actions);
        confirmation.append(question, actions);
        confirmation.addEventListener('close', () => {
          confirmation?.remove();
          confirmation = null;
        }, { once: true });
        document.body.append(confirmation);
        confirmation.showModal();
      }

      function choosePhoto() {
        input.value = '';
        input.click();
      }

      function captureScreen(requestAccess, resuming = false) {
        setStage('capture');
        source = corrected = null;
        const frame = document.createElement('div');
        frame.className = 'ap-camera';
        video = document.createElement('video');
        video.autoplay = true;
        video.playsInline = true;
        video.muted = true;
        const guide = document.createElement('div');
        guide.className = 'ap-guide';
        guide.setAttribute('aria-hidden', 'true');
        guide.hidden = true;
        frame.hidden = true;
        frame.append(video, guide);
        body.append(frame);

        const shutter = button('Capture page', () => {
          if (!stream || !video.videoWidth || !video.videoHeight || busy || busyImport) return;
          try {
            void loadSource(copyImage(video, video.videoWidth, video.videoHeight, 3200), true);
          } catch {
            message('Unable to capture page. Try again.');
          }
        }, true);
        shutter.classList.add('ap-shutter');
        shutter.hidden = true;
        const retry = button(resuming ? 'Resume camera' : 'Open camera', openCamera);
        button('Choose photo', choosePhoto);
        if (pages.length) button('Back to pages', () => review(replacing ?? pages.length - 1));

        async function openCamera() {
          if (cameraRequest || document.hidden || stage !== 'capture' || busy) return;
          if (!window.isSecureContext || !navigator.mediaDevices?.getUserMedia) {
            message('Live camera unavailable. Choose a photo.');
            return;
          }
          const request = {};
          cameraRequest = request;
          retry.disabled = true;
          message('Opening camera…');
          try {
            const opened = await navigator.mediaDevices.getUserMedia({
              video: { facingMode: { ideal: 'environment' }, width: { ideal: 2560 },
                height: { ideal: 1920 } },
              audio: false,
            });
            if (cameraRequest !== request || closed || document.hidden) {
              opened.getTracks().forEach(track => track.stop());
              return;
            }
            stream = opened;
            video.srcObject = stream;
            frame.hidden = false;
            await video.play();
            if (cameraRequest !== request) return;
            frame.style.setProperty('--ap-video-ratio', video.videoWidth / video.videoHeight);
            guide.hidden = false;
            shutter.hidden = false;
            shutter.focus();
            retry.hidden = true;
            message('');
            opened.getVideoTracks().forEach(track =>
              track.addEventListener('ended', () => {
                if (!closed && stream === opened && stage === 'capture') {
                  captureScreen(false);
                  message('Camera disconnected.');
                }
              }, { once: true }));
          } catch (error) {
            if (cameraRequest !== request) return;
            stopCamera();
            frame.hidden = true;
            const reason = error.name === 'NotAllowedError' ? 'Camera access is off.' :
              error.name === 'NotFoundError' ? 'No camera found.' : 'Camera unavailable.';
            message(reason + ' Choose a photo or retry.');
          } finally {
            if (cameraRequest === request) cameraRequest = null;
            retry.disabled = false;
          }
        }

        if (requestAccess) void openCamera();
      }

      async function loadSource(canvas, captured = false) {
        source = canvas;
        rotation = 0;
        setStage('processing');
        message(captured ? 'Page captured. Finding corners…' : 'Finding corners…');
        busy = true;
        let suggestion;
        try {
          const sample = copyImage(canvas, canvas.width, canvas.height, 360);
          suggestion = (await analyze(sample, null, lifetime.signal)).corners;
        } catch {
          // The corner editor is available when detection fails.
        } finally {
          busy = false;
        }
        corners = validCorners(suggestion) ? suggestion : cornersFor();
        if (!closed && stage === 'processing') showCrop();
      }

      function showCrop() {
        setStage('crop');
        const workspace = document.createElement('div');
        workspace.className = 'ap-crop';
        workspace.style.aspectRatio = source.width + ' / ' + source.height;
        workspace.style.setProperty('--ap-ratio', source.width / source.height);
        const image = copyImage(source, source.width, source.height, 1050);
        image.className = 'ap-crop-image';
        image.setAttribute('aria-label', 'Original page');
        const outline = document.createElement('div');
        outline.className = 'ap-crop-outline';
        const loupe = canvasFor(96, 96);
        loupe.className = 'ap-loupe';
        loupe.hidden = true;
        loupe.setAttribute('aria-hidden', 'true');
        workspace.append(image, outline);
        body.append(workspace);

        function move(index, x, y) {
          const proposed = corners.map((point, i) => i === index ? [clamp(x), clamp(y)] : point);
          if (!validCorners(proposed)) return;
          corners = proposed;
          render();
        }

        const handles = cornerNames.map((name, index) => {
          const handle = button('', null, false, workspace);
          handle.className = 'ap-handle';
          handle.setAttribute('aria-label', name + ' corner');
          let pointerOffsetX, pointerOffsetY;
          handle.onpointerdown = event => {
            if (event.button !== 0 || !event.isPrimary) return;
            const bounds = workspace.getBoundingClientRect();
            pointerOffsetX = event.clientX - bounds.left - corners[index][0] * bounds.width;
            pointerOffsetY = event.clientY - bounds.top - corners[index][1] * bounds.height;
            handle.focus();
            handle.setPointerCapture(event.pointerId);
          };
          handle.onpointermove = event => {
            if (!handle.hasPointerCapture(event.pointerId)) return;
            const bounds = workspace.getBoundingClientRect();
            move(index, (event.clientX - bounds.left - pointerOffsetX) / bounds.width,
              (event.clientY - bounds.top - pointerOffsetY) / bounds.height);
            const [x, y] = corners[index];
            const context = loupe.getContext('2d');
            context.fillStyle = '#fff';
            context.fillRect(0, 0, 96, 96);
            context.drawImage(source, 48 - x * source.width, 48 - y * source.height);
            context.strokeStyle = '#1766c2';
            context.beginPath();
            context.moveTo(38, 48);
            context.lineTo(58, 48);
            context.moveTo(48, 38);
            context.lineTo(48, 58);
            context.stroke();
            loupe.style.left = Math.max(0, Math.min(bounds.width - 96, x * bounds.width - 48)) + 'px';
            loupe.style.top = (y * bounds.height > 110 ? y * bounds.height - 106 : y * bounds.height + 28) + 'px';
            loupe.hidden = false;
          };
          handle.onlostpointercapture = () => { loupe.hidden = true; };
          handle.onkeydown = event => {
            const directions = { ArrowLeft: [-1, 0], ArrowRight: [1, 0],
              ArrowUp: [0, -1], ArrowDown: [0, 1] };
            const direction = directions[event.key];
            if (!direction) return;
            event.preventDefault();
            const step = event.shiftKey ? .02 : .003;
            move(index, corners[index][0] + direction[0] * step,
              corners[index][1] + direction[1] * step);
          };
          return handle;
        });
        workspace.append(loupe);

        function render() {
          outline.style.clipPath = 'polygon(' +
            corners.map(([x, y]) => `${x * 100}% ${y * 100}%`).join(',') + ')';
          handles.forEach((handle, index) => {
            handle.style.left = corners[index][0] * 100 + '%';
            handle.style.top = corners[index][1] * 100 + '%';
          });
        }

        render();

        button('Preview page', rectifyPage, true);
        button('Retake', () => captureScreen(true));
      }

      async function rectifyPage() {
        if (busy) return;
        setStage('processing');
        message('Straightening page…');
        busy = true;
        try {
          const result = await analyze(source, corners, lifetime.signal);
          if (closed || stage !== 'processing') return;
          corrected = canvasFor(result.width, result.height);
          corrected.getContext('2d').putImageData(
            new ImageData(result.data, result.width, result.height), 0, 0);
          showPreview();
        } catch {
          if (closed || stage !== 'processing') return;
          showCrop();
          message('Unable to straighten page. Adjust the corners and retry.');
        } finally {
          busy = false;
        }
      }

      function rotatedPage() {
        if (!rotation) return corrected;
        const sideways = rotation % 2 === 1;
        const result = canvasFor(sideways ? corrected.height : corrected.width,
          sideways ? corrected.width : corrected.height);
        const context = result.getContext('2d');
        context.translate(result.width / 2, result.height / 2);
        context.rotate(rotation * Math.PI / 2);
        context.drawImage(corrected, -corrected.width / 2, -corrected.height / 2);
        return result;
      }

      function showPreview() {
        setStage('preview');
        const page = rotatedPage();
        const viewport = document.createElement('div');
        viewport.className = 'ap-preview';
        viewport.tabIndex = 0;
        viewport.setAttribute('aria-label', 'Corrected page preview');
        const image = copyImage(page, page.width, page.height, 2600);
        image.setAttribute('aria-label', 'Corrected page');
        viewport.append(image);
        body.append(viewport);
        const keep = button('Keep page', async () => {
          if (busy) return;
          busy = true;
          keep.disabled = true;
          try {
            const blob = await encode(page);
            const total = pages.reduce((size, item, index) =>
              size + (index === replacing ? 0 : item.blob.size), blob.size);
            if (closed || stage !== 'preview') return;
            if (total > outputLimit) {
              message('Scan is too large. Use a tighter crop or scan fewer pages.');
              return;
            }
            const entry = { blob, thumbnail: URL.createObjectURL(blob) };
            if (replacing === null) pages.push(entry);
            else {
              URL.revokeObjectURL(pages[replacing].thumbnail);
              pages[replacing] = entry;
            }
            review(replacing ?? pages.length - 1, true);
          } catch {
            if (!closed && stage === 'preview') message('Unable to save page. Try again.');
          } finally {
            busy = false;
            keep.disabled = false;
          }
        }, true);
        button('Edit corners', () => { if (!busy) showCrop(); });
        button('Retake', () => { if (!busy) captureScreen(true); });
        button('Rotate', () => { if (!busy) { rotation = (rotation + 1) % 4; showPreview(); } });
        const zoom = button('Zoom in', () => {
          const zoomed = viewport.classList.toggle('ap-zoom');
          zoom.textContent = zoomed ? 'Fit page' : 'Zoom in';
          if (zoomed) viewport.focus();
        });
      }

      function review(focusIndex, added = false) {
        const index = Number.isInteger(focusIndex) ? focusIndex : pages.length - 1;
        setStage('review');
        replacing = null;
        source = corrected = null;
        const sheet = document.createElement('img');
        sheet.className = 'ap-sheet';
        sheet.src = pages[index].thumbnail;
        sheet.alt = 'Page ' + (index + 1) + ' of ' + pages.length;
        const rail = document.createElement('div');
        rail.className = 'ap-rail';
        rail.setAttribute('role', 'group');
        rail.setAttribute('aria-label', 'Scanned pages');
        pages.forEach((page, i) => {
          const tab = button(String(i + 1), () => review(i), false, rail);
          tab.setAttribute('aria-label', 'Page ' + (i + 1));
          tab.setAttribute('aria-pressed', String(index === i));
        });
        const actions = document.createElement('div');
        actions.className = 'ap-tools';
        const move = step => {
          const target = index + step;
          [pages[index], pages[target]] = [pages[target], pages[index]];
          review(target);
        };
        if (pages.length > 1) {
          button('Move earlier', () => move(-1), false, actions).disabled = index === 0;
          button('Move later', () => move(1), false, actions).disabled = index === pages.length - 1;
        }
        button('Retake', () => { replacing = index; captureScreen(true); }, false, actions);
        button('Remove', () => {
          URL.revokeObjectURL(pages.splice(index, 1)[0].thumbnail);
          if (pages.length) review(Math.min(index, pages.length - 1));
          else captureScreen(true);
        }, false, actions);
        body.append(sheet, rail, actions);
        const next = button('Add page', () => captureScreen(true));
        next.disabled = pages.length >= pageLimit;
        if (next.disabled) message('12-page limit reached.');
        const finish = button('Create PDF', async () => {
          if (busy) return;
          busy = true;
          setStage('export');
          message('Preparing scan…');
          try {
            const result = await Promise.all(pages.map(async page =>
              new Uint8Array(await page.blob.arrayBuffer())));
            if (!closed && stage === 'export') close(result);
          } catch {
            if (!closed && stage === 'export') {
              review();
              message('Unable to prepare scan. Try again.');
            }
          } finally {
            busy = false;
          }
        }, true);
        if (focusIndex !== undefined && !added) rail.children[index].focus();
        else (next.disabled ? finish : next).focus();
      }

      input.onchange = async () => {
        const file = input.files[0];
        if (!file || busy || busyImport || stage !== 'capture') return;
        if (file.size > inputLimit) {
          message('Choose a JPG or PNG under 20 MB.');
          return;
        }
        busyImport = true;
        try {
          const [width, height] = imageDimensions(await file.arrayBuffer());
          if (!width || !height || width * height > pixelLimit || Math.max(width, height) > 12000) {
            message('Photo dimensions are too large.');
            return;
          }
          if (closed || stage !== 'capture') return;
          const bitmap = await createImageBitmap(file);

          try {
            if (closed || stage !== 'capture') return;
            const canvas = copyImage(bitmap, bitmap.width, bitmap.height, 3200);
            await loadSource(canvas);
          } finally {
            bitmap.close();
          }
        } catch {
          if (!closed && stage === 'capture') message('Unable to open photo. Choose a JPG or PNG.');
        } finally {
          busyImport = false;
        }
      };

      dialog.querySelector('.ap-close').onclick = requestClose;
      dialog.addEventListener('cancel', event => { event.preventDefault(); requestClose(); });
      document.addEventListener('visibilitychange', () => {
        if (document.hidden && stage === 'capture' && (stream || cameraRequest)) {
          captureScreen(false, true);
        }
      }, { signal: lifetime.signal });
      window.addEventListener('beforeunload', event => {
        if (pages.length || source) {
          event.preventDefault();
          event.returnValue = true;
        }
      }, { signal: lifetime.signal });
      window.addEventListener('pagehide', () => close(), { signal: lifetime.signal });

      document.body.append(dialog);
      try {
        dialog.showModal();
        captureScreen(true);
      } catch (error) {
        close(null, error);
      }
    });
  }
})();
