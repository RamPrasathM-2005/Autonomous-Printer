{{flutter_js}}
{{flutter_build_config}}

(async () => {
  const assetRoot = new URL('./', document.currentScript?.src || document.baseURI).href;
  // Packaged releases serve this script from base/flutter-assets-<content hash>/.
  const assetDirectory = (assetRoot.match(/\/(flutter-assets-[0-9a-f]{20})\/$/) || [])[1];
  window.achupporiAssetBase = assetRoot;

  // A CDN can hold an old index.html after an upgrade. Compare this build with the
  // live release marker; if it differs, reload once with ?v=<new asset directory>.
  // The query string is part of the CDN cache key, so that URL reaches the origin.
  const page = new URL(window.location.href);
  const requested = page.searchParams.get('v');
  if (requested !== null) {
    page.searchParams.delete('v');
    history.replaceState(history.state, '', page.href);
  }
  if (assetDirectory) {
    fetch(new URL('deployment.json?t=' + Date.now(), document.baseURI), {cache: 'no-store'})
      .then((response) => (response.ok ? response.json() : null))
      .then((marker) => {
        const live = marker && marker.asset_directory;
        // Stop after one attempt for a target so a CDN that ignores query strings cannot loop.
        if (!/^flutter-assets-[0-9a-f]{20}$/.test(live || '') || live === assetDirectory || requested === live) return;
        page.searchParams.set('v', live);
        window.location.replace(page.href);
      })
      .catch(() => {});
  }

  // Earlier releases registered Flutter's caching service worker. Remove only
  // this application's registration before loading the current web build.
  if ('serviceWorker' in navigator) {
    try {
      const scope = new URL('./', document.baseURI).href;
      const registrations = await navigator.serviceWorker.getRegistrations();
      await Promise.all(registrations
        .filter((registration) => registration.scope === scope)
        .map((registration) => registration.unregister()));
    } catch (error) {
      console.warn('Could not remove the previous Achuppori service worker.', error);
    }
  }
  await _flutter.loader.load({config: {
    entrypointBaseUrl: assetRoot,
    assetBase: assetRoot,
    canvasKitBaseUrl: new URL('canvaskit/', assetRoot).href,
  }});
})();
