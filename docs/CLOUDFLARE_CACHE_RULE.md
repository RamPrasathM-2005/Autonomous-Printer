# Cloudflare rule for the existing NEC hostname

Create one **Cache Rule** in the `nec.edu.in` zone. Match this expression:

```text
(http.host eq "nec.edu.in" and (http.request.uri.path eq "/achuppori" or starts_with(http.request.uri.path, "/achuppori/")))
```

Set **Cache eligibility → Bypass cache**. Put it after any broader rule that
would otherwise override it, and check the Rules order. Do not apply a rule to
all of `nec.edu.in`, which also serves other college systems. Do not set an
Edge TTL that ignores origin `Cache-Control` on this path. Once active, purge
these exact URLs if they were previously cached:

```text
https://nec.edu.in/achuppori/
https://nec.edu.in/achuppori/index.html
https://nec.edu.in/achuppori/flutter_bootstrap.js
https://nec.edu.in/achuppori/flutter.js
https://nec.edu.in/achuppori/main.dart.js
https://nec.edu.in/achuppori/version.json
https://nec.edu.in/achuppori/env.json
https://nec.edu.in/achuppori/flutter_service_worker.js
```

The deployed `web/deployment.json` is the release marker. Verify it through
the public URL and directly at the origin before reopening the application.
`CF-Cache-Status: DYNAMIC` or `BYPASS` can both indicate a bypass; `HIT` on
this path means the rule or its ordering needs review. A Cloudflare 52x error
is an origin/connection problem; use the origin and API health checks in the
manual deployment guide before changing cache settings.

Keep the bypass rule while `main.dart.js` and other Flutter files have stable
names. Content-hashed asset caching requires a separate tested build strategy.
