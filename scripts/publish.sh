#!/usr/bin/env bash
#
# Publishes the store's images and pins the apps to them.
#
# Usage: scripts/publish.sh [image...]   (default: every image under images/)
#
# Before running:
#   1. docker login ghcr.io (a token with write:packages)
#   2. Set what each image's prepare-context.sh asks for, e.g.
#      BITCOIN_BACKPORTS_SRC for the Bitcoin Core 29.6 build. See the
#      README's "Publishing" section.
#   3. Bump images/<image>/VERSION and the app's umbrel-app.yml version for
#      anything that changed, so Umbrel offers the update.
#
# Each image is built for linux/amd64 and linux/arm64, pushed, and every
# docker-compose.yml that uses it is rewritten to the pushed digest. Make the
# packages public on GitHub (Package settings > Change visibility) so Umbrel
# can pull them without logging in, then check the result with
# scripts/check-sensitive.sh and commit.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

if [[ "${#}" -gt 0 ]]
then
  images=("${@}")
else
  mapfile -t images < <(find "${STORE_ROOT}/images" -mindepth 2 -maxdepth 2 -name Dockerfile -printf '%h\n' | xargs --no-run-if-empty -n 1 basename | sort)
fi

for image in "${images[@]}"
do
  "${STORE_ROOT}/scripts/build-image.sh" --publish "${image}"
done

"${STORE_ROOT}/scripts/check-sensitive.sh"
