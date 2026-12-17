# Pangolin's site connector plus a small settings page. The page is busybox
# httpd with shell CGI scripts, so the image needs nothing beyond the connector
# and the busybox-extras binary from Alpine's signed package.

# Fetches the package for the target platform on the build machine, so no
# emulation is needed. Same Alpine branch as the connector image (3.23).
FROM --platform=$BUILDPLATFORM alpine:3.23@sha256:469c9ea410b9215eaee7976ba6c0639039b444be8e5d638f7abbada189971eb2 AS httpd
ARG TARGETARCH
RUN case "${TARGETARCH}" in \
		amd64) arch=x86_64 ;; \
		arm64) arch=aarch64 ;; \
		*) echo "Unsupported architecture ${TARGETARCH}" >&2; exit 1 ;; \
	esac \
	&& mkdir /pkg /out && cd /pkg \
	&& apk fetch --no-cache --arch "${arch}" --keys-dir "/usr/share/apk/keys/${arch}" busybox-extras \
	&& apk verify --keys-dir "/usr/share/apk/keys/${arch}" busybox-extras-*.apk \
	&& tar -xzf busybox-extras-*.apk -C /out bin/busybox-extras 2> /dev/null \
	&& test -x /out/bin/busybox-extras

FROM fosrl/pangolin-cli:0.24.3@sha256:6d3d7e3ad591c600f2542a48ca4b342efc89ea17aa10fdca8c594c6d80100beb

COPY --from=httpd /out/bin/busybox-extras /bin/busybox-extras
COPY --chmod=0755 run.sh /opt/umbrel/run.sh
COPY --chmod=0644 www/index.html /opt/umbrel/www/index.html
COPY --chmod=0644 nicktee-pangolin-site.svg /opt/umbrel/www/icon.svg
COPY --chmod=0755 www/cgi-bin/save www/cgi-bin/status /opt/umbrel/www/cgi-bin/
COPY licenses/ /usr/share/licenses/nicktee-pangolin-site/

LABEL org.opencontainers.image.title="Pangolin Site for Umbrel (community build)" \
      org.opencontainers.image.source="https://github.com/ntheile/nicktee-umbrel-community-store" \
      org.opencontainers.image.licenses="AGPL-3.0-only AND GPL-2.0-only"
