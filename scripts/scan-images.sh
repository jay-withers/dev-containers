#!/usr/bin/env bash
# Scans the published images with Trivy and prints a markdown report on stdout.
#
# Report-only: a CVE never fails this script, so a disclosure can't block a publish or a
# Renovate auto-merge. A scan that fails to run does, or silence would read as "nothing found".
# linux-libc-dev is held out of the headline: a container ships no kernel, so its ~370 header
# CVEs are unreachable and would bury the real findings.
#
# Env: REPO, TAG (latest), PLATFORMS, IMAGES (all of images/), IGNORE_PKGS, MAX_ROWS,
# PREVIOUS_REPORT (for "changes since"), DIGEST_FILE (the short version a notification carries),
# META_FILE (KEY=value results such as CHANGED), TRIVY_IMAGE.

set -euo pipefail

TAG="${TAG:-latest}"
PLATFORMS="${PLATFORMS:-linux/amd64 linux/arm64}"
IGNORE_PKGS="${IGNORE_PKGS:-linux-libc-dev}"
MAX_ROWS="${MAX_ROWS:-200}"
TRIVY_IMAGE="${TRIVY_IMAGE:-ghcr.io/aquasecurity/trivy:latest}"
TRIVY_CACHE_VOLUME="${TRIVY_CACHE_VOLUME:-trivy-cache}"
REGISTRY_HOST="ghcr.io"

command -v jq >/dev/null 2>&1 || { echo "jq is required" >&2; exit 1; }

TRIVY_BIN="$(command -v trivy 2>/dev/null || true)"
if [[ -z "${TRIVY_BIN}" ]]; then
  command -v docker >/dev/null 2>&1 || {
    echo "error: need either trivy on PATH or docker installed" >&2
    exit 1
  }
fi

if ! [[ "${MAX_ROWS}" =~ ^[0-9]+$ ]] || ((MAX_ROWS < 1)); then
  echo "error: MAX_ROWS must be a positive integer, got '${MAX_ROWS}'" >&2
  exit 1
fi

if [[ -z "${REPO:-}" ]]; then
  command -v gh >/dev/null 2>&1 || {
    echo "error: set REPO=owner/name, or install gh so it can be detected" >&2
    exit 1
  }
  REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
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

PLATFORMS="$(echo "${PLATFORMS}" | tr ',' ' ' | xargs)"
if [[ -z "${PLATFORMS}" ]]; then
  echo "error: PLATFORMS is empty" >&2
  exit 1
fi

REPO_PATH="$(echo "${REPO}" | tr '[:upper:]' '[:lower:]')"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

run_trivy() {
  if [[ -n "${TRIVY_BIN}" ]]; then
    "${TRIVY_BIN}" "$@"
    return
  fi

  local docker_args=(--rm -v "${TRIVY_CACHE_VOLUME}:/root/.cache")
  # Carry the host's registry credentials in, so a private package works.
  [[ -d "${HOME}/.docker" ]] && docker_args+=(-v "${HOME}/.docker:/root/.docker:ro")

  docker run "${docker_args[@]}" "${TRIVY_IMAGE}" "$@"
}

TRIVY_VERSION="$(run_trivy --version 2>/dev/null | head -1 | awk '{print $2}')"
TRIVY_VERSION="${TRIVY_VERSION:-unknown}"
SCANNED_AT="$(date -u '+%Y-%m-%d %H:%M UTC')"

IGNORE_JSON="$(printf '%s' "${IGNORE_PKGS}" | jq -Rc 'split(" ") | map(select(. != ""))')"

# The owner is part of a finding's identity: the same CVE in two binaries needs two upstream fixes.
# shellcheck disable=SC2016  # $ignore is a jq variable, not a shell one
JQ_DEFS='
  def dedupe:
    group_by([.id, .pkg, .owner])
    | map(.[0] + { platforms: (map(.platform) | unique | sort | join(", ")),
                   images:    (map(.image)    | unique | sort | join(", ")) });
  def kept:   map(select(.pkg as $p | $ignore | index($p) | not));
  def held:   map(select(.pkg as $p | $ignore | index($p)));
  def serious: select(.severity == "CRITICAL" or .severity == "HIGH");
  def fixable: select(.fixed != "");
  def sevrank: if .severity == "CRITICAL" then 0 else 1 end;
  def cvelink: "[\(.id)](\(if .url == "" then "https://nvd.nist.gov/vuln/detail/" + .id else .url end))";
  def detailrow: "| \(cvelink) | \(.severity) | `\(.pkg)` | `\(.installed)` | `\(.fixed)` | \(.images) | \(.platforms) |";
'

echo "Repo:      ${REPO}" >&2
echo "Images:    ${IMAGES}" >&2
echo "Tag:       ${TAG}" >&2
echo "Platforms: ${PLATFORMS}" >&2
echo "Trivy:     ${TRIVY_VERSION}" >&2

SUMMARY_ROWS=""
SCAN_FAILURES=""

ALL_FINDINGS="${WORK_DIR}/all.jsonl"
: >"${ALL_FINDINGS}"

for image in ${IMAGES}; do
  ref="${REGISTRY_HOST}/${REPO_PATH}/${image}:${TAG}"
  echo "==> ${ref}" >&2

  combined="${WORK_DIR}/${image}.jsonl"
  : >"${combined}"
  scanned_any=false

  for platform in ${PLATFORMS}; do
    raw="${WORK_DIR}/${image}-$(echo "${platform}" | tr '/' '-').json"

    if ! run_trivy image \
      --quiet \
      --scanners vuln \
      --format json \
      --timeout 10m \
      --platform "${platform}" \
      "${ref}" >"${raw}" 2>"${raw}.err"; then
      echo "    ! ${platform}: scan failed" >&2
      sed 's/^/      /' "${raw}.err" >&2 || true
      SCAN_FAILURES="${SCAN_FAILURES}- \`${image}\` on \`${platform}\`"$'\n'
      continue
    fi

    # Attributed to the owning artifact from Trivy's own output (PkgPath, or the binary for Go),
    # so no per-tool mapping is kept here.
    jq -c --arg platform "${platform}" --arg image "${image}" '
      [ .Results[]?
        | select(.Vulnerabilities)
        | .Class as $class | .Target as $target | .Type as $type
        | ((($target | capture("\\((?<d>[^)]+)\\)")?) // {d: $type}) | .d) as $distro
        | .Vulnerabilities[]
        | (.PkgPath // "") as $path
        | { id: .VulnerabilityID,
            severity: .Severity,
            pkg: .PkgName,
            installed: (.InstalledVersion // ""),
            fixed: (.FixedVersion // ""),
            url: (.PrimaryURL // ""),
            platform: $platform,
            image: $image,
            kind: (if $class == "os-pkgs" then "os" else "vendored" end),
            owner: (
              if $class == "os-pkgs" then "apt (" + $distro + ")"
              elif ($path | test("/site-packages/")) then
                "/" + ($path | sub("/lib/python[0-9.]*/site-packages/.*$"; ""))
              elif ($path | test("/node_modules/")) then
                "/" + ($path | capture("^(?<p>.*?/node_modules/[^/]+)") | .p)
              else "/" + $target end) }
      ]
    ' "${raw}" >>"${combined}"

    found="$(jq -r 'length' <<<"$(tail -1 "${combined}")")"
    echo "    ${platform}: ${found} finding(s)" >&2
    scanned_any=true
  done

  if [[ "${scanned_any}" != "true" ]]; then
    SUMMARY_ROWS="${SUMMARY_ROWS}| \`${image}\` | scan failed | - | - | - | - | - |"$'\n'
    continue
  fi

  cat "${combined}" >>"${ALL_FINDINGS}"

  merged="${WORK_DIR}/${image}-merged.json"
  jq -s 'add // []' "${combined}" >"${merged}"

  # Deduplicated within the image so the two architectures don't double every number.
  counts="$(jq -r --argjson ignore "${IGNORE_JSON}" "${JQ_DEFS}"'
    dedupe
    | [ (kept | map(select(.kind == "os")       | serious | fixable | .id) | unique | length),
        (kept | map(select(.kind == "vendored") | serious | fixable) | length),
        (kept | map(serious | select(.fixed == "")) | length),
        (kept | map(select(.severity == "MEDIUM")) | length),
        (kept | map(select(.severity == "LOW" or .severity == "UNKNOWN")) | length),
        (held | map(serious) | length)
      ] | @tsv
  ' "${merged}")"

  IFS=$'\t' read -r os_fix vendored_fix unfixed medium low held <<<"${counts}"

  SUMMARY_ROWS="${SUMMARY_ROWS}| \`${image}\` | ${os_fix} | ${vendored_fix} | ${unfixed} | ${medium} | ${low} | ${held} |"$'\n'
done

ALL_MERGED="${WORK_DIR}/all-merged.json"
jq -s 'add // []' "${ALL_FINDINGS}" >"${ALL_MERGED}"

read -r OS_TOTAL VENDORED_TOTAL VENDORED_OWNERS <<<"$(
  jq -r --argjson ignore "${IGNORE_JSON}" "${JQ_DEFS}"'
    dedupe | kept | map(serious | fixable) as $f
    | [ ($f | map(select(.kind == "os") | .id)  | unique | length),
        ($f | map(select(.kind == "vendored")) | length),
        ($f | map(select(.kind == "vendored") | .owner) | unique | length)
      ] | @tsv
  ' "${ALL_MERGED}"
)"

# One row per CVE, not per package: a gnupg advisory is recorded against every binary package.
OS_ROWS="$(jq -r --argjson ignore "${IGNORE_JSON}" --argjson max "${MAX_ROWS}" "${JQ_DEFS}"'
  dedupe | kept | map(select(.kind == "os") | serious | fixable)
  | group_by([.id, .installed, .fixed])
  | map(.[0] + { pkgs:   (map(.pkg) | unique | sort),
                 images: (map(.images) | join(", ") | split(", ") | unique | sort | join(", ")) })
  | sort_by([sevrank, (.pkgs | first), .id])
  | .[0:$max][]
  | "| \(cvelink) | \(.severity) | \(.pkgs | map("`" + . + "`") | join(", ")) "
    + "| `\(.installed)` | `\(.fixed)` | \(.images) | \(.platforms) |"
' "${ALL_MERGED}")"

VENDORED_SUMMARY="$(jq -r --argjson ignore "${IGNORE_JSON}" "${JQ_DEFS}"'
  dedupe | kept | map(select(.kind == "vendored") | serious | fixable)
  | group_by(.owner)
  | map({ owner: .[0].owner,
          images: (map(.images) | join(", ") | split(", ") | unique | sort | join(", ")),
          n: length,
          pkgs: (map(.pkg) | unique | sort) })
  | sort_by(-.n)
  | .[]
  | "| `\(.owner)` | \(.images) | \(.n) | \(.pkgs | map("`" + . + "`") | join(", ")) |"
' "${ALL_MERGED}")"

VENDORED_DETAIL="$(jq -r --argjson ignore "${IGNORE_JSON}" --argjson max "${MAX_ROWS}" "${JQ_DEFS}"'
  dedupe | kept | map(select(.kind == "vendored") | serious | fixable)
  | group_by(.owner)
  | sort_by(-length)
  | .[]
  | ( "<details><summary><code>\(.[0].owner)</code> — \(length) finding(s)</summary>\n",
      "| CVE | Severity | Package | Installed | Fixed in | Images | Platforms |",
      "| --- | -------- | ------- | --------- | -------- | ------ | --------- |",
      ( sort_by([sevrank, .pkg, .id]) | .[0:$max][] | detailrow ),
      "\n</details>\n" )
' "${ALL_MERGED}")"

# CVE and owner together, because the same CVE arriving in a second tool is news.
STATE_NOW="$(jq -c --argjson ignore "${IGNORE_JSON}" "${JQ_DEFS}"'
  dedupe | kept | map(serious | fixable | (.kind + "|" + .id + "|" + .owner)) | unique
' "${ALL_MERGED}")"

DELTA_SECTION=""
DELTA_DIGEST=""
STATE_PREV=""
NEW_COUNT=0
CLEARED_COUNT=0
# unknown is not "nothing changed": the first run must not go out silently.
CHANGED="unknown"
# Only apt findings notify: vendored ones churn with every upstream release and Trivy DB refresh,
# and nothing here fixes them.
NOTIFY="unknown"

if [[ -n "${PREVIOUS_REPORT:-}" && -r "${PREVIOUS_REPORT}" ]]; then
  STATE_PREV="$(sed -n 's/^<!-- scan-state:\(.*\) -->$/\1/p' "${PREVIOUS_REPORT}" | tail -1)"
  # A previous report without the marker means no comparison, not a broken report.
  if [[ -n "${STATE_PREV}" ]] && jq -e 'type == "array"' >/dev/null 2>&1 <<<"${STATE_PREV}"; then
    read -r NEW_COUNT CLEARED_COUNT <<<"$(
      jq -r --argjson now "${STATE_NOW}" '[(($now - .) | length), ((. - $now) | length)] | @tsv' <<<"${STATE_PREV}"
    )"
    CHANGED=$( ((NEW_COUNT + CLEARED_COUNT > 0)) && echo true || echo false )
    OS_MOVED="$(
      jq -r --argjson now "${STATE_NOW}" '
        [($now - .), (. - $now)] | add | map(select(startswith("os|"))) | length
      ' <<<"${STATE_PREV}"
    )"
    NOTIFY=$( ((OS_MOVED > 0)) && echo true || echo false )

    # The digest is read in an inbox, where a hundred-line list is the same as no list.
    delta_md() {
      jq -r --argjson now "${STATE_NOW}" --argjson limit "$1" '
        . as $prev
        | (($now - $prev) | sort) as $new
        | (($prev - $now) | sort) as $gone
        | def render($list):
            ($list | map(split("|") | "- \(.[1]) in `\(.[2])`") | .[0:$limit] | join("\n"))
            + (if ($list | length) > $limit then "\n- _…and \(($list | length) - $limit) more_" else "" end);
          "### Changes since the last report\n\n"
        + "**\($new | length) new**, **\($gone | length) cleared**.\n\n"
        + (if ($new  | length) > 0 then "New:\n\n"     + render($new)  + "\n\n" else "" end)
        + (if ($gone | length) > 0 then "Cleared:\n\n" + render($gone) + "\n\n" else "" end)
      ' <<<"${STATE_PREV}"
    }
    DELTA_SECTION="$(delta_md 20)"
    DELTA_DIGEST="$(delta_md 5)"
    echo "delta: ${NEW_COUNT} new, ${CLEARED_COUNT} cleared" >&2
  fi
fi

if [[ -z "${DELTA_SECTION}" ]]; then
  DELTA_SECTION="### Changes since the last report"$'\n\n'"No previous report to compare against - this is the baseline."$'\n'
  DELTA_DIGEST="${DELTA_SECTION}"
fi

if ((OS_TOTAL > MAX_ROWS)); then
  OS_ROWS="${OS_ROWS}"$'\n'"_Showing ${MAX_ROWS} of ${OS_TOTAL}. Raise \`MAX_ROWS\` to see the rest._"
  echo "note: tabled ${MAX_ROWS} of ${OS_TOTAL} rebuild-fixable findings" >&2
fi

HEADLINE="**${OS_TOTAL} HIGH/CRITICAL CVE(s) in apt packages clear on the next rebuild.**"

if [[ -n "${DIGEST_FILE:-}" ]]; then
  cat >"${DIGEST_FILE}" <<DIGEST
## Container image vulnerability report

\`${REGISTRY_HOST}/${REPO_PATH}/<image>:${TAG}\` - ${PLATFORMS// /, } - Trivy ${TRIVY_VERSION} - ${SCANNED_AT}

${HEADLINE}
A further ${VENDORED_TOTAL} finding(s) are vendored inside ${VENDORED_OWNERS} pinned tool release(s) and
clear only when those tools publish new releases.

${DELTA_DIGEST}

| Image | Rebuild clears (CVEs) | Vendored (upstream) | Unfixed | MEDIUM | LOW/UNKNOWN | Kernel headers |
| ----- | --------------------- | ------------------- | ------- | ------ | ----------- | -------------- |
${SUMMARY_ROWS}
DIGEST

  if [[ -n "${SCAN_FAILURES}" ]]; then
    cat >>"${DIGEST_FILE}" <<DIGEST
**Some scans did not run, so these counts are incomplete:**

${SCAN_FAILURES}
DIGEST
  fi

  echo "digest: ${DIGEST_FILE}" >&2
fi

if [[ -n "${META_FILE:-}" ]]; then
  {
    echo "OS_TOTAL=${OS_TOTAL}"
    echo "VENDORED_TOTAL=${VENDORED_TOTAL}"
    echo "VENDORED_OWNERS=${VENDORED_OWNERS}"
    echo "NEW_COUNT=${NEW_COUNT}"
    echo "CLEARED_COUNT=${CLEARED_COUNT}"
    echo "CHANGED=${CHANGED}"
    echo "NOTIFY=${NOTIFY}"
    echo "SCAN_FAILED=$(if [[ -n "${SCAN_FAILURES}" ]]; then echo true; else echo false; fi)"
  } >"${META_FILE}"
  echo "meta: ${META_FILE}" >&2
fi

cat <<REPORT
## Container image vulnerability report

Scanned \`${REGISTRY_HOST}/${REPO_PATH}/<image>:${TAG}\` for ${PLATFORMS// /, } with Trivy ${TRIVY_VERSION} on ${SCANNED_AT}.

${HEADLINE} A further
${VENDORED_TOTAL} are vendored inside ${VENDORED_OWNERS} pinned tool release(s) and clear only when
those tools publish new releases. This report is informational - no build or
publish is gated on it.

| Image | Rebuild clears (CVEs) | Vendored (upstream) | Unfixed | MEDIUM | LOW/UNKNOWN | Kernel headers |
| ----- | --------------------- | ------------------- | ------- | ------ | ----------- | -------------- |
${SUMMARY_ROWS}
${DELTA_SECTION}
REPORT

cat <<REPORT
### Fixable by a rebuild

Findings in OS packages. \`python-app\`, \`dotnet-app\` and \`node-app\` run \`apt-get upgrade\` and
\`placeholder\` \`apk upgrade\`, so publishing a new version clears these - \`schedule-weekly\` does that every Monday.

REPORT

if ((OS_TOTAL == 0)); then
  echo "None. Every apt package with a published fix is already current in these images."
  echo
else
  cat <<REPORT
| CVE | Severity | Packages | Installed | Fixed in | Images | Platforms |
| --- | -------- | -------- | --------- | -------- | ------ | --------- |
${OS_ROWS}

REPORT
fi

cat <<REPORT
### Vendored in pinned tool releases

Findings in code compiled or bundled into a downloaded release artifact - Go
modules linked into a binary, or the Python and npm trees a tool ships with
itself. Nothing here patches those: the artifact has to be rebuilt by its
author. Bumping the pinned URL helps only if the tool has published a newer
release, and Renovate already raises that PR. What this section is for is
naming *which* tool is carrying the risk, so a tool that stays vulnerable for
long enough becomes a decision about whether to keep depending on it.

REPORT

if ((VENDORED_TOTAL == 0)); then
  echo "None."
  echo
else
  cat <<REPORT
| Tool | Images | HIGH/CRITICAL | Packages |
| ---- | ------ | ------------- | -------- |
${VENDORED_SUMMARY}

${VENDORED_DETAIL}
REPORT
fi

if [[ -n "${SCAN_FAILURES}" ]]; then
  cat <<REPORT
### Scans that did not run

${SCAN_FAILURES}
The counts above are incomplete for these.

REPORT
fi

cat <<REPORT
---

Findings are deduplicated on (CVE, package, owner) across every image and
platform scanned, and the *Images* and *Platforms* columns say where each was
seen. \`python-app-builder\` is built \`FROM\` \`python-app\`, so listing each image
separately would repeat python-app's findings and inflate any total taken across
them; the per-image columns above are deduplicated within each image.

**Unfixed** counts HIGH/CRITICAL findings with no published fix anywhere -
tracked, not actionable by anyone yet.

*Kernel headers* counts findings in ${IGNORE_PKGS// /, }, held out of the other
columns. Ubuntu records every kernel CVE against that package, but it ships
header files rather than a kernel, and a container runs the host's kernel - so
those findings are not reachable in these images. Set \`IGNORE_PKGS=\` to fold
them back in.

Reproduce locally with \`make scan-images\`.

<!-- scan-state:${STATE_NOW} -->
REPORT

if [[ -n "${SCAN_FAILURES}" ]]; then
  echo "One or more scans failed to run - the report is incomplete." >&2
  exit 1
fi
