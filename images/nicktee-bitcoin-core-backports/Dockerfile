# syntax=docker/dockerfile:1
#
# Bitcoin Core 29.6 for Umbrel: bitcoind, bitcoin-cli, a small supervisor that
# starts the node on the network chosen on the status page, and that page.
#
# 29.6 is not an official Bitcoin Core release. It is Bitcoin Core 29.5 with bug
# and security fixes backported from later releases (commit
# 43da5ba09ecdbbf2b97f7d0a6f898db189bf8c39). prepare-context.sh adds the source
# as bitcoin-src.tar.gz.
#
# bitcoind is built with Bitcoin Core's depends system. Every library it uses
# (Boost headers, libevent, ZeroMQ, SQLite, Berkeley DB) is built from source
# with the checksums depends pins, and linked statically. glibc and libstdc++
# come from Debian bookworm, the base of the final image. Other architectures
# are cross-compiled on the build machine, so no emulation is needed. This is
# not a reproducible (Guix) build like upstream releases.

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

# A home directory whose ~/.bitcoin is the node's data directory, so
# `bitcoin-cli -regtest getblockchaininfo` in the container finds the node
FROM --platform=$BUILDPLATFORM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e AS home
RUN mkdir -p /out/bitcoin && ln -s /data/bitcoin /out/bitcoin/.bitcoin

# Bitcoin Core's license, from the same source archive
FROM --platform=$BUILDPLATFORM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e AS licenses
COPY licenses/ /out/
RUN --mount=type=bind,source=bitcoin-src.tar.gz,target=/tmp/bitcoin-src.tar.gz \
    tar --extract --gzip --file /tmp/bitcoin-src.tar.gz --directory /out COPYING

FROM python:3.13-slim-bookworm@sha256:f0fa218d5b06f9b9235024fa061cde2cb141f726de52134471053d2d9b5324a3

COPY --link --chmod=0755 --from=bitcoind /out/bitcoind /out/bitcoin-cli /usr/local/bin/
COPY --link --chmod=0755 entrypoint.py /usr/local/bin/bitcoind-umbrel
COPY --link ui /opt/bitcoin-ui
COPY --link --from=home /out/ /var/lib/
COPY --link --from=licenses /out/ /usr/share/licenses/nicktee-bitcoin-core-backports/
ENV HOME=/var/lib/bitcoin

LABEL org.opencontainers.image.title="Bitcoin Core 29.6 for Umbrel (community build, not an official release)" \
      org.opencontainers.image.version="29.6.0" \
      org.opencontainers.image.revision="43da5ba09ecdbbf2b97f7d0a6f898db189bf8c39" \
      org.opencontainers.image.source="https://github.com/ntheile/nicktee-umbrel-community-store" \
      org.opencontainers.image.licenses="MIT"

USER 1000:1000
WORKDIR /data
# bitcoind flushes its databases on SIGTERM; the supervisor passes it on
STOPSIGNAL SIGTERM
ENTRYPOINT ["python3", "/usr/local/bin/bitcoind-umbrel"]
