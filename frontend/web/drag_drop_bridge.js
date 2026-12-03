// HTML5 Native Drag & Drop Bridge for Achuppori
(function() {
  const registrations = [];
  let pending = Promise.resolve();
  let dragCounter = 0;
  let dragTimer = null;

  function notifyState(isDragging) {
    const activeStateCallback = registrations.at(-1)?.onStateChange;
    if (activeStateCallback) {
      try {
        activeStateCallback(isDragging);
      } catch (e) {
        console.error('Error in drag state callback:', e);
      }
    }
  }

  window.initWebDragDrop = function(onStateChange, onFileDrop) {
    registrations.push({onStateChange, onFileDrop});
  };

  window.clearWebDragDrop = function(owner) {
    const index = registrations.findIndex(entry => entry.onFileDrop === owner);
    if (index < 0) return;
    registrations.splice(index, 1);
    dragCounter = 0;
    if (dragTimer) {
      clearTimeout(dragTimer);
      dragTimer = null;
    }
  };

  function hasFiles(e) {
    if (!e.dataTransfer) return false;
    const types = e.dataTransfer.types;
    if (!types) return true;
    for (let i = 0; i < types.length; i++) {
      if (types[i] === 'Files' || types[i] === 'application/x-moz-file') {
        return true;
      }
    }
    return false;
  }

  window.addEventListener('dragenter', function(e) {
    if (!hasFiles(e)) return;
    e.preventDefault();
    dragCounter++;
    if (dragCounter === 1) {
      notifyState(true);
    }
  }, true);

  window.addEventListener('dragover', function(e) {
    if (!hasFiles(e)) return;
    e.preventDefault();
    if (e.dataTransfer) {
      e.dataTransfer.dropEffect = 'copy';
    }

    if (dragCounter <= 0) {
      dragCounter = 1;
      notifyState(true);
    }

    if (dragTimer) clearTimeout(dragTimer);
    dragTimer = setTimeout(function() {
      dragCounter = 0;
      notifyState(false);
    }, 400);
  }, true);

  window.addEventListener('dragleave', function(e) {
    e.preventDefault();
    dragCounter--;

    if (!e.relatedTarget || e.clientX <= 0 || e.clientY <= 0 ||
        e.clientX >= window.innerWidth || e.clientY >= window.innerHeight) {
      dragCounter = 0;
    }

    if (dragCounter <= 0) {
      dragCounter = 0;
      if (dragTimer) clearTimeout(dragTimer);
      notifyState(false);
    }
  }, true);

  window.addEventListener('dragend', function(e) {
    dragCounter = 0;
    if (dragTimer) clearTimeout(dragTimer);
    notifyState(false);
  }, true);

  window.addEventListener('drop', function(e) {
    e.preventDefault();
    e.stopPropagation();
    dragCounter = 0;
    if (dragTimer) {
      clearTimeout(dragTimer);
      dragTimer = null;
    }
    notifyState(false);

    if (!e.dataTransfer) return;

    let files = [];
    if (e.dataTransfer.files && e.dataTransfer.files.length > 0) {
      files = Array.from(e.dataTransfer.files);
    } else if (e.dataTransfer.items && e.dataTransfer.items.length > 0) {
      for (let i = 0; i < e.dataTransfer.items.length; i++) {
        const item = e.dataTransfer.items[i];
        if (item.kind === 'file') {
          const f = item.getAsFile();
          if (f) files.push(f);
        }
      }
    }

    if (files.length === 0) return;

    const owner = registrations.at(-1);
    if (!owner) return;
    pending = pending.then(async () => {
      for (const file of files) {
        if (registrations.at(-1) !== owner) return;
        const bytes = new Uint8Array(await file.arrayBuffer());
        if (registrations.at(-1) !== owner) return;
        await owner.onFileDrop(file.name, bytes);
      }
    }).catch(() => console.error('Unable to read dropped files.'));
  }, true);
})();
