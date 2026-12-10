FROM alpine/git@sha256:e4b3f90659bd0bb4f68a3ebbefe976ec5d7b65e9299ec7f11448ecb876b719ec
RUN apk add --no-cache busybox-extras git-daemon
WORKDIR /catalog
COPY umbrel-app-store.yml .
COPY nicktee-magnitude-pi/ nicktee-magnitude-pi/
RUN git init -b main && git add . \
    && git -c user.name=Nicktee -c user.email=store@localhost commit -m "Store snapshot" \
    && git clone --bare . /srv/git/nicktee.git \
    && git --git-dir=/srv/git/nicktee.git config http.receivepack false \
    && touch /srv/git/nicktee.git/git-daemon-export-ok \
    && chown -R 65534:65534 /srv/git
COPY --chmod=755 private-store/git.cgi /srv/www/cgi-bin/git
ENV GIT_PROJECT_ROOT=/srv/git
USER 65534:65534
ENTRYPOINT ["/usr/sbin/httpd", "-f", "-p", "8080", "-h", "/srv/www"]
