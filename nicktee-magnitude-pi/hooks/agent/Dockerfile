FROM node:24-bookworm-slim@sha256:57701ab7c5e907b8a28c043c4ae5dad66156fc2016bc05602f07d688cf2c0202
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git tini \
    && rm -rf /var/lib/apt/lists/*
RUN set -eu; case "$(dpkg --print-architecture)" in \
    amd64) arch=x64; digest=f0e117ca1fd9319a6161db432f99db7f51ef26d59e1efdb5dd3001eab97f75b2 ;; \
    arm64) arch=arm64; digest=2ca70437fa3e5ab01db0c9f97a8d4a8e9cd5f774815522816536f1ba6ed09bb5 ;; \
    *) exit 1 ;; esac; \
    curl -fLSs --retry 3 "https://github.com/pingdotgg/t3code/releases/download/v0.1.18/t3-0.1.18-linux-${arch}.tar.gz" -o /tmp/t3.tar.gz; \
    echo "$digest  /tmp/t3.tar.gz" | sha256sum -c -; mkdir /opt/t3; \
    tar -xzf /tmp/t3.tar.gz --strip-components=1 -C /opt/t3; rm /tmp/t3.tar.gz; \
    ln -s /opt/t3/t3 /usr/local/bin/t3; t3 --version
RUN npm install --prefix /opt/pi --ignore-scripts --omit=dev --no-fund --no-audit @earendil-works/pi-coding-agent@1.12.0 && npm cache clean --force
COPY --chmod=755 pi /usr/local/bin/pi
COPY sync-models.mjs /opt/pi/sync-models.mjs
COPY --chmod=755 start /usr/local/bin/start-agent
ENV HOME=/agent T3CODE_HOME=/agent/.t3 PI_CODING_AGENT_DIR=/agent/.pi/agent
USER 1000:1000
WORKDIR /workspace
ENTRYPOINT ["tini","--","start-agent"]
