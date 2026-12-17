# Shared settings and helpers for the store's scripts. Sourced, not run.

STORE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Where published images live. Every app in this store refers to its own
# images as ${PUBLISH_REGISTRY}/<image>:<version>@sha256:<digest>.
PUBLISH_REGISTRY="${PUBLISH_REGISTRY:-ghcr.io/ntheile}"

# The umbrel-dev instance used for testing, and the registry that runs inside
# it. umbrelOS pulls an app's images on every install, so dev images go through
# that registry; it listens on the instance's own loopback only.
DEV_INSTANCE="umbrel-dev${UMBREL_DEV_INSTANCE:+-$UMBREL_DEV_INSTANCE}"
DEV_REGISTRY="localhost:5000"
DEV_REGISTRY_CONTAINER="local-registry"

die() {
  echo "${*}" >&2
  exit 1
}

# image_dir <image> -> path of images/<image>, which holds its Dockerfile
image_dir() {
  local dir="${STORE_ROOT}/images/${1}"
  [[ -f "${dir}/Dockerfile" ]] || die "No image called ${1}: ${dir}/Dockerfile is missing"
  echo "${dir}"
}

# image_version <image> -> the tag the image is published under
image_version() {
  local file
  file="$(image_dir "${1}")/VERSION"
  [[ -f "${file}" ]] || die "images/${1}/VERSION is missing"
  tr -d '[:space:]' < "${file}"
}

# prepare_context <image> <dir>
#
# Fills <dir> with the image's build context: the image folder itself, plus
# whatever its optional prepare-context.sh adds (source trees that are not
# fetched from a public URL inside the Dockerfile).
prepare_context() {
  local image="${1}" out="${2}" dir
  dir="$(image_dir "${image}")"
  rm -rf "${out}"
  mkdir -p "${out}"
  cp --recursive "${dir}/." "${out}/"
  if [[ -x "${dir}/prepare-context.sh" ]]
  then
    "${dir}/prepare-context.sh" "${out}"
  fi
}

# image_refs <file...> -> every distinct image this store publishes that the
# files refer to, one name per line
image_refs() {
  grep --no-filename --only-matching --extended-regexp "${PUBLISH_REGISTRY//./\\.}/[a-z0-9._-]+:" "${@}" 2> /dev/null \
    | sed "s|^${PUBLISH_REGISTRY}/||; s|:$||" | sort --unique
}

# replace_image_ref <image> <new reference> <file...>
#
# Points every reference to <image> in the files at <new reference>, whether
# the old one was pinned by digest or not.
replace_image_ref() {
  local image="${1}" ref="${2}"
  shift 2
  sed --in-place --regexp-extended \
    "s#${PUBLISH_REGISTRY//./\\.}/${image//./\\.}:[^\"'[:space:]@]+(@sha256:[0-9a-f]{64})?#${ref}#g" "${@}"
}

ensure_dev_instance() {
  [[ "$(docker inspect --format '{{.State.Running}}' "${DEV_INSTANCE}" 2> /dev/null)" == "true" ]] \
    || die "The ${DEV_INSTANCE} instance is not running. Start it with: umbrel-dev-local up"
  if ! docker exec "${DEV_INSTANCE}" docker inspect "${DEV_REGISTRY_CONTAINER}" > /dev/null 2>&1
  then
    docker exec "${DEV_INSTANCE}" docker run \
      --detach \
      --name "${DEV_REGISTRY_CONTAINER}" \
      --restart unless-stopped \
      --publish "127.0.0.1:5000:5000" \
      --volume "${DEV_REGISTRY_CONTAINER}:/var/lib/registry" \
      registry:2 > /dev/null
  fi
  docker exec "${DEV_INSTANCE}" docker start "${DEV_REGISTRY_CONTAINER}" > /dev/null
}
