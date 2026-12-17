FROM alpine/git@sha256:e4b3f90659bd0bb4f68a3ebbefe976ec5d7b65e9299ec7f11448ecb876b719ec
RUN apk add --no-cache busybox-extras git-daemon
# Every app folder (nicktee-*) and the store manifest; .dockerignore leaves
# out everything else, including app data
COPY . /tmp/context
WORKDIR /catalog
RUN cp -R /tmp/context/umbrel-app-store.yml /tmp/context/nicktee-* . && rm -rf /tmp/context \
    && git init -b main && git add . \
    && git -c user.name=Nicktee -c user.email=store@localhost commit -m "Store snapshot" \
    && git clone --bare . /srv/git/nicktee.git \
    && git --git-dir=/srv/git/nicktee.git config http.receivepack false \
    && touch /srv/git/nicktee.git/git-daemon-export-ok \
    && chown -R 65534:65534 /srv/git
COPY --chmod=755 private-store/git.cgi /srv/www/cgi-bin/git
ENV GIT_PROJECT_ROOT=/srv/git
USER 65534:65534
ENTRYPOINT ["/usr/sbin/httpd", "-f", "-p", "8080", "-h", "/srv/www"]
