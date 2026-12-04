# Cloudflare cutover for nec.edu.in/achuppori

Optional since `release-20261204-r1`: versioned asset folders, `no-store` headers and the `?v=` self-correction keep users on the current build without this rule or a purge. Apply it when the college Cloudflare administrator is available, as extra protection.

Before the maintenance window, create or update a Cache Rule in the `nec.edu.in` zone. Scope it to the campus printing application.

```text
(http.host eq "nec.edu.in" and (http.request.uri.path eq "/achuppori" or starts_with(http.request.uri.path, "/achuppori/")))
```

Set **Cache eligibility → Bypass cache**. Place the rule after broader matching cache rules, since the last conflicting eligibility setting wins. Keep the other college applications' settings intact. Use Cloudflare Trace for `https://nec.edu.in/achuppori/` and `https://nec.edu.in/achuppori/api/payments/capabilities` to check the matching rules. [Cloudflare rule priority](https://developers.cloudflare.com/cache/how-to/cache-rules/order/)

After the operator verifies the new release directly through Apache, open **Caching → Configuration → Purge Cache → Custom Purge**. Choose **Prefix** and enter `nec.edu.in/achuppori`, without a scheme. If the dashboard only offers URL purging, purge the following exact URLs. Include previously cached URL variants when a custom cache key or rewrite applies. [Cloudflare prefix purge](https://developers.cloudflare.com/cache/how-to/purge-cache/purge_by_prefix/)

```text
https://nec.edu.in/achuppori
https://nec.edu.in/achuppori/
https://nec.edu.in/achuppori/index.html
https://nec.edu.in/achuppori/release-info.json
https://nec.edu.in/achuppori/deployment.json
https://nec.edu.in/achuppori/env.json
https://nec.edu.in/achuppori/version.json
https://nec.edu.in/achuppori/flutter.js
https://nec.edu.in/achuppori/flutter_bootstrap.js
https://nec.edu.in/achuppori/flutter_service_worker.js
https://nec.edu.in/achuppori/main.dart.js
https://nec.edu.in/achuppori/api/payments/capabilities
https://nec.edu.in/achuppori/health
https://nec.edu.in/achuppori/downloads/achuppori.apk
https://nec.edu.in/achuppori/downloads/achuppori-x86_64.apk
```

Run the origin and public checks in section 7 of the server-room guide (`docs/MANUAL_PRODUCTION_DEPLOYMENT.md` in GitHub, `MANUAL_DEPLOYMENT.md` in the handoff ZIP). Use the ordinary URL without a cache-busting query. Check the HTML entry point as well as the release marker: an old index can still load an old application. A response with `CF-Cache-Status: HIT` or `STALE`, or a repeat `MISS`, needs rule inspection. `DYNAMIC` and `BYPASS` are consistent with an uncached response. If campus DNS reaches the origin directly, repeat the public checks externally to exercise Cloudflare. [Cloudflare cache responses](https://developers.cloudflare.com/cache/concepts/cache-responses/)

If only an existing browser shows old content, close its Achuppori tabs and reopen the app. If needed, unregister only the service worker scoped to `https://nec.edu.in/achuppori/` in the browser's developer tools and reload. The new build uses a versioned asset directory and retires the old app registration. Other services share this hostname.

A public 52x with a healthy local origin needs investigation of origin reachability, TLS or timeouts. A 503 on loopback needs the API/worker checks in the deployment guide. Purging the cache cannot repair a stopped worker or a failed migration.
