#!/usr/bin/env bash
#
# Builds one of the store's images.
#
# Usage:
#   scripts/build-image.sh --dev <image>
#       Builds for this machine's architecture and hands the image to the
#       umbrel-dev instance through the registry inside it. Prints the
#       reference to use, pinned by digest. Nothing leaves this machine.
#
#   scripts/build-image.sh --publish <image>
#       Builds for linux/amd64 and linux/arm64, pushes to ${PUBLISH_REGISTRY}
#       (run `docker login ghcr.io` first) and pins every docker-compose.yml in
#       the store that uses the image to the pushed digest.
#
# Environment:
#   PLATFORMS   Platforms for --publish (default linux/amd64,linux/arm64)
#   Images with a prepare-context.sh may need more; see that script.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mode="${1:-}"
image="${2:-}"
[[ "${mode}" == "--dev" || "${mode}" == "--publish" ]] && [[ -n "${image}" ]] \
  || die "Usage: ${0} --dev|--publish <image>"

version="$(image_version "${image}")"
work="${STORE_ROOT}/.dev/build/${image}"
context="${work}/context"
prepare_context "${image}" "${context}"

if [[ "${mode}" == "--dev" ]]
then
  ensure_dev_instance
  # The tag follows the context, so an unchanged image keeps its reference and
  # an update is offered only when something changed
  hash="$(tar --create --sort=name --mtime=@0 --owner=0 --group=0 --directory "${context}" . | sha256sum | cut --characters 1-12)"
  tag="${version}-dev-${hash}"
  local_tag="${image}:${tag}"

  if ! docker image inspect "${local_tag}" > /dev/null 2>&1
  then
    echo "Building ${local_tag}..." >&2
    # Build output goes to a log; it is long and matters only when it fails
    # One image build at a time: parallel compiles have exhausted the Docker
    # VM's memory and hung its engine
    if ! flock "${STORE_ROOT}/.dev/build.lock" docker build --provenance=false --tag "${local_tag}" "${context}" > "${work}/build.log" 2>&1
    then
      tail --lines 40 "${work}/build.log" >&2
      die "Building ${image} failed. Full output: ${work}/build.log"
    fi
  fi

  remote="${DEV_REGISTRY}/${image}:${tag}"
  if ! docker exec "${DEV_INSTANCE}" docker image inspect "${remote}" > /dev/null 2>&1
  then
    echo "Handing ${local_tag} to ${DEV_INSTANCE}..." >&2
    docker save "${local_tag}" | docker exec --interactive "${DEV_INSTANCE}" docker load --quiet > /dev/null
    docker exec "${DEV_INSTANCE}" docker tag "${local_tag}" "${remote}"
  fi
  docker exec "${DEV_INSTANCE}" docker push --quiet "${remote}" > /dev/null

  digest="$(docker exec "${DEV_INSTANCE}" docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "${remote}" \
    | sed --quiet "s|^${DEV_REGISTRY}/${image}@||p" | head --lines 1)"
  [[ "${digest}" =~ ^sha256:[0-9a-f]{64}$ ]] || die "Couldn't read the digest of ${remote}"
  echo "${remote}@${digest}"
  exit 0
fi

platforms="${PLATFORMS:-linux/amd64,linux/arm64}"
ref="${PUBLISH_REGISTRY}/${image}:${version}"
echo "Building and pushing ${ref} for ${platforms}..." >&2
mkdir -p "${STORE_ROOT}/.dev"
flock "${STORE_ROOT}/.dev/build.lock" docker buildx build \
  --platform "${platforms}" \
  --provenance=false \
  --sbom=false \
  --metadata-file "${work}/metadata.json" \
  --tag "${ref}" \
  --push \
  "${context}"

digest="$(sed --quiet --regexp-extended 's/.*"containerimage\.digest": *"(sha256:[0-9a-f]{64})".*/\1/p' "${work}/metadata.json" | head --lines 1)"
[[ "${digest}" =~ ^sha256:[0-9a-f]{64}$ ]] || die "Couldn't read the pushed digest from ${work}/metadata.json"

mapfile -t composes < <(grep --files-with-matches --fixed-strings "${PUBLISH_REGISTRY}/${image}:" "${STORE_ROOT}"/*/docker-compose.yml || true)
if [[ "${#composes[@]}" -gt 0 ]]
then
  replace_image_ref "${image}" "${ref}@${digest}" "${composes[@]}"
fi
echo "${ref}@${digest}"
