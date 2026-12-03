(() => {
  'use strict';

  const base = new URL('.', document.currentScript.src);
  const pageLimit = 12;
  const inputLimit = 20 * 1024 * 1024;
  const pixelLimit = 30_000_000;
  const outputLimit = 15 * 1024 * 1024;
  const fullFrame = () => [[0, 0], [1, 0], [1, 1], [0, 1]];
  const cornerNames = ['Top left', 'Top right', 'Bottom right', 'Bottom left'];
  const clamp = value => Math.max(0, Math.min(1, value));
  const plural = (count, word) => count + ' ' + word + (count === 1 ? '' : 's');

  // Static icon paths (24px grid, stroked).
  const icons = {
    close: '<path d="M18 6 6 18"/><path d="m6 6 12 12"/>',
    back: '<path d="m15 18-6-6 6-6"/>',
    image: '<rect x="3" y="3" width="18" height="18" rx="2"/><circle cx="9" cy="9" r="2"/><path d="m21 15-3.1-3.1a2 2 0 0 0-2.8 0L6 21"/>',
    camera: '<path d="M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3z"/><circle cx="12" cy="13" r="3"/>',
    cameraOff: '<path d="m2 2 20 20"/><path d="M7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16"/><path d="M9.5 4h5L17 7h3a2 2 0 0 1 2 2v7.5"/><path d="M14.12 15.12A3 3 0 1 1 9.88 10.88"/>',
    rotate: '<path d="M21 12a9 9 0 1 1-9-9c2.52 0 4.93 1 6.74 2.74L21 8"/><path d="M21 3v5h-5"/>',
    trash: '<path d="M3 6h18"/><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6"/><path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/>',
    left: '<path d="M19 12H5"/><path d="m12 19-7-7 7-7"/>',
    right: '<path d="M5 12h14"/><path d="m12 5 7 7-7 7"/>',
    plus: '<path d="M5 12h14"/><path d="M12 5v14"/>',
    check: '<path d="M20 6 9 17l-5-5"/>',
  };

  function icon(name) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('aria-hidden', 'true');
    svg.innerHTML = icons[name];
    return svg;
  }

  function el(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text) node.textContent = text;
    return node;
  }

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

  function drawRotated(image, width, height, rotation, limit = Infinity) {
    const scale = Math.min(1, limit / Math.max(width, height));
    const w = Math.max(1, Math.round(width * scale));
    const h = Math.max(1, Math.round(height * scale));
    const sideways = rotation % 2 === 1;
    const canvas = canvasFor(sideways ? h : w, sideways ? w : h);
    const context = canvas.getContext('2d', { alpha: false });
    context.fillStyle = '#fff';
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.translate(canvas.width / 2, canvas.height / 2);
    context.rotate(rotation * Math.PI / 2);
    context.drawImage(image, -w / 2, -h / 2, w, h);
    return canvas;
  }

  const copyImage = (image, width, height, limit) => drawRotated(image, width, height, 0, limit);

  function encode(canvas, quality = .92) {
    return new Promise((resolve, reject) => {
      canvas.toBlob(blob => blob ? resolve(blob) : reject(new Error('Unable to encode page')),
        'image/jpeg', quality);
    });
  }

  async function renderPage(page, limit) {
    const bitmap = await createImageBitmap(page.blob);
    try {
      return drawRotated(bitmap, bitmap.width, bitmap.height, page.rotation, limit);
    } finally {
      bitmap.close();
    }
  }

  async function thumbnailFor(canvas) {
    const blob = await encode(copyImage(canvas, canvas.width, canvas.height, 520), .82);
    return URL.createObjectURL(blob);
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
      const dialog = el('dialog', 'ap-scanner');
      dialog.setAttribute('aria-labelledby', 'ap-scanner-title');
      dialog.innerHTML = [
        '<header class="ap-bar"><div class="ap-bar-start"></div>',
        '<h2 id="ap-scanner-title"></h2><div class="ap-bar-end"></div></header>',
        '<main class="ap-body"></main>',
        '<div class="ap-status-anchor"><p class="ap-status" role="status" aria-live="polite"></p></div>',
        '<footer class="ap-dock"></footer>',
        '<input class="ap-gallery" type="file" accept="image/jpeg,image/png" hidden>',
        '<input class="ap-photo" type="file" accept="image/jpeg,image/png" capture="environment" hidden>',
      ].join('');
      const $ = selector => dialog.querySelector(selector);
      const title = $('h2');
      const barStart = $('.ap-bar-start');
      const barEnd = $('.ap-bar-end');
      const body = $('.ap-body');
      const dock = $('.ap-dock');
      const status = $('.ap-status');
      const gallery = $('.ap-gallery');
      const photo = $('.ap-photo');
      const pages = [];
      const lifetime = new AbortController();
      let stage;
      let stream, video, cameraRequest, resumeCamera, pausedByVisibility = false;
      let source, corners, detected;
      let replacing = null;
      let busy = false;
      let closed = false;
      let confirmation;
      let toastTimer;
      let cleanups = [];

      function button(label, onClick, { variant = 'secondary', iconName, parent = dock, ariaLabel } = {}) {
        const control = el('button', 'ap-btn ap-' + variant);
        control.type = 'button';
        if (iconName) control.append(icon(iconName));
        if (label) control.append(el('span', null, label));
        if (ariaLabel) control.setAttribute('aria-label', ariaLabel);
        control.addEventListener('click', onClick);
        parent.append(control);
        return control;
      }

      function message(text, tone = 'error') {
        clearTimeout(toastTimer);
        status.textContent = text;
        status.dataset.tone = tone;
      }

      function toast(text) {
        message(text, 'info');
        toastTimer = setTimeout(() => { status.textContent = ''; }, 1800);
      }

      function stopCamera() {
        cameraRequest = null;
        stream?.getTracks().forEach(track => track.stop());
        stream = null;
        if (video) video.srcObject = null;
      }

      function setStage(next, heading, start = 'close') {
        stage = next;
        dialog.dataset.stage = next;
        title.textContent = heading;
        cleanups.splice(0).forEach(cleanup => cleanup());
        stopCamera();
        resumeCamera = null;
        pausedByVisibility = false;
        body.replaceChildren();
        dock.replaceChildren();
        barStart.replaceChildren();
        barEnd.replaceChildren();
        barEnd.hidden = false;
        if (start === 'close') {
          button('', requestClose, { variant: 'icon', iconName: 'close', parent: barStart,
            ariaLabel: 'Close scanner' });
        } else if (start === 'back') {
          button('', () => review(), { variant: 'icon', iconName: 'back', parent: barStart,
            ariaLabel: 'Back to pages' });
        }
        message('');
      }

      // Keeps an element at a fixed aspect ratio inside its stage area.
      function fit(element, ratio) {
        const area = element.parentElement;
        let current = ratio;
        const apply = () => {
          const style = getComputedStyle(area);
          const width = area.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
          const height = area.clientHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom);
          const fitted = Math.max(0, Math.min(width, height * current));
          element.style.width = fitted + 'px';
          element.style.height = fitted / current + 'px';
        };
        const observer = new ResizeObserver(apply);
        observer.observe(area);
        cleanups.push(() => observer.disconnect());
        apply();
        return next => { current = next; apply(); };
      }

      function working(next, heading, label) {
        setStage(next, heading, next === 'export' ? null : 'close');
        const panel = el('div', 'ap-working');
        panel.append(el('span', 'ap-spinner'), el('p', null, label));
        body.append(panel);
      }

      function confirmChoice(text, confirmLabel, cancelLabel = 'Cancel') {
        if (confirmation) return Promise.resolve(false);
        return new Promise(done => {
          const box = el('dialog', 'ap-confirm');
          box.setAttribute('aria-label', text);
          box.append(el('p', null, text));
          const actions = el('div', 'ap-confirm-actions');
          let answer = false;
          const cancel = button(cancelLabel, () => box.close(), { parent: actions });
          button(confirmLabel, () => { answer = true; box.close(); }, { variant: 'danger', parent: actions });
          box.append(actions);
          box.addEventListener('close', () => {
            box.remove();
            confirmation = null;
            done(answer && !closed);
          }, { once: true });
          confirmation = box;
          document.body.append(box);
          box.showModal();
          cancel.focus();
        });
      }

      function close(result = null, error) {
        if (closed) return;
        closed = true;
        confirmation?.close();
        lifetime.abort();
        cleanups.splice(0).forEach(cleanup => cleanup());
        clearTimeout(toastTimer);
        stopCamera();
        pages.forEach(page => URL.revokeObjectURL(page.thumb));
        dialog.close();
        dialog.remove();
        if (focusBefore instanceof HTMLElement) focusBefore.focus();
        if (error) reject(error);
        else resolve(result);
      }

      async function requestClose() {
        if (!pages.length && !source && !busy) {
          close();
          return;
        }
        const text = pages.length
          ? 'Discard ' + plural(pages.length, 'scanned page') + '?'
          : 'Discard this scan?';
        if (await confirmChoice(text, 'Discard', 'Keep scanning')) close();
      }

      function pick(input) {
        if (busy) return;
        input.value = '';
        input.click();
      }

      function captureScreen() {
        setStage('capture', replacing !== null ? 'Retake page ' + (replacing + 1)
          : pages.length ? 'Page ' + (pages.length + 1) : 'Scan document');
        source = null;
        button('', () => pick(gallery), { variant: 'icon', iconName: 'image', parent: barEnd,
          ariaLabel: 'Choose photo' });

        const area = el('div', 'ap-stage ap-stage-camera');
        const finder = el('div', 'ap-finder');
        video = el('video');
        video.autoplay = true;
        video.muted = true;
        video.playsInline = true;
        video.setAttribute('playsinline', '');
        const frame = el('div', 'ap-frame');
        frame.setAttribute('aria-hidden', 'true');
        for (let i = 0; i < 4; i++) frame.append(el('span'));
        const hint = el('p', 'ap-hint', 'Fit the page inside the frame');
        const flash = el('div', 'ap-flash');
        const loading = el('div', 'ap-loading');
        loading.append(el('span', 'ap-spinner'));
        finder.append(video, frame, hint, flash, loading);
        const empty = el('div', 'ap-empty');
        empty.hidden = true;
        area.append(finder, empty);
        body.append(area);
        const resize = fit(finder, 3 / 4);

        const start = el('div', 'ap-dock-start');
        const end = el('div', 'ap-dock-end');
        if (replacing !== null) {
          const index = replacing;
          button('Cancel', () => openPage(index), { variant: 'ghost', parent: start });
        } else if (pages.length) {
          const thumb = el('button', 'ap-thumb');
          thumb.type = 'button';
          thumb.setAttribute('aria-label', 'Review ' + plural(pages.length, 'page'));
          const image = el('img');
          image.src = pages[pages.length - 1].thumb;
          image.alt = '';
          thumb.append(image, el('span', 'ap-badge', String(pages.length)));
          thumb.onclick = () => review();
          start.append(thumb);
          button('Done', () => review(), { variant: 'secondary', parent: end });
        }
        const shutter = el('button', 'ap-shutter');
        shutter.type = 'button';
        shutter.disabled = true;
        shutter.setAttribute('aria-label', 'Capture page');
        dock.append(start, shutter, end);

        shutter.onclick = () => {
          if (!stream || !video.videoWidth || !video.videoHeight || busy) return;
          let canvas;
          try {
            canvas = copyImage(video, video.videoWidth, video.videoHeight, 3200);
          } catch {
            message('Unable to capture page. Try again.');
            return;
          }
          busy = true;
          shutter.disabled = true;
          video.pause();
          flash.classList.add('ap-flashing');
          setTimeout(() => {
            busy = false;
            if (!closed && stage === 'capture') void loadSource(canvas);
          }, 160);
        };

        function showEmpty(kind) {
          stopCamera();
          finder.hidden = true;
          shutter.style.visibility = 'hidden';
          barEnd.hidden = true;
          empty.hidden = false;
          empty.replaceChildren();
          const [heading, detail] = {
            denied: ['Camera access is off', 'Allow camera access in your browser settings, or take a photo instead.'],
            missing: ['No camera found', 'Choose a photo of the page.'],
            unsupported: ['Take a photo of the page', ''],
            failed: ['Camera unavailable', 'Try again, or take a photo instead.'],
          }[kind];
          const badge = el('div', 'ap-empty-icon');
          badge.append(icon(kind === 'unsupported' ? 'camera' : 'cameraOff'));
          empty.append(badge, el('h3', null, heading));
          if (detail) empty.append(el('p', null, detail));
          const actions = el('div', 'ap-empty-actions');
          if (kind === 'denied' || kind === 'failed') {
            button('Try again', openCamera, { variant: 'primary', parent: actions });
          }
          if (kind !== 'missing') {
            button('Take photo', () => pick(photo), {
              variant: kind === 'unsupported' ? 'primary' : 'secondary', iconName: 'camera', parent: actions });
          }
          button('Choose photo', () => pick(gallery), {
            variant: kind === 'missing' ? 'primary' : 'secondary', iconName: 'image', parent: actions });
          empty.append(actions);
          actions.firstChild.focus();
        }

        async function openCamera() {
          if (cameraRequest || closed || stage !== 'capture' || document.hidden) return;
          if (!window.isSecureContext || !navigator.mediaDevices?.getUserMedia) {
            showEmpty('unsupported');
            return;
          }
          const request = {};
          cameraRequest = request;
          empty.hidden = true;
          finder.hidden = false;
          shutter.style.visibility = '';
          shutter.disabled = true;
          barEnd.hidden = false;
          loading.hidden = false;
          try {
            const opened = await navigator.mediaDevices.getUserMedia({
              video: { facingMode: { ideal: 'environment' }, width: { ideal: 2560 },
                height: { ideal: 1920 } },
              audio: false,
            });
            if (cameraRequest !== request || closed || stage !== 'capture' || document.hidden) {
              opened.getTracks().forEach(track => track.stop());
              return;
            }
            stream = opened;
            video.srcObject = stream;
            await video.play();
            if (cameraRequest !== request) return;
            resize(video.videoWidth / video.videoHeight || 3 / 4);
            loading.hidden = true;
            shutter.disabled = false;
            opened.getVideoTracks().forEach(track =>
              track.addEventListener('ended', () => {
                if (!closed && stream === opened && stage === 'capture') showEmpty('failed');
              }, { once: true }));
          } catch (error) {
            if (cameraRequest !== request) return;
            showEmpty(error.name === 'NotAllowedError' || error.name === 'SecurityError' ? 'denied'
              : error.name === 'NotFoundError' || error.name === 'OverconstrainedError' ? 'missing'
              : 'failed');
          } finally {
            if (cameraRequest === request) cameraRequest = null;
          }
        }

        resumeCamera = () => {
          if (stage !== 'capture') return;
          loading.hidden = false;
          shutter.disabled = true;
          void openCamera();
        };
        void openCamera();
      }

      async function importPhoto(input) {
        const file = input.files?.[0];
        if (!file || busy || stage !== 'capture') return;
        if (file.size > inputLimit) {
          message('Choose a JPG or PNG under 20 MB.');
          return;
        }
        busy = true;
        let canvas;
        try {
          const [width, height] = imageDimensions(await file.arrayBuffer());
          if (!width || !height || width * height > pixelLimit || Math.max(width, height) > 12000) {
            message('Photo resolution is too high.');
            return;
          }
          if (closed || stage !== 'capture') return;
          const bitmap = await createImageBitmap(file);
          try {
            canvas = copyImage(bitmap, bitmap.width, bitmap.height, 3200);
          } finally {
            bitmap.close();
          }
        } catch {
          if (!closed && stage === 'capture') message('Unable to open photo. Choose a JPG or PNG.');
          return;
        } finally {
          busy = false;
        }
        if (!closed && stage === 'capture') await loadSource(canvas);
      }

      async function loadSource(canvas) {
        source = canvas;
        working('processing', 'Adjust edges', 'Finding page edges');
        busy = true;
        let suggestion;
        try {
          const sample = copyImage(canvas, canvas.width, canvas.height, 360);
          suggestion = (await analyze(sample, null, lifetime.signal)).corners;
        } catch {
          // Manual corners remain available when detection fails.
        } finally {
          busy = false;
        }
        if (closed || stage !== 'processing') return;
        detected = validCorners(suggestion) ? suggestion : null;
        corners = detected || fullFrame();
        showCrop();
      }

      function showCrop(error) {
        setStage('crop', 'Adjust edges');
        const area = el('div', 'ap-stage ap-stage-crop');
        const workspace = el('div', 'ap-crop');
        const image = copyImage(source, source.width, source.height, 1600);
        image.className = 'ap-crop-image';
        image.setAttribute('aria-hidden', 'true');
        const svgNS = 'http://www.w3.org/2000/svg';
        const mask = document.createElementNS(svgNS, 'svg');
        mask.setAttribute('class', 'ap-crop-mask');
        mask.setAttribute('viewBox', '0 0 100 100');
        mask.setAttribute('preserveAspectRatio', 'none');
        mask.setAttribute('aria-hidden', 'true');
        const shade = document.createElementNS(svgNS, 'path');
        shade.setAttribute('class', 'ap-shade');
        shade.setAttribute('fill-rule', 'evenodd');
        const edge = document.createElementNS(svgNS, 'polygon');
        edge.setAttribute('class', 'ap-edge');
        mask.append(shade, edge);
        const loupe = canvasFor(208, 208);
        loupe.className = 'ap-loupe';
        loupe.hidden = true;
        loupe.setAttribute('aria-hidden', 'true');
        workspace.append(image, mask);
        area.append(workspace);
        body.append(area, el('p', 'ap-caption', 'Drag the corners to the page edges'));
        fit(workspace, source.width / source.height);

        function move(index, x, y) {
          const proposed = corners.map((point, i) => i === index ? [clamp(x), clamp(y)] : point);
          if (!validCorners(proposed)) return;
          corners = proposed;
          render();
        }

        function magnify(index, bounds) {
          const [x, y] = corners[index];
          const size = 104;
          const region = size / 2.5 * (source.width / bounds.width);
          const context = loupe.getContext('2d');
          context.fillStyle = '#000';
          context.fillRect(0, 0, loupe.width, loupe.height);
          context.drawImage(source, x * source.width - region / 2, y * source.height - region / 2,
            region, region, 0, 0, loupe.width, loupe.height);
          context.strokeStyle = '#4a86ff';
          context.lineWidth = 3;
          context.beginPath();
          context.moveTo(84, 104); context.lineTo(124, 104);
          context.moveTo(104, 84); context.lineTo(104, 124);
          context.stroke();
          const px = x * bounds.width, py = y * bounds.height;
          loupe.style.left = Math.max(-8, Math.min(bounds.width - size + 8, px - size / 2)) + 'px';
          loupe.style.top = (py > size + 40 ? py - size - 36 : py + 36) + 'px';
          loupe.hidden = false;
        }

        const handles = cornerNames.map((name, index) => {
          const handle = button('', null, { variant: 'handle', parent: workspace,
            ariaLabel: name + ' corner' });
          let offsetX, offsetY;
          handle.onpointerdown = event => {
            if (event.button !== 0 || !event.isPrimary) return;
            const bounds = workspace.getBoundingClientRect();
            offsetX = event.clientX - bounds.left - corners[index][0] * bounds.width;
            offsetY = event.clientY - bounds.top - corners[index][1] * bounds.height;
            handle.focus();
            handle.setPointerCapture(event.pointerId);
            handle.classList.add('ap-dragging');
            magnify(index, bounds);
          };
          handle.onpointermove = event => {
            if (!handle.hasPointerCapture(event.pointerId)) return;
            const bounds = workspace.getBoundingClientRect();
            move(index, (event.clientX - bounds.left - offsetX) / bounds.width,
              (event.clientY - bounds.top - offsetY) / bounds.height);
            magnify(index, bounds);
          };
          handle.onlostpointercapture = () => {
            loupe.hidden = true;
            handle.classList.remove('ap-dragging');
          };
          handle.onkeydown = event => {
            const direction = { ArrowLeft: [-1, 0], ArrowRight: [1, 0],
              ArrowUp: [0, -1], ArrowDown: [0, 1] }[event.key];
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
          const points = corners.map(([x, y]) => (x * 100).toFixed(3) + ' ' + (y * 100).toFixed(3));
          shade.setAttribute('d', 'M0 0H100V100H0Z M' + points.join(' L') + 'Z');
          edge.setAttribute('points', points.join(' '));
          handles.forEach((handle, index) => {
            handle.style.left = corners[index][0] * 100 + '%';
            handle.style.top = corners[index][1] * 100 + '%';
          });
        }
        render();

        if (detected) {
          let full = false;
          const toggle = button('Full photo', () => {
            full = !full;
            corners = full ? fullFrame() : detected;
            toggle.firstChild.textContent = full ? 'Auto edges' : 'Full photo';
            render();
          }, { variant: 'link', parent: barEnd });
        }

        button('Retake', () => captureScreen(), { iconName: 'camera' });
        const save = button(replacing !== null ? 'Replace page' : 'Save page', savePage,
          { variant: 'primary', iconName: 'check' });
        if (error) message(error);
      }

      async function savePage() {
        if (busy || !source) return;
        const index = replacing;
        working('processing', 'Adjust edges', 'Straightening page');
        busy = true;
        try {
          const result = await analyze(source, corners, lifetime.signal);
          if (closed || stage !== 'processing') return;
          const page = canvasFor(result.width, result.height);
          page.getContext('2d').putImageData(
            new ImageData(result.data, result.width, result.height), 0, 0);
          const blob = await encode(page);
          const total = pages.reduce((size, item, i) => size + (i === index ? 0 : item.blob.size),
            blob.size);
          if (closed || stage !== 'processing') return;
          if (total > outputLimit) {
            busy = false;
            showCrop('Scan is too large. Crop tighter or scan fewer pages.');
            return;
          }
          const thumb = await thumbnailFor(page);
          if (closed || stage !== 'processing') {
            URL.revokeObjectURL(thumb);
            return;
          }
          const entry = { blob, thumb, rotation: 0 };
          if (index === null) pages.push(entry);
          else {
            URL.revokeObjectURL(pages[index].thumb);
            pages[index] = entry;
          }
          source = null;
          replacing = null;
          busy = false;
          if (index !== null) {
            openPage(index);
            toast('Page ' + (index + 1) + ' replaced');
          } else if (pages.length >= pageLimit) {
            review();
          } else {
            captureScreen();
            toast('Page ' + pages.length + ' saved');
          }
        } catch {
          if (!closed && stage === 'processing') {
            busy = false;
            showCrop('Unable to straighten page. Adjust the corners and try again.');
          }
        } finally {
          busy = false;
        }
      }

      function review(focusIndex) {
        replacing = null;
        source = null;
        if (!pages.length) {
          captureScreen();
          return;
        }
        setStage('review', plural(pages.length, 'page'));
        const grid = el('ol', 'ap-grid');
        grid.setAttribute('aria-label', 'Scanned pages');
        const cards = pages.map((page, index) => {
          const item = el('li');
          const card = el('button', 'ap-card');
          card.type = 'button';
          card.setAttribute('aria-label', 'Open page ' + (index + 1));
          const image = el('img');
          image.src = page.thumb;
          image.alt = '';
          card.append(image, el('span', 'ap-card-number', String(index + 1)));
          card.onclick = () => openPage(index);
          item.append(card);
          grid.append(item);
          return card;
        });
        body.append(grid);
        const add = button('Add page', () => captureScreen(), { iconName: 'plus' });
        add.disabled = pages.length >= pageLimit;
        const finish = button('Create PDF', exportPdf, { variant: 'primary' });
        if (add.disabled) message(pageLimit + '-page limit reached', 'info');
        if (Number.isInteger(focusIndex) && cards[focusIndex]) {
          cards[focusIndex].focus();
          cards[focusIndex].scrollIntoView({ block: 'nearest' });
        } else {
          finish.focus({ preventScroll: true });
        }
      }

      function openPage(index, focusLabel) {
        replacing = null;
        source = null;
        const page = pages[index];
        if (!page) {
          review();
          return;
        }
        setStage('page', 'Page ' + (index + 1) + ' of ' + pages.length, 'back');
        const area = el('div', 'ap-stage ap-stage-page');
        const preview = el('img', 'ap-page');
        preview.src = page.thumb;
        preview.alt = 'Page ' + (index + 1);
        area.append(preview);
        body.append(area);
        let current = true;
        cleanups.push(() => { current = false; });
        renderPage(page, 2000).then(canvas => {
          if (!current) return;
          canvas.className = 'ap-page';
          canvas.setAttribute('role', 'img');
          canvas.setAttribute('aria-label', 'Page ' + (index + 1));
          preview.replaceWith(canvas);
        }).catch(() => {});

        const tools = [];
        if (pages.length > 1) {
          tools.push(['Earlier', 'left', () => movePage(index, -1), index === 0]);
          tools.push(['Later', 'right', () => movePage(index, 1), index === pages.length - 1]);
        }
        tools.push(['Rotate', 'rotate', () => rotatePage(index)]);
        tools.push(['Retake', 'camera', () => { replacing = index; captureScreen(); }]);
        tools.push(['Delete', 'trash', () => removePage(index)]);
        for (const [label, iconName, handler, disabled] of tools) {
          const tool = button(label, handler, { variant: 'tool', iconName });
          tool.disabled = Boolean(disabled);
          if (label === focusLabel) tool.focus({ preventScroll: true });
        }
      }

      function movePage(index, step) {
        const target = index + step;
        if (busy || target < 0 || target >= pages.length) return;
        [pages[index], pages[target]] = [pages[target], pages[index]];
        openPage(target, step < 0 ? 'Earlier' : 'Later');
      }

      async function rotatePage(index) {
        if (busy) return;
        busy = true;
        const page = pages[index];
        try {
          const rotation = (page.rotation + 1) % 4;
          const thumb = await thumbnailFor(await renderPage({ ...page, rotation }, 520));
          if (closed || stage !== 'page' || pages[index] !== page) {
            URL.revokeObjectURL(thumb);
            return;
          }
          URL.revokeObjectURL(page.thumb);
          page.thumb = thumb;
          page.rotation = rotation;
          busy = false;
          openPage(index, 'Rotate');
        } catch {
          if (!closed && stage === 'page') message('Unable to rotate page. Try again.');
        } finally {
          busy = false;
        }
      }

      async function removePage(index) {
        if (busy) return;
        if (!await confirmChoice('Delete page ' + (index + 1) + '?', 'Delete')) return;
        if (closed || stage !== 'page' || !pages[index]) return;
        URL.revokeObjectURL(pages.splice(index, 1)[0].thumb);
        if (pages.length) {
          review(Math.min(index, pages.length - 1));
          toast('Page deleted');
        } else {
          captureScreen();
        }
      }

      async function exportPdf() {
        if (busy || !pages.length) return;
        busy = true;
        working('export', 'Creating PDF', 'Preparing ' + plural(pages.length, 'page'));
        try {
          const result = [];
          let total = 0;
          for (const page of pages) {
            const blob = page.rotation ? await encode(await renderPage(page)) : page.blob;
            total += blob.size;
            result.push(new Uint8Array(await blob.arrayBuffer()));
            if (closed || stage !== 'export') return;
          }
          if (total > outputLimit) {
            busy = false;
            review();
            message('Scan is too large. Remove a page and try again.');
            return;
          }
          close(result);
        } catch {
          if (!closed && stage === 'export') {
            busy = false;
            review();
            message('Unable to create PDF. Try again.');
          }
        } finally {
          busy = false;
        }
      }

      gallery.onchange = () => void importPhoto(gallery);
      photo.onchange = () => void importPhoto(photo);
      dialog.addEventListener('cancel', event => {
        event.preventDefault();
        if (busy) return;
        if (stage === 'page') review();
        else void requestClose();
      });
      document.addEventListener('visibilitychange', () => {
        if (stage !== 'capture') return;
        if (document.hidden) {
          if (stream || cameraRequest) {
            pausedByVisibility = true;
            stopCamera();
          }
        } else if (pausedByVisibility) {
          pausedByVisibility = false;
          resumeCamera?.();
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
        captureScreen();
      } catch (error) {
        close(null, error);
      }
    });
  }
})();
