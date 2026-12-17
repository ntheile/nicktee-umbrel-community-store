#!/usr/bin/env bash
#
# Adds the sources of the Bitcoin Node image to the build context:
#
#   bitcoin-src.tar.gz  Bitcoin Core 29.6, from
#                       images/nicktee-bitcoin-core-backports/prepare-context.sh
#   umbrel-bitcoin/     Umbrel's Bitcoin Node app (github.com/getumbrel/umbrel-bitcoin)
#                       at v1.5.0 plus one commit that lists v29.6 as a
#                       Bitcoin Core version to choose from
#
# Usage: prepare-context.sh <context dir>
#
# Environment (both required, neither branch is public):
#   BITCOIN_BACKPORTS_SRC  A git checkout of Bitcoin Core that contains the
#                          29.x-backports commit pinned in
#                          images/nicktee-bitcoin-core-backports/prepare-context.sh
#   UMBREL_BITCOIN_SRC     A git checkout of umbrel-bitcoin that contains
#                          UMBREL_BITCOIN_COMMIT below (branch bitcoin-core-29.6)
#
# Only the pinned commits are used, through `git archive`; working trees and
# uncommitted changes are never read.

set -euo pipefail

# v1.5.0 (b97cc00f5c79a3fff603da40f81772834566dd86) plus "Add Bitcoin Core v29.6"
UMBREL_BITCOIN_COMMIT="72f6957127ddd275399b36e895d942e86a29e670"

context="${1:?Usage: ${0} <context dir>}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
backports="${here}/../nicktee-bitcoin-core-backports"

# The bitcoind build stage is the same in both Dockerfiles, so one build serves
# both images from the cache. Refuse to build if they have drifted apart.
shared_stage() {
  sed --quiet '/^# --- bitcoind build stage/,/^# --- end of the bitcoind build stage/p' "${1}"
}
if [[ -z "$(shared_stage "${here}/Dockerfile")" ]] || ! diff <(shared_stage "${here}/Dockerfile") <(shared_stage "${backports}/Dockerfile") > /dev/null
then
  echo "The bitcoind build stage differs between images/nicktee-bitcoin-node/Dockerfile and images/nicktee-bitcoin-core-backports/Dockerfile. Keep them identical." >&2
  exit 1
fi

if [[ -z "${UMBREL_BITCOIN_SRC:-}" ]]
then
  echo "Set UMBREL_BITCOIN_SRC to a git checkout of umbrel-bitcoin that contains commit ${UMBREL_BITCOIN_COMMIT} (branch bitcoin-core-29.6)." >&2
  exit 1
fi
if ! git -C "${UMBREL_BITCOIN_SRC}" cat-file -e "${UMBREL_BITCOIN_COMMIT}^{commit}" 2> /dev/null
then
  echo "${UMBREL_BITCOIN_SRC} is not a git checkout that contains commit ${UMBREL_BITCOIN_COMMIT}." >&2
  exit 1
fi

"${backports}/prepare-context.sh" "${context}"

mkdir "${context}/umbrel-bitcoin"
git -C "${UMBREL_BITCOIN_SRC}" archive --format=tar "${UMBREL_BITCOIN_COMMIT}" | tar --extract --directory "${context}/umbrel-bitcoin"
