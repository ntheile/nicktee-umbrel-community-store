# syntax=docker/dockerfile:1
#
# Spaces for Umbrel: spaced and space-cli (the Spaces daemon and wallet CLI),
# subs and subs-prover (the Spaces operator tools that issue subdomains), and
# the registrar dashboard.
#
# Everything is built from source at pinned upstream commits. The Rust stages
# run on the build machine's own platform and cross-compile for the target, so
# an arm64 image doesn't need emulation.

ARG RUST_IMAGE=rust:1.96.1-trixie@sha256:1f0dbad1df66647807e6952d1db85d0b2bda7606cb2139d82517e4f009967376
ARG RUNTIME_IMAGE=debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0

# https://github.com/spacesprotocol/spaces, main at the v0.5.0 release
ARG SPACES_REPO=https://github.com/spacesprotocol/spaces.git
ARG SPACES_COMMIT=7aed5ccf2c12390702205343fe2822fe05830229
# https://github.com/spacesprotocol/subs, main after "spaces-bumps" (#18)
ARG SUBS_REPO=https://github.com/spacesprotocol/subs.git
ARG SUBS_COMMIT=4dcc9237af3a807497d4b1532729842ee5dcdb68

FROM --platform=$BUILDPLATFORM ${RUST_IMAGE} AS toolchain
ARG TARGETARCH
# risc0's proving crates need a lot of memory per compile job. Raise this on a
# build machine with memory to spare.
ARG CARGO_BUILD_JOBS=2
ENV CARGO_BUILD_JOBS=${CARGO_BUILD_JOBS}
# The Rust image's own toolchain, whatever the sources' rust-toolchain.toml
# asks for, so the build doesn't download an unpinned "stable"
ENV RUSTUP_TOOLCHAIN=1.96.1 \
    CARGO_NET_GIT_FETCH_WITH_CLI=true
RUN set -eux; \
    case "${TARGETARCH}" in \
      amd64) triple=x86_64-unknown-linux-gnu; gnu=x86-64-linux-gnu; libc=amd64 ;; \
      arm64) triple=aarch64-unknown-linux-gnu; gnu=aarch64-linux-gnu; libc=arm64 ;; \
      *) echo "Unsupported architecture ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    apt-get update; \
    apt-get install --yes --no-install-recommends clang libclang-dev cmake; \
    if [ "$(dpkg --print-architecture)" != "${libc}" ]; then \
      apt-get install --yes --no-install-recommends "gcc-${gnu}" "g++-${gnu}" "libc6-dev-${libc}-cross"; \
      cross="$(echo "${triple}" | tr 'a-z-' 'A-Z_')"; \
      { \
        echo "export CARGO_TARGET_${cross}_LINKER=${gnu}-gcc"; \
        echo "export CC_$(echo "${triple}" | tr - _)=${gnu}-gcc"; \
        echo "export CXX_$(echo "${triple}" | tr - _)=${gnu}-g++"; \
        echo "export AR_$(echo "${triple}" | tr - _)=${gnu}-ar"; \
      } > /etc/cross.env; \
    else \
      : > /etc/cross.env; \
    fi; \
    echo "${triple}" > /etc/target-triple; \
    rustup target add "${triple}"; \
    rm -rf /var/lib/apt/lists/*

FROM toolchain AS spaces
ARG SPACES_REPO
ARG SPACES_COMMIT
WORKDIR /src/spaces
RUN set -eux; \
    git init --quiet .; \
    git fetch --quiet --depth 1 "${SPACES_REPO}" "${SPACES_COMMIT}"; \
    git checkout --quiet FETCH_HEAD; \
    test "$(git rev-parse HEAD)" = "${SPACES_COMMIT}"
RUN --mount=type=cache,id=nicktee-spaces-cargo-registry,target=/usr/local/cargo/registry \
    --mount=type=cache,id=nicktee-spaces-cargo-git,target=/usr/local/cargo/git \
    --mount=type=cache,id=nicktee-spaces-target-spaces,target=/src/spaces/target \
    set -eux; \
    . /etc/cross.env; \
    triple="$(cat /etc/target-triple)"; \
    cargo build --release --locked --target "${triple}" --package spaces_client --bin spaced --bin space-cli; \
    mkdir -p /out; \
    cp "target/${triple}/release/spaced" "target/${triple}/release/space-cli" /out/

FROM toolchain AS subs
ARG SUBS_REPO
ARG SUBS_COMMIT
WORKDIR /src/subs
RUN set -eux; \
    git init --quiet .; \
    git fetch --quiet --depth 1 "${SUBS_REPO}" "${SUBS_COMMIT}"; \
    git checkout --quiet FETCH_HEAD; \
    test "$(git rev-parse HEAD)" = "${SUBS_COMMIT}"
# risc0-circuit-recursion's build script downloads this file from an S3 bucket
# that no longer serves it (403). The same file, pinned by the crate's own
# SHA-256, is in risc0's repository (Git LFS) at the matching release.
ADD --checksum=sha256:744b999f0a35b3c86753311c7efb2a0054be21727095cf105af6ee7d3f4d8849 \
    https://media.githubusercontent.com/media/risc0/risc0/v3.0.5/risc0/circuit/recursion/src/recursion_zkr.zip \
    /src/risc0/recursion_zkr.zip
ENV RECURSION_SRC_PATH=/src/risc0/recursion_zkr.zip
# subs signs transactions with a spaced wallet and has no authentication, and
# it and its prover listen on every interface. Inside the app that would let
# any other app on the Umbrel use the wallet. Both are built to listen on the
# container's loopback only, so only the dashboard beside them can reach them.
# The build stops if the line has changed upstream.
RUN set -eux; \
    for file in subs/src/main.rs prover/src/server.rs; do \
      grep --quiet 'SocketAddr::from((\[0, 0, 0, 0\], port))' "${file}"; \
      sed --in-place 's/SocketAddr::from((\[0, 0, 0, 0\], port))/SocketAddr::from(([127, 0, 0, 1], port))/' "${file}"; \
      grep --quiet 'SocketAddr::from((\[127, 0, 0, 1\], port))' "${file}"; \
      ! grep --quiet '0, 0, 0, 0' "${file}"; \
    done
# The spaced build is mounted only to make this one wait for it: the two
# Rust builds running side by side need more memory than small build machines
# have.
RUN --mount=type=bind,from=spaces,source=/out,target=/tmp/spaces-built \
    --mount=type=cache,id=nicktee-spaces-cargo-registry,target=/usr/local/cargo/registry \
    --mount=type=cache,id=nicktee-spaces-cargo-git,target=/usr/local/cargo/git \
    --mount=type=cache,id=nicktee-spaces-target-subs,target=/src/subs/target \
    set -eux; \
    . /etc/cross.env; \
    triple="$(cat /etc/target-triple)"; \
    cargo build --release --locked --target "${triple}" --package subs --package subs-prover; \
    mkdir -p /out; \
    cp "target/${triple}/release/subs" "target/${triple}/release/subs-prover" /out/

FROM ${RUNTIME_IMAGE}
ARG SPACES_COMMIT
ARG SUBS_COMMIT

# Python runs the start-up checks and the dashboard. Nothing else needs a package.
RUN set -eux; \
    apt-get update; \
    apt-get install --yes --no-install-recommends python3; \
    rm -rf /var/lib/apt/lists/*

COPY --from=spaces /out/ /usr/local/bin/
COPY --from=subs /out/ /usr/local/bin/
COPY --chmod=0755 start-spaced.py /usr/local/bin/start-spaced
COPY dashboard /opt/spaces-dashboard
COPY licenses/ /usr/share/licenses/nicktee-spaces/
COPY --from=spaces /src/spaces/LICENSE /usr/share/licenses/nicktee-spaces/LICENSE-spaces
COPY --from=subs /src/subs/LICENSE /usr/share/licenses/nicktee-spaces/LICENSE-subs

LABEL org.opencontainers.image.title="Spaces for Umbrel (community build)" \
      org.opencontainers.image.source="https://github.com/ntheile/nicktee-umbrel-community-store" \
      org.opencontainers.image.description="spaced ${SPACES_COMMIT}, subs ${SUBS_COMMIT}" \
      org.opencontainers.image.licenses="MIT AND Apache-2.0"

USER 1000:1000
WORKDIR /data
STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/local/bin/start-spaced"]
