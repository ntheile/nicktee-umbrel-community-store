#!/usr/bin/env bash
#
# Releases the store: publishes its images, pins the apps to them, and pushes
# the catalog to GitHub so Umbrel offers the new versions.
#
# Usage: scripts/release.sh
#
# Steps, each skipped when there is nothing to do, so the script can be run
# again after it stops:
#   1. Checks that the working tree holds no uncommitted work and that the
#      branch is ahead of the store's main branch on GitHub.
#   2. Logs in to GHCR with GHCR_TOKEN_FILE, if set.
#   3. Builds and pushes every image whose apps are not yet pinned to its
#      current VERSION (scripts/build-image.sh --publish), then runs
#      scripts/check-sensitive.sh.
#   4. Commits the pinned compose files.
#   5. Checks that every image can be pulled without logging in. GitHub makes
#      new packages private and has no API to change that, so the script stops
#      here and lists the settings pages until each package is public.
#   6. Pushes the branch to the store's main branch (fast-forward only).
#
# Environment:
#   GHCR_TOKEN_FILE        Optional. A file holding a GitHub token with the
#                          write:packages scope. Without it the existing
#                          `docker login ghcr.io` is used.
#   BITCOIN_BACKPORTS_SRC, UMBREL_BITCOIN_SRC
#                          Needed to build the Bitcoin Core 29.6 images; see
#                          their prepare-context.sh.
#   STORE_REPO             Where to push (default the store's GitHub repository)
#   STORE_BRANCH           Branch to push to (default main)

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "${STORE_ROOT}"

STORE_REPO="${STORE_REPO:-https://github.com/ntheile/nicktee-umbrel-community-store.git}"
STORE_BRANCH="${STORE_BRANCH:-main}"
owner="${PUBLISH_REGISTRY#ghcr.io/}"

step() {
  echo
  echo "== ${*}"
}

# published <image>: whether every compose file that uses the image is pinned
# to its current VERSION by digest
published() {
  local image="${1}" version files
  version="$(image_version "${image}")"
  mapfile -t files < <(grep --files-with-matches --fixed-strings "${PUBLISH_REGISTRY}/${image}:" ./*/docker-compose.yml || true)
  [[ "${#files[@]}" -gt 0 ]] || return 1
  ! grep --no-filename --only-matching --extended-regexp "${PUBLISH_REGISTRY//./\\.}/${image//./\\.}:[^\"'[:space:]]+" "${files[@]}" \
    | grep --quiet --invert-match --extended-regexp ":${version//./\\.}@sha256:[0-9a-f]{64}$"
}

# public <image>: whether the pinned digest can be pulled without logging in
public() {
  local image="${1}" ref digest token code
  ref="$(grep --no-filename --only-matching --extended-regexp "${PUBLISH_REGISTRY//./\\.}/${image//./\\.}:[^\"'[:space:]]+@sha256:[0-9a-f]{64}" ./*/docker-compose.yml | head --lines 1)"
  digest="${ref##*@}"
  token="$(curl --silent "https://ghcr.io/token?scope=repository:${owner}/${image}:pull" \
    | sed --quiet --regexp-extended 's/.*"token":"([^"]+)".*/\1/p')"
  [[ -n "${token}" ]] || return 1
  code="$(curl --silent --output /dev/null --write-out '%{http_code}' \
    --header "Authorization: Bearer ${token}" \
    --header 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
    "https://ghcr.io/v2/${owner}/${image}/manifests/${digest}")"
  [[ "${code}" == "200" ]]
}

mapfile -t images < <(find images -mindepth 2 -maxdepth 2 -name Dockerfile -printf '%h\n' | xargs --no-run-if-empty -n 1 basename | sort)

step "Checking the working tree"
# Pinned compose files left by an earlier run that stopped are fine; anything
# else would end up in the release commit or be left out of it.
unexpected="$(git status --porcelain | grep --invert-match --extended-regexp '^ M [^/]+/docker-compose\.yml$' || true)"
[[ -z "${unexpected}" ]] || die "Commit or remove these changes first:
${unexpected}"
git fetch --quiet "${STORE_REPO}" "${STORE_BRANCH}"
git merge-base --is-ancestor FETCH_HEAD HEAD \
  || die "${STORE_REPO} ${STORE_BRANCH} has commits this branch doesn't. Rebase onto it first."
echo "Clean, and ahead of ${STORE_BRANCH} on GitHub by $(git rev-list --count FETCH_HEAD..HEAD) commits."

if [[ -n "${GHCR_TOKEN_FILE:-}" ]]
then
  step "Logging in to ghcr.io as ${owner}"
  # The login goes into a Docker config of this run's own, removed when it
  # ends, so it doesn't depend on the machine's credential store (Docker
  # Desktop on Linux needs an initialised `pass`) and the token isn't kept.
  docker_host="$(docker context inspect --format '{{.Endpoints.docker.Host}}')"
  docker_config="$(mktemp --directory)"
  trap 'rm -rf "${docker_config}"' EXIT
  echo '{}' > "${docker_config}/config.json"
  export DOCKER_CONFIG="${docker_config}" DOCKER_HOST="${docker_host}"
  docker login ghcr.io --username "${owner}" --password-stdin < "${GHCR_TOKEN_FILE}"
fi

step "Publishing images"
for image in "${images[@]}"
do
  if published "${image}"
  then
    echo "${image} $(image_version "${image}") is already published and pinned."
  else
    "${STORE_ROOT}/scripts/build-image.sh" --publish "${image}"
  fi
done
"${STORE_ROOT}/scripts/check-sensitive.sh"

if ! git diff --quiet -- ./*/docker-compose.yml
then
  step "Committing the pinned images"
  if [[ -z "$(git config user.email || true)" ]]
  then
    # GitHub's no-reply address, so no personal email goes into the history
    IFS=$'\t' read -r gh_id gh_login gh_name < <(gh api user --jq '[.id, .login, (.name // .login)] | @tsv')
    export GIT_AUTHOR_NAME="${gh_name}" GIT_COMMITTER_NAME="${gh_name}"
    export GIT_AUTHOR_EMAIL="${gh_id}+${gh_login}@users.noreply.github.com" GIT_COMMITTER_EMAIL="${gh_id}+${gh_login}@users.noreply.github.com"
  fi
  git add -- ./*/docker-compose.yml
  git commit --quiet --message "Pin the store's images to their published digests"
  git log -1 --format='%h %s'
fi

step "Checking that every image is public"
private=()
for image in "${images[@]}"
do
  if public "${image}"
  then
    echo "${image}: public"
  else
    private+=("${image}")
  fi
done
if [[ "${#private[@]}" -gt 0 ]]
then
  echo
  echo "Umbrel can't pull these packages yet. Open each page, choose Change visibility, Public, then run this script again:"
  for image in "${private[@]}"
  do
    echo "  https://github.com/users/${owner}/packages/container/${image}/settings"
  done
  exit 3
fi

step "Pushing to ${STORE_REPO} ${STORE_BRANCH}"
git push "${STORE_REPO}" "HEAD:refs/heads/${STORE_BRANCH}"
echo
echo "Released. Umbrel picks up the new catalog from ${STORE_REPO%.git} on its next store refresh."
