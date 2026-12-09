#!/usr/bin/env bash
# Runs images/<name>/smoke-tests inside each image. A missing list is an error: an untested
# image would otherwise look like a passing one. Every image is attempted even after a failure.
#
# Usage: ./scripts/smoke-test.sh [image [ref]]
# Env: IMAGES, ARCH (assert the image's architecture first).

set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGES_DIR="${REPO_ROOT}/images"

image_name="${1:-}"
image_ref="${2:-}"

if [ -n "${image_ref}" ] && [ -z "${image_name}" ]; then
    echo "smoke-test: an image ref needs an image name: smoke-test.sh <name> [ref]" >&2
    exit 2
fi

if [ -n "${image_name}" ]; then
    images="${image_name}"
elif [ -n "${IMAGES:-}" ]; then
    images="${IMAGES}"
else
    images=""
    for dir in "${IMAGES_DIR}"/*/; do
        [ -f "${dir}Dockerfile" ] || continue
        images="${images} $(basename "${dir}")"
    done
fi

if [ -z "${images// /}" ]; then
    echo "smoke-test: no images found in ${IMAGES_DIR}" >&2
    exit 1
fi

# Single-quoted so a manifest line is shown verbatim, whatever punctuation it contains.
single_quote() {
    printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

container_script() {
    local manifest="$1" line
    printf 'set -e\n'
    while IFS= read -r line || [ -n "${line}" ]; do
        case "${line}" in '' | '#'*) continue ;; esac
        printf 'printf "  %%s\\n" %s\n' "$(single_quote "${line}")"
        printf '%s\n' "${line}"
    done <"${manifest}"
}

failed=""

for image in ${images}; do
    manifest="${IMAGES_DIR}/${image}/smoke-tests"
    ref="${image_ref:-${image}}"

    if [ ! -f "${manifest}" ]; then
        echo "smoke-test: no smoke tests defined for image '${image}'" >&2
        echo "  expected a command list at ${manifest#"${REPO_ROOT}"/}" >&2
        failed="${failed} ${image}"
        continue
    fi

    echo "==> ${image} (${ref})"

    if [ -n "${ARCH:-}" ]; then
        got="$(docker image inspect --format '{{.Architecture}}' "${ref}")"
        if [ "${got}" != "${ARCH}" ]; then
            echo "smoke-test: expected ${ARCH} image, got ${got}" >&2
            failed="${failed} ${image}"
            continue
        fi
        echo "  architecture ${got}"
    fi

    # placeholder may ship only sh, and its entrypoint is cleared so the checks run instead.
    # shellcheck disable=SC2016 # expanded inside the container, not here
    if docker run --rm --entrypoint '' "${ref}" sh -c 'exec "$(command -v bash || command -v sh)" -c "$1"' smoke-test "$(container_script "${manifest}")"; then
        echo "  ${image}: ok"
    else
        echo "smoke-test: ${image} failed" >&2
        failed="${failed} ${image}"
    fi
done

if [ -n "${failed// /}" ]; then
    echo "smoke-test: failed:${failed}" >&2
    exit 1
fi

echo "smoke-test: all images passed"
