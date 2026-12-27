#!/usr/bin/env bash
#
# Looks for things that should not be published in the store's files: personal
# paths, private addresses, email addresses, keys and tokens, hard-coded
# passwords, and dev-only image references.
#
# Usage: scripts/check-sensitive.sh [--images]
#   --images  also search this machine's dev builds of the store's images
#             for home-directory paths (slow)
#
# Checks the files git would publish: tracked files and untracked files that
# are not ignored. Exits non-zero when it finds something. Every hit needs a
# look; add a reviewed false positive to ALLOW below, not a broader pattern.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "${STORE_ROOT}"

# Reviewed lines that match a pattern but are fine to publish (extended regex)
ALLOW='umbrel@umbrel\.local|^scripts/lib\.sh:|noreply@anthropic\.com|store@localhost|codex@localhost|you@example\.com|admin@example\.com|scripts/check-sensitive\.sh'
# Pangolin's integrations: the private ranges that are never blocked, and mounts
# and files named after secrets that hold no value
ALLOW+="|integrations\\.js:[0-9]+:.*\\['127\\.0\\.0\\.0/8', '10\\.0\\.0\\.0/8', '172\\.16\\.0\\.0/12', '192\\.168\\.0\\.0/16'"
ALLOW+='|/data/integrations/(middleware-manager|crowdsec)/secrets:/run/secrets:ro$|ADMIN_TOKEN_FILE: /run/secrets/admin_token$'

mapfile -t files < <(git ls-files --cached --others --exclude-standard -- . ':!:*.png' ':!:*.jpg' ':!:*.ico' | sort --unique)
[[ "${#files[@]}" -gt 0 ]] || die "No files to check"

status=0
check() {
  local label="${1}" pattern="${2}" hits
  hits="$(grep --with-filename --line-number --extended-regexp --ignore-case "${pattern}" -- "${files[@]}" 2> /dev/null \
    | grep --invert-match --extended-regexp "${ALLOW}" || true)"
  if [[ -n "${hits}" ]]
  then
    echo "== ${label}"
    echo "${hits}"
    echo
    status=1
  fi
}

check "Home directory paths" '/home/[a-z]|/Users/[A-Za-z]|~/(code|src|Desktop|Documents)'
check "Email addresses" '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}'
check "Private or LAN addresses outside Umbrel's app network" '\b(192\.168|10\.([0-9]|1[0-9]|20|2[2-9]|[3-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])\.|172\.(1[6-9]|2[0-9]|3[01])\.|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.)[0-9]+'
check "Private keys" 'BEGIN [A-Z ]*PRIVATE KEY'
check "Tokens" '\b(ghp|gho|ghs|ghu|github_pat)_[A-Za-z0-9_]{20,}|\bxox[abp]-|\bsk-[A-Za-z0-9]{20,}|\bAKIA[0-9A-Z]{16}\b|tskey-'
check "Hard-coded passwords or secrets" '(password|passwd|secret|token|rpcauth)[A-Za-z_]*["'"'"']?[[:space:]]*[:=][[:space:]]*["'"'"']?[A-Za-z0-9!@#%^&*+/=_-]{8,}'
check "Lightning node public keys" '\b0[23][0-9a-f]{64}\b'
check "Dev-only image references" 'localhost:5000|127\.0\.0\.1:5000|-dev-[0-9a-f]{12}'
check "Personal domains" 'nicktee\.me|nip\.io'

if [[ -n "$(git ls-files --cached --others --exclude-standard -- '*.env' '.env*' '*/.env*')" ]]
then
  echo "== .env files would be published"
  git ls-files --cached --others --exclude-standard -- '*.env' '.env*' '*/.env*'
  status=1
fi

if [[ "${1:-}" == "--images" ]]
then
  while read -r image
  do
    for local_tag in $(docker image ls --format '{{.Repository}}:{{.Tag}}' "${image}" 2> /dev/null)
    do
      # The flattened filesystem, uncompressed, so the search sees every file
      container="$(docker create "${local_tag}" true)"
      if docker export "${container}" | grep --binary-files=text --quiet --extended-regexp '/home/[a-z]+/'
      then
        echo "== ${local_tag} contains a home-directory path"
        status=1
      fi
      docker rm "${container}" > /dev/null
    done
  done < <(find images -mindepth 1 -maxdepth 1 -type d -printf '%f\n')
fi

if [[ "${status}" -eq 0 ]]
then
  echo "No sensitive data found in ${#files[@]} files."
fi
exit "${status}"
