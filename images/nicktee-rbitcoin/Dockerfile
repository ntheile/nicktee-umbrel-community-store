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

ARG RBITCOIN_VERSION=0.10.2

# github.com/rbitcoin-org/rbitcoin, tag v0.10.2 (commit b4f5fa1e6d2a1824a049a64da9fa002ebb04ee12)
FROM --platform=$TARGETPLATFORM ghcr.io/rbitcoin-org/rbitcoin:0.10.2@sha256:bfad0f290e20dfabf8b6402aeb8412a15bc8e1cbb8f842a2fe4542384662c04c AS release

FROM --platform=$BUILDPLATFORM alpine:3.22@sha256:49340b346798875b5592e5d420241f2f9cfba5f47e62ebb1446a1b34734e898f AS verified
ARG TARGETARCH
COPY --from=release /usr/local/bin/rbitcoin-node /usr/local/bin/rbitcoin-cli /out/
# From SHA256SUMS.linux-musl and SHA256SUMS.linux-musl-aarch64 of the v0.10.2 release
RUN set -eu; \
    case "${TARGETARCH}" in \
      amd64) node=965d6c0f003397b40f8bc63cb62bcf80b55a3aebb044f2954137c5990ca22f5c; \
             cli=fd957302af18d3440bbb37843d1935b8bfb86c7f79303a47072649d8c9e9d8ff ;; \
      arm64) node=1674c13059b3b6a9c77df1afa1a33ed032eeb9cede3e4cba233f5b6d5824bcf7; \
             cli=8d70042b867e747bd623bf9ce4bd316234d17ad059b7d33886a172873764eba2 ;; \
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
