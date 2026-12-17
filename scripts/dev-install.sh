#!/usr/bin/env bash
#
# Installs one of the store's apps on the local umbrel-dev instance, with its
# images built on this machine instead of pulled from the registry.
#
# Usage: scripts/dev-install.sh <app id> [umbrel-dev-local sideload options]
#   e.g. scripts/dev-install.sh nicktee-rbitcoin
#        scripts/dev-install.sh nicktee-rbitcoin --update
#        scripts/dev-install.sh nicktee-spaces --alternatives '{"bitcoin":"nicktee-rbitcoin"}'
#
# The app folder is copied to .dev/apps/<app id> and every image this store
# publishes is replaced there by a dev build of the same Dockerfile. Images from
# other publishers are used as they are.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

app="${1:-}"
[[ -n "${app}" && -f "${STORE_ROOT}/${app}/umbrel-app.yml" ]] || die "Usage: ${0} <app id> [sideload options]"
shift

command -v umbrel-dev-local > /dev/null || die "umbrel-dev-local is not on PATH"

out="${STORE_ROOT}/.dev/apps/${app}"
rm -rf "${out}"
mkdir -p "$(dirname "${out}")"
cp --recursive "${STORE_ROOT}/${app}" "${out}"

mapfile -t files < <(find "${out}" -type f \( -name '*.yml' -o -name '*.yaml' -o -name '*.sh' -o -name '*.template' \))
while read -r image
do
  [[ -n "${image}" ]] || continue
  ref="$("${STORE_ROOT}/scripts/build-image.sh" --dev "${image}")"
  replace_image_ref "${image}" "${ref}" "${files[@]}"
  echo "${image} -> ${ref}"
done < <(image_refs "${files[@]}")

umbrel-dev-local sideload "${out}" "${@}"
