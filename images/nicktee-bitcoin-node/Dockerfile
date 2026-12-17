# syntax=docker/dockerfile:1
#
# Umbrel's Bitcoin Node app (github.com/getumbrel/umbrel-bitcoin) v1.5.0 with
# Bitcoin Core 29.6 added to its version picker.
#
# 29.6 is not an official Bitcoin Core release. It is Bitcoin Core 29.5 with bug
# and security fixes backported from later releases (commit
# 43da5ba09ecdbbf2b97f7d0a6f898db189bf8c39). The app change is one commit on
# the v1.5.0 tag (72f6957127ddd275399b36e895d942e86a29e670) that lists v29.6
# as a version to choose from. prepare-context.sh adds both sources.
#
# The image is Umbrel's published v1.5.0 image with two things on top:
#   - /opt/bitcoind/v29.6, built from source below
#   - the backend and UI, rebuilt from the commit above (only the version list
#     differs from v1.5.0)
# Every Bitcoin Core version Umbrel ships stays exactly as in its image, and a
# device that also runs the official Bitcoin Node app shares those layers.
# Nothing runs on the target architecture, so arm64 builds need no emulation.
#
# bitcoind is built with Bitcoin Core's depends system. Every library it uses
# (Boost headers, libevent, ZeroMQ, SQLite, Berkeley DB) is built from source
# with the checksums depends pins, and linked statically. glibc and libstdc++
# come from Debian bookworm, the base of Umbrel's image. This is not a
# reproducible (Guix) build like upstream releases.

# --- bitcoind build stage: keep identical in both images -------------------
# images/nicktee-bitcoin-core-backports/Dockerfile and
# images/nicktee-bitcoin-node/Dockerfile share this stage word for word, so a
# build of one reuses the other's cached bitcoind. The node image's
# prepare-context.sh refuses to build if they differ.
FROM --platform=$BUILDPLATFORM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e AS bitcoind
ARG BUILDARCH
ARG TARGETARCH
# Parallel compile jobs. Each needs up to about 1 GB of memory, and a
# two-platform publish runs two builds at once.
ARG JOBS=2
RUN set -eu; \
    case "${TARGETARCH}" in \
      amd64) cross="g++-x86-64-linux-gnu" ;; \
      arm64) cross="g++-aarch64-linux-gnu" ;; \
      *) echo "Unsupported architecture ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    if [ "${TARGETARCH}" = "${BUILDARCH}" ]; then cross=""; fi; \
    apt-get update; \
    apt-get install --yes --no-install-recommends \
        automake bison bzip2 ca-certificates cmake curl g++ libtool make patch pkgconf python3 xz-utils ${cross}; \
    rm -rf /var/lib/apt/lists/*
WORKDIR /src
# A bind mount, so the source archive is never stored in a layer
RUN --mount=type=bind,source=bitcoin-src.tar.gz,target=/tmp/bitcoin-src.tar.gz \
    tar --extract --gzip --file /tmp/bitcoin-src.tar.gz --directory /src
# No GUI, QR codes, USDT tracing or multiprocess. The wallet (with legacy
# Berkeley DB wallets, like upstream 29.x releases) and ZeroMQ stay on: apps on
# Umbrel use both.
RUN --mount=type=cache,target=/src/depends/sources,sharing=locked \
    set -eu; \
    case "${TARGETARCH}" in amd64) host=x86_64-linux-gnu ;; arm64) host=aarch64-linux-gnu ;; esac; \
    make -C depends -j"${JOBS}" HOST="${host}" NO_QT=1 NO_QR=1 NO_USDT=1; \
    cmake -B build --toolchain "depends/${host}/toolchain.cmake" \
        -DBUILD_TESTS=OFF -DBUILD_BENCH=OFF -DBUILD_FUZZ_BINARY=OFF \
        -DBUILD_UTIL=OFF -DBUILD_TX=OFF -DBUILD_WALLET_TOOL=OFF -DBUILD_GUI=OFF \
        -DWITH_ZMQ=ON -DENABLE_WALLET=ON -DWITH_BDB=ON; \
    cmake --build build --target bitcoind bitcoin-cli --parallel "${JOBS}"; \
    mkdir /out; \
    "${host}-strip" --output-file /out/bitcoind build/bin/bitcoind; \
    "${host}-strip" --output-file /out/bitcoin-cli build/bin/bitcoin-cli; \
    if [ "${TARGETARCH}" = "${BUILDARCH}" ]; then /out/bitcoind -version | grep --quiet "version v29.6.0$"; fi
# --- end of the bitcoind build stage ----------------------------------------

# The new version laid out like the others in Umbrel's image. /opt/bitcoind
# itself stays owned by 1000:1000, so the app can still switch versions.
FROM --platform=$BUILDPLATFORM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e AS bitcoind-opt
COPY --from=bitcoind /out/bitcoin-cli /opt/bitcoind/v29.6/
COPY --from=bitcoind /out/bitcoind /opt/bitcoind/v29.6/bitcoind.bin
COPY bitcoind-29.6.sh /opt/bitcoind/v29.6/bitcoind
RUN chmod 0755 /opt/bitcoind/v29.6/bitcoind /opt/bitcoind/v29.6/bitcoind.bin /opt/bitcoind/v29.6/bitcoin-cli && \
    chown 1000:1000 /opt/bitcoind && \
    find /opt -exec touch --no-dereference --date=@0 {} +

# License texts: Bitcoin Core's from the source archive, Umbrel's from the
# umbrel-bitcoin source
FROM --platform=$BUILDPLATFORM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e AS licenses
COPY licenses/ /out/
COPY umbrel-bitcoin/LICENSE.md /out/LICENSE-umbrel-bitcoin.md
RUN --mount=type=bind,source=bitcoin-src.tar.gz,target=/tmp/bitcoin-src.tar.gz \
    tar --extract --gzip --file /tmp/bitcoin-src.tar.gz --directory /out COPYING

# The backend and UI, built the way umbrel-bitcoin's Dockerfile builds them.
# Their output is JavaScript, so this runs on the build machine.
FROM --platform=$BUILDPLATFORM node:24.22.1-slim@sha256:55fb5f5a527ea2c5c4a95f963e48ef90aa38c7b346054fdc8ee9957a2b55d205 AS app-builder
WORKDIR /repo
COPY umbrel-bitcoin/package*.json ./
COPY umbrel-bitcoin/apps/backend/package*.json apps/backend/
COPY umbrel-bitcoin/apps/ui/package*.json apps/ui/
RUN npm ci --workspaces --include-workspace-root --install-strategy=hoisted
ENV PATH="/repo/node_modules/.bin:$PATH"
COPY umbrel-bitcoin/ ./
RUN tsc -b libs/shared-types libs/settings apps/backend && \
    npm run --workspace apps/ui build

FROM ghcr.io/getumbrel/umbrel-bitcoin:v1.5.0@sha256:2bf5f6c1612abcbd050bef98f839ee3489f589bb46fbb50fd5f0340d9cc1bd3c

COPY --link --from=bitcoind-opt /opt /opt
# Over the same paths in Umbrel's image. The UI's old hashed asset files stay
# behind, unused: removing them would need a step that runs on the target.
COPY --link --from=app-builder /repo/apps/backend/dist /app/dist
COPY --link --from=app-builder /repo/apps/ui/dist /app/dist/public
COPY --link --from=app-builder /repo/libs/settings/dist /app/libs/settings/dist
COPY --link --from=app-builder /repo/libs/shared-types/dist /app/libs/shared-types/dist
COPY --link --from=licenses /out/ /usr/share/licenses/nicktee-bitcoin-node/

LABEL org.opencontainers.image.title="Umbrel Bitcoin Node 1.5.0 with Bitcoin Core 29.6 (community build, not an official release)" \
      org.opencontainers.image.version="1.5.0-core29.6" \
      org.opencontainers.image.revision="72f6957127ddd275399b36e895d942e86a29e670" \
      org.opencontainers.image.source="https://github.com/ntheile/nicktee-umbrel-community-store" \
      org.opencontainers.image.licenses="PolyForm-Noncommercial-1.0.0 AND MIT"
