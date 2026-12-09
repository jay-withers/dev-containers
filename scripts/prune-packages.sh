#!/usr/bin/env bash
# Prunes old image versions from GHCR, keeping the KEEP newest releases, fresh pr-* tags,
# any other tag, and the untagged per-architecture children of every kept version.
# Untagged versions can't be deleted blindly: each multi-arch release points at two of them.
#
# Env: REPO, KEEP (10), PR_MAX_AGE_DAYS (7), IMAGES, DRY_RUN, DELETE_RETRY_DELAYS ("10 30").

set -euo pipefail

KEEP="${KEEP:-10}"
PR_MAX_AGE_DAYS="${PR_MAX_AGE_DAYS:-7}"
DRY_RUN="${DRY_RUN:-false}"
REGISTRY_HOST="ghcr.io"
RELEASE_RE='^v[0-9]+\.[0-9]+\.[0-9]+$'
# ci-container-build tags the base image the leaf jobs build FROM as pr-<run_id>-<arch>.
PR_TAG_RE='^pr-[0-9]+-(amd64|arm64)$'

# Every manifest media type GHCR might answer with, so a single request handles
# both an index (multi-arch, has children) and a plain image manifest.
MANIFEST_ACCEPT='application/vnd.oci.image.index.v1+json,application/vnd.docker.distribution.manifest.list.v2+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.v2+json'

for tool in gh jq curl; do
  command -v "${tool}" >/dev/null 2>&1 || { echo "${tool} is required" >&2; exit 1; }
done

if ! [[ "${KEEP}" =~ ^[0-9]+$ ]] || ((KEEP < 1)); then
  echo "error: KEEP must be a positive integer, got '${KEEP}'" >&2
  exit 1
fi

if ! [[ "${PR_MAX_AGE_DAYS}" =~ ^[0-9]+$ ]]; then
  echo "error: PR_MAX_AGE_DAYS must be a non-negative integer, got '${PR_MAX_AGE_DAYS}'" >&2
  exit 1
fi

gh auth status >/dev/null 2>&1 || { echo "Run 'gh auth login' first" >&2; exit 1; }

REPO="${REPO:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}"
OWNER="${REPO%%/*}"
REPO_NAME="${REPO##*/}"

# Personal accounts and organisations use different API paths.
OWNER_TYPE="$(gh api "users/${OWNER}" --jq .type)"
if [[ "${OWNER_TYPE}" == "Organization" ]]; then
  OWNER_PATH="orgs/${OWNER}"
else
  OWNER_PATH="users/${OWNER}"
fi

if [[ -z "${IMAGES:-}" ]]; then
  IMAGES=""
  for dir in images/*/; do
    [[ -d "${dir}" ]] || continue
    IMAGES="${IMAGES} $(basename "${dir}")"
  done
fi
IMAGES="$(echo "${IMAGES}" | xargs)"

if [[ -z "${IMAGES}" ]]; then
  echo "error: no images found (run from the repo root, or set IMAGES)" >&2
  exit 1
fi

# GHCR issues a pull token per repository scope; pass the credential so private packages work.
API_TOKEN="$(gh auth token 2>/dev/null || true)"

echo "Repo:    ${REPO} (${OWNER_TYPE})"
echo "Images:  ${IMAGES}"
echo "Keep:    ${KEEP} most recent release versions per image"
echo "PR tags: pruned once ${PR_MAX_AGE_DAYS} day(s) old"
[[ "${DRY_RUN}" == "true" ]] && echo "Mode:    dry run - nothing will be deleted"

DELETED=0
FAILURES=""

# Recursive: buildx attaches attestations as extra manifests, so children aren't always one level
# down. Newline-delimited strings, not associative arrays, for macOS's bash 3.2.
CHILD_DIGESTS=""
SEEN_DIGESTS=""
MANIFEST_ERRORS=0

collect_children() {
  local image_path="$1" digest="$2" token="$3"
  local body child

  case $'\n'"${SEEN_DIGESTS}" in
    *$'\n'"${digest}"$'\n'*) return 0 ;;
  esac
  SEEN_DIGESTS="${SEEN_DIGESTS}${digest}"$'\n'

  if ! body="$(curl -fsSL \
    -H "Authorization: Bearer ${token}" \
    -H "Accept: ${MANIFEST_ACCEPT}" \
    "https://${REGISTRY_HOST}/v2/${image_path}/manifests/${digest}")"; then
    echo "    ! could not read manifest ${digest}" >&2
    MANIFEST_ERRORS=$((MANIFEST_ERRORS + 1))
    return 0
  fi

  while read -r child; do
    [[ -n "${child}" ]] || continue
    CHILD_DIGESTS="${CHILD_DIGESTS}${child}"$'\n'
    collect_children "${image_path}" "${child}" "${token}"
  done < <(jq -r '.manifests[]?.digest // empty' <<<"${body}")
}

# Retried with backoff: GitHub throttles long runs of DELETEs. A 404 is already gone, so a success.
DELETE_RETRY_DELAYS="${DELETE_RETRY_DELAYS:-10 30}"

delete_version() {
  local versions_path="$1" id="$2" label="$3"
  local err delay

  if [[ "${DRY_RUN}" == "true" ]]; then
    echo "    would delete ${label}"
    return 0
  fi

  for delay in ${DELETE_RETRY_DELAYS} ""; do
    if err="$(gh api --method DELETE "${versions_path}/${id}" 2>&1 >/dev/null)"; then
      echo "    deleted ${label}"
      DELETED=$((DELETED + 1))
      return 0
    fi
    if [[ "${err}" == *"(HTTP 404)"* ]]; then
      echo "    already gone ${label}"
      return 0
    fi
    [[ -n "${delay}" ]] || break
    echo "    ! delete of ${label} failed (${err//$'\n'/ }) - retrying in ${delay}s" >&2
    sleep "${delay}"
  done

  echo "    ! failed to delete ${label}: ${err//$'\n'/ }" >&2
  FAILURES="${FAILURES}    ${label}: ${err//$'\n'/ }"$'\n'
}

for image in ${IMAGES}; do
  echo "==> ${REPO_NAME}/${image}"

  package_encoded="${REPO_NAME}%2F${image}"
  versions_path="${OWNER_PATH}/packages/container/${package_encoded}/versions"
  image_path="$(echo "${OWNER}/${REPO_NAME}/${image}" | tr '[:upper:]' '[:lower:]')"

  if ! versions_json="$(gh api --paginate "${versions_path}?per_page=100" --jq '.[]' | jq -sc '.')"; then
    echo "    cannot list versions - never published, or the token lacks package access; skipping"
    continue
  fi

  if [[ "$(jq 'length' <<<"${versions_json}")" -eq 0 ]]; then
    echo "    no versions - skipping"
    continue
  fi

  # Sorted in jq rather than sort -V, so the order doesn't depend on the installed sort(1).
  keep_tags="$(jq -c --arg re "${RELEASE_RE}" --argjson keep "${KEEP}" '
    [.[] | .metadata.container.tags[]? | select(test($re))]
    | unique
    | map(ltrimstr("v") | split(".") | map(tonumber))
    | sort
    | reverse
    | .[0:$keep]
    | map("v" + (map(tostring) | join(".")))
  ' <<<"${versions_json}")"

  # A version goes only when every tag it carries is expendable: GHCR can't delete a single tag.
  classified="$(jq -r \
    --arg re "${RELEASE_RE}" \
    --arg prre "${PR_TAG_RE}" \
    --argjson keeptags "${keep_tags}" \
    --argjson prdays "${PR_MAX_AGE_DAYS}" '
    .[]
    | . as $v
    | (.metadata.container.tags // []) as $tags
    # A missing created_at yields a negative age, so the version is treated as
    # too new to prune rather than deleted on a guess.
    | (if .created_at then ((now - (.created_at | fromdateiso8601)) / 86400) else -1 end) as $age
    | if ($tags | length) == 0 then
        "untagged\t\($v.id)\t\($v.name)\t"
      elif ($tags | all(
          (test($re) and (. as $t | $keeptags | index($t) | not))
          or (test($prre) and ($age > $prdays))
        )) then
        "delete\t\($v.id)\t\($v.name)\t\($tags | join(","))"
      else
        "keep\t\($v.id)\t\($v.name)\t\($tags | join(","))"
      end
  ' <<<"${versions_json}")"

  echo "    keeping releases: $(jq -r 'join(", ") | if . == "" then "(none)" else . end' <<<"${keep_tags}")"

  CHILD_DIGESTS=""
  SEEN_DIGESTS=""
  MANIFEST_ERRORS=0

  registry_token="$(curl -fsSL -u "x:${API_TOKEN}" \
    "https://${REGISTRY_HOST}/token?service=${REGISTRY_HOST}&scope=repository:${image_path}:pull" |
    jq -r '.token // empty')" || registry_token=""

  if [[ -z "${registry_token}" ]]; then
    echo "    ! could not get a registry pull token" >&2
    MANIFEST_ERRORS=$((MANIFEST_ERRORS + 1))
  else
    while IFS=$'\t' read -r kind id digest tags; do
      [[ "${kind}" == "keep" ]] || continue
      collect_children "${image_path}" "${digest}" "${registry_token}"
    done <<<"${classified}"
  fi

  while IFS=$'\t' read -r kind id digest tags; do
    [[ "${kind}" == "delete" ]] || continue
    delete_version "${versions_path}" "${id}" "${tags} (${digest})"
  done <<<"${classified}"

  if ((MANIFEST_ERRORS > 0)); then
    echo "    ! ${MANIFEST_ERRORS} manifest(s) unreadable - skipping untagged pruning for this image" >&2
    FAILURES="${FAILURES}    ${image}: could not resolve kept versions' children"$'\n'
    continue
  fi

  while IFS=$'\t' read -r kind id digest tags; do
    [[ "${kind}" == "untagged" ]] || continue
    case $'\n'"${CHILD_DIGESTS}" in
      *$'\n'"${digest}"$'\n'*) continue ;; # a kept version's child
    esac
    delete_version "${versions_path}" "${id}" "untagged ${digest}"
  done <<<"${classified}"
done

if [[ "${DRY_RUN}" == "true" ]]; then
  echo "Dry run complete - nothing was deleted."
else
  echo "Deleted ${DELETED} package version(s)."
fi

if [[ -n "${FAILURES}" ]]; then
  echo "The following could not be pruned:" >&2
  printf '%s' "${FAILURES}" >&2
  exit 1
fi
