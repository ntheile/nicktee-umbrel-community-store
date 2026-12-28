# Image for the nicktee-rbitcoin Umbrel app: rbitcoin-node and rbitcoin-cli,
# a small supervisor that runs the node on the network chosen on the app's
# page, and that page.
#
# The binaries are rbitcoin's own release build: static musl executables from
# its reproducible Nix build, published by rbitcoin-org as a multi-arch image
# for every release tag. They are taken from that image, pinned by the digest
# of its multi-arch index, and checked against the SHA256SUMS files attached to
# the same GitHub release. Nothing is compiled here, so linux/amd64 and
# linux/arm64 build without emulation: no RUN executes on the target platform.

ARG RBITCOIN_VERSION=0.10.5

# github.com/rbitcoin-org/rbitcoin, tag v0.10.5 (commit 05e86055e0c25e7a92f8063518d4d3921674998b)
FROM --platform=$TARGETPLATFORM ghcr.io/rbitcoin-org/rbitcoin:0.10.5@sha256:2c6b086ee955523f8577681e591c9833207dfb78a55ca0872d808811c00878e8 AS release

FROM --platform=$BUILDPLATFORM alpine:3.22@sha256:49340b346798875b5592e5d420241f2f9cfba5f47e62ebb1446a1b34734e898f AS verified
ARG TARGETARCH
COPY --from=release /usr/local/bin/rbitcoin-node /usr/local/bin/rbitcoin-cli /out/
# From SHA256SUMS.linux-musl and SHA256SUMS.linux-musl-aarch64 of the v0.10.5 release
RUN set -eu; \
    case "${TARGETARCH}" in \
      amd64) node=561f811c99df411641d5caf33b13609b1605e3d885f015abaf131d5b472e0cd9; \
             cli=74e0fec74ff7871e299a54899ea5935e6c4f75fe525f6990e699b2a6fa893ae1 ;; \
      arm64) node=2cd26f5f05632d597aaaf9a19aa64972ab239d01870cab517dfe95e88e43249e; \
             cli=cbd6ad230798c31257bbcf8dc332ac1d789cd023072f8270ffa233701a970651 ;; \
      *) echo "Unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    printf '%s  /out/rbitcoin-node\n%s  /out/rbitcoin-cli\n' "${node}" "${cli}" | sha256sum -c -

# Python runs the status page; the base's shell runs the supervisor
FROM python:3.13-alpine3.22@sha256:e81548ac35b07a3bd4805f275107592ef458b1e893c0e04d45aedaa19416cca5

ARG RBITCOIN_VERSION
COPY --from=verified --chmod=0755 /out/rbitcoin-node /out/rbitcoin-cli /usr/local/bin/
COPY --chmod=0755 entrypoint.sh /usr/local/bin/rbitcoin-umbrel
COPY ui/ /opt/rbitcoin-ui/
COPY licenses/ /usr/share/licenses/nicktee-rbitcoin/

LABEL org.opencontainers.image.title="rbitcoin for Umbrel (Nicktee community store)" \
      org.opencontainers.image.source="https://github.com/ntheile/nicktee-umbrel-community-store" \
      org.opencontainers.image.version="${RBITCOIN_VERSION}" \
      org.opencontainers.image.licenses="MIT OR Apache-2.0"

USER 1000:1000
WORKDIR /data
VOLUME ["/data"]
STOPSIGNAL SIGTERM

ENTRYPOINT ["/usr/local/bin/rbitcoin-umbrel"]
