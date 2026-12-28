# Helper image for the Pangolin app: the script that writes Pangolin's and
# Traefik's configuration before each start, the app page, and small servers for
# the optional integrations. It is built on
# Pangolin's own image because the page reads Pangolin's SQLite database with
# the driver that image already carries, and the script needs its openssl.
# Only files are added, so the image builds for every platform Pangolin's does
# without emulation.
FROM fosrl/pangolin:1.29.0@sha256:2fab62ff84532d3fbab30e0842225eff35abdd70eb274c13e8648fc9d8674640

COPY --chmod=0755 init.sh /opt/umbrel/init.sh
COPY --chmod=0644 integrations.js docker-gate.js waf-ok.js rotate-log.js /opt/umbrel/
COPY --chmod=0644 page/server.js page/index.html /opt/umbrel/page/
COPY --chmod=0644 nicktee-pangolin.svg /opt/umbrel/page/icon.svg
COPY licenses/ /usr/share/licenses/nicktee-pangolin-helper/

LABEL org.opencontainers.image.title="Pangolin helper for Umbrel (community build)" \
      org.opencontainers.image.source="https://github.com/ntheile/nicktee-umbrel-community-store" \
      org.opencontainers.image.licenses="AGPL-3.0-only"
