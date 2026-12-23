# Builds the Flutter web app on the server, so nobody needs Flutter installed.
# Works with the classic Docker builder (no BuildKit features).
FROM debian:bookworm-slim AS build
ARG FLUTTER_VERSION=3.47.5
ARG FLUTTER_SHA256=2132e990f236f8d22e7c6314b29a191a95b10d7cbcfec9b4e2e303d996652cbb
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl git unzip xz-utils \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --create-home --uid 10002 builder
USER builder
WORKDIR /home/builder
# The SDK layer is cached, so only the first update downloads it.
RUN curl -fsSL -o flutter.tar.xz \
        "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
    && echo "${FLUTTER_SHA256}  flutter.tar.xz" | sha256sum -c - \
    && tar -xJf flutter.tar.xz && rm flutter.tar.xz \
    && git config --global --add safe.directory /home/builder/flutter
ENV PATH="/home/builder/flutter/bin:${PATH}" FLUTTER_SUPPRESS_ANALYTICS=true
RUN flutter config --no-analytics --no-cli-animations && flutter precache --web
COPY --chown=builder:builder pubspec.yaml pubspec.lock ./app/
WORKDIR /home/builder/app
RUN flutter pub get --enforce-lockfile
COPY --chown=builder:builder . .
ARG APP_RELEASE
RUN test -n "$APP_RELEASE" && flutter build web --release --output /home/builder/web \
        --base-href /achuppori/ --dart-define=BACKEND_URL=https://nec.edu.in/achuppori \
        --dart-define=APP_RELEASE="$APP_RELEASE" --no-web-resources-cdn --no-wasm-dry-run

# Keep only the website. Saving the whole Flutter SDK as an image takes minutes and gigabytes.
FROM scratch
COPY --from=build /home/builder/web /home/builder/web
CMD ["website-files-only"]
