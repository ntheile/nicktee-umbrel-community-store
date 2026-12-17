#!/usr/bin/env bash
#
# Adds the app's icon to the build context so the status page can show it.
# Usage: prepare-context.sh <context dir>

set -euo pipefail

context="${1:?Usage: ${0} <context dir>}"
store_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

cp "${store_root}/icons/nicktee-rbitcoin.svg" "${context}/ui/icon.svg"
