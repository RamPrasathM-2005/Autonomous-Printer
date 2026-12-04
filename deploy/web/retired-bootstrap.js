// Installed as flutter-assets-<old hash>/flutter_bootstrap.js for retired builds.
// A browser or CDN that still holds an old index.html loads this file instead of
// the old app, then moves to the live build through a fresh cache key (?v=).
(() => {
  const page = new URL(window.location.href);
  const requested = page.searchParams.get('v');
  fetch(new URL('deployment.json?t=' + Date.now(), document.baseURI), {cache: 'no-store'})
    .then((response) => (response.ok ? response.json() : null))
    .then((marker) => {
      const live = marker && marker.asset_directory;
      if (!/^flutter-assets-[0-9a-f]{20}$/.test(live || '')) throw new Error('No release marker');
      // One attempt per target: a CDN that ignores query strings must not cause a loop.
      if (requested === live) throw new Error('Cached page persists');
      page.searchParams.set('v', live);
      window.location.replace(page.href);
    })
    .catch(() => {
      document.body.innerHTML = '<p style="font:16px sans-serif;padding:24px">'
        + 'A new version is available. Close this tab and open the site again.</p>';
    });
})();
