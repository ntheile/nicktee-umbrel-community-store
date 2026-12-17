#!/usr/bin/env bash
#
# Adds the Bitcoin Core 29.6 source and the app icon to the build context.
#
# Usage: prepare-context.sh <context dir>
#
# Environment:
#   BITCOIN_BACKPORTS_SRC  A git checkout of Bitcoin Core that contains
#                          BITCOIN_COMMIT below (the 29.x-backports branch).
#                          Required. The branch is not public, so there is no
#                          URL to fetch it from inside the Dockerfile.
#
# Only the pinned commit goes into the image, through `git archive`: the
# checkout's working tree, other branches and uncommitted changes are never
# read. The archive is used by the build stage only and is not part of the
# published image.
#
# images/nicktee-bitcoin-node/prepare-context.sh runs this too, so both images
# build bitcoind from the same archive.

set -euo pipefail

# Bitcoin Core 29.6: 29.5 with fixes backported from later releases
BITCOIN_COMMIT="43da5ba09ecdbbf2b97f7d0a6f898db189bf8c39"

context="${1:?Usage: ${0} <context dir>}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
store_root="$(cd "${here}/../.." && pwd)"

if [[ -z "${BITCOIN_BACKPORTS_SRC:-}" ]]
then
  echo "Set BITCOIN_BACKPORTS_SRC to a git checkout of Bitcoin Core that contains commit ${BITCOIN_COMMIT} (branch 29.x-backports)." >&2
  exit 1
fi
if ! git -C "${BITCOIN_BACKPORTS_SRC}" cat-file -e "${BITCOIN_COMMIT}^{commit}" 2> /dev/null
then
  echo "${BITCOIN_BACKPORTS_SRC} is not a git checkout that contains commit ${BITCOIN_COMMIT}." >&2
  exit 1
fi

# gzip -n leaves out the file name and time, so the same commit always gives
# the same archive and the build cache is shared between the two images
git -C "${BITCOIN_BACKPORTS_SRC}" archive --format=tar "${BITCOIN_COMMIT}" | gzip -n > "${context}/bitcoin-src.tar.gz"

if [[ -d "${context}/ui" ]]
then
  cp "${store_root}/icons/nicktee-bitcoin-core-backports.svg" "${context}/ui/icon.svg"
fi
