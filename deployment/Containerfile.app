# syntax=docker/dockerfile:1

ARG BUILDER_IMAGE="hexpm/elixir:1.20.5-erlang-29.2-alpine-3.25.1@sha256:61460c1b941dda3ccaeff97b7e0475d4ab612c6db8d3a36fa62209071605c721"
ARG RUST_IMAGE="rust:1.99.1-alpine@sha256:44819b27be4c97b0e4d7203bd2e02c4820f97700211b6a37fb4c246a2de59383"
ARG RUNNER_IMAGE="alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e"

# Builds the program that runs the assistant's scripts (Mix.Tasks.Compile.Script). Its Rust version
# is the rust-version of native/script/Cargo.toml.
FROM ${RUST_IMAGE} AS script

WORKDIR /script
COPY native/script ./
RUN cargo build --release --locked

FROM ${BUILDER_IMAGE} AS compiled

# github-cli verifies the provenance of the published translation snapshot. vips-dev is for vix,
# see VIX_COMPILATION_MODE below.
RUN apk add --no-cache build-base git nodejs npm curl github-cli vips-dev

WORKDIR /app

# Keep in sync with hex-version in devenv.nix (checked by the lint job in ci.yml).
ARG HEX_VERSION="2.8.0"

RUN mix local.hex "${HEX_VERSION}" --force && \
  mix local.rebar --force

ENV MIX_ENV="prod"

COPY mix.exs mix.lock ./
RUN mix deps.get --only $MIX_ENV --check-locked
RUN mkdir config

COPY config/config.exs config/${MIX_ENV}.exs config/

# GitHub's release redirect headers exceed the 10 KB :httpc limit, so
# rustler_precompiled and elixir_make cannot download precompiled NIFs. Fetch
# them with curl into their caches, where the package checksums still apply.
ENV RUSTLER_PRECOMPILED_GLOBAL_CACHE_PATH="/root/.cache/rustler_precompiled" \
    ELIXIR_MAKE_CACHE_DIR="/root/.cache/elixir_make"
RUN fetch() { mkdir -p "$1" && curl -fsSL --retry 3 -o "$1/$3" "$2/$3"; } && \
    latest() { grep -o "$1" "$2" | sort -V | tail -n 1; } && \
    arch=$(uname -m) && \
    mdex=$(latest "libmdex_native_nif-v[0-9.]*-nif-2.15-${arch}-unknown-linux-musl.so.tar.gz" \
      deps/mdex_native/checksum-Elixir.MDExNative.Native.exs) && \
    lazy_html=$(latest "lazy_html-nif-[0-9.]*-${arch}-linux-musl-[0-9.]*.tar.gz" deps/lazy_html/checksum.exs) && \
    fetch "$RUSTLER_PRECOMPILED_GLOBAL_CACHE_PATH" \
      "https://github.com/leandrocp/mdex_native/releases/download/v$(echo "$mdex" | cut -d- -f2 | cut -c2-)" "$mdex" && \
    fetch "$ELIXIR_MAKE_CACHE_DIR" \
      "https://github.com/dashbitco/lazy_html/releases/download/v$(basename "${lazy_html##*-}" .tar.gz)" "$lazy_html"

# vix's precompiled NIF brings its own libvips and image decoders, which no scanner sees and which
# get fixes only with a new vix. Users' images are decoded with Alpine's libvips instead: apk
# upgrades it in the runtime image, and scripts/advisories_watch.py reports its vulnerabilities.
ENV VIX_COMPILATION_MODE="PLATFORM_PROVIDED_LIBVIPS"

# Keep expensive dependency compilation independent of npm and asset changes.
RUN export HALF_CORES=$(($(nproc) / 2)) && \
    export MAKEFLAGS="-j${HALF_CORES}" && \
    export MIX_OS_DEPS_COMPILE_PARTITION_COUNT="${HALF_CORES}" && \
    mix deps.compile

COPY assets/package.json assets/package-lock.json assets/
COPY assets/patches assets/patches
COPY assets/.npmrc assets/.npmrc
RUN npm ci --prefix assets

COPY priv priv
COPY --from=script /script/target/release/firmowid-script priv/native/firmowid-script

COPY lib lib
COPY accent.json ./accent.json
COPY scripts/accent.exs scripts/accent.exs

ARG SOURCE_COMMIT
# Coolify can start this build seconds after a push, before CI has published the translation
# snapshot of the commit. The script then waits for it, for 5 minutes at most.
# Mix's lock is off for this one process: when it draws the same port twice, Mix before Elixir 1.21
# waits for itself without a time limit (elixir-lang/elixir#15765). Other steps keep the lock,
# because mix deps.compile runs several processes.
RUN test -s priv/gettext/pl/LC_MESSAGES/default.po || MIX_OS_CONCURRENCY_LOCK=0 elixir scripts/accent.exs export --version "$SOURCE_COMMIT" --wait-seconds 300

# Dependencies compile before fetching translations; app compile follows the fetch. Some warnings
# exist only here: code that calls a dev or test dependency compiles cleanly everywhere else.
RUN mix compile --warnings-as-errors

RUN mix localize.setup

# Copy source assets late so JS/CSS changes preserve BEAM compilation layers.
COPY assets assets
RUN mix assets.sentry.deploy

# The built assets with their source maps, as the runtime image serves them minus the maps.
# The Sentry release builds this stage alone (--target sentry-assets) and uploads the maps, so
# they belong to the files this Containerfile produces. It is not an ancestor of the runtime
# image: BuildKit skips it in a build of the default target.
FROM scratch AS sentry-assets
COPY --from=compiled /app/priv/static/assets /

FROM compiled AS builder
# Keep CI-uploaded source maps out of the runtime image after asset digesting.
RUN npm run sentry:sourcemaps:clean --prefix assets

COPY config/runtime.exs config/

COPY rel rel
RUN mix sentry.package_source_code
RUN mix release

FROM ${RUNNER_IMAGE}

# apk add does not upgrade the packages of the base image, and their fixes come out between its
# releases. A cached layer is not upgraded again until this command or the base image changes.
RUN apk upgrade --no-cache && apk add --no-cache \
  openssl \
  ncurses-libs \
  ca-certificates \
  vips \
  curl \
  qpdf \
  libxslt

ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8

WORKDIR "/app"
RUN chown nobody /app

ENV MIX_ENV="prod"

# libvips picks a decoder by a file's content, not its name, and Alpine's build has decoders that
# vix's own did not have, such as OpenEXR, FITS and JPEG 2000. This turns off those that libvips
# marks as not safe for untrusted files, SVG included; JPEG, PNG, WebP, GIF and TIFF stay.
ENV VIPS_BLOCK_UNTRUSTED="1"

COPY --from=builder --chown=nobody:root /app/_build/${MIX_ENV}/rel/firmowid ./

USER nobody

# The health endpoint checks the database, every Oban queue and Gotenberg.
# Coolify reads these options from this file. During a deploy it asks Docker for the health of the
# new container at once and then every --interval, so one ready in seconds still waits for the
# second question.
# In the start period (a start is slow when it runs migrations) Docker probes every
# --start-interval and failed probes do not count; the first probe that passes ends it.
HEALTHCHECK --interval=10s --timeout=10s --retries=3 --start-period=60s --start-interval=2s \
  CMD curl --fail --silent --show-error http://127.0.0.1:4000/health || exit 1

CMD ["/app/bin/server"]
