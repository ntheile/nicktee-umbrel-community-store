FROM node:24-bookworm-slim@sha256:115c0283a4266dd3efe6c0cd3841738842d8fd66fb8b4fd2eebbaee2ff7d27b8
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git tini \
    && rm -rf /var/lib/apt/lists/*
RUN set -eu; case "$(dpkg --print-architecture)" in \
    amd64) arch=x64; digest=ea80913cdfb6c823614cac110dc86b32dc7a9fb3369cedacea029ef08414e7a4 ;; \
    arm64) arch=arm64; digest=e7dc5bb8d5fd0059fbca314810fd12e5e42b65f4222514059e6cd1b8c4670015 ;; \
    *) exit 1 ;; esac; \
    curl -fLSs --retry 3 "https://github.com/pingdotgg/t3code/releases/download/v0.1.15/t3-0.1.15-linux-${arch}.tar.gz" -o /tmp/t3.tar.gz; \
    echo "$digest  /tmp/t3.tar.gz" | sha256sum -c -; mkdir /opt/t3; \
    tar -xzf /tmp/t3.tar.gz --strip-components=1 -C /opt/t3; rm /tmp/t3.tar.gz; \
    ln -s /opt/t3/t3 /usr/local/bin/t3; t3 --version
RUN npm install --prefix /opt/pi --ignore-scripts --omit=dev --no-fund --no-audit @earendil-works/pi-coding-agent@1.9.0 && npm cache clean --force
COPY --chmod=755 pi /usr/local/bin/pi
COPY sync-models.mjs /opt/pi/sync-models.mjs
COPY --chmod=755 start /usr/local/bin/start-agent
ENV HOME=/agent T3CODE_HOME=/agent/.t3 PI_CODING_AGENT_DIR=/agent/.pi/agent
USER 1000:1000
WORKDIR /workspace
ENTRYPOINT ["tini","--","start-agent"]
