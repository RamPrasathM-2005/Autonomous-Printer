{{flutter_js}}
{{flutter_build_config}}

// Earlier releases registered Flutter's caching service worker. Remove only
// this application's registration before loading the current web build.
(async () => {
  const assetRoot = new URL('./', document.currentScript?.src || document.baseURI).href;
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
