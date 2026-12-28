# Dev Containers

The container images the jay-withers apps build from and deploy with, published as multi-arch (`linux/amd64` and `linux/arm64`) manifests to the GitHub Container Registry.

The repo is named for what it used to hold as well: VS Code dev container images (`base`, `terraform`, `k8s`) that every repo developed in. Those are retired. Each repo now pins its own tools in a `mise.toml`, installed locally after [jay-withers/toolchain](https://github.com/jay-withers/toolchain)'s setup and in CI by the shared workflows. Their last published versions stay in GHCR until deleted by hand; nothing here builds, scans or prunes them any more.

## Runtime images

Three pairs are the bases the apps on the shared Container Apps environment build `FROM` (a runtime and a builder for Python, and the same for .NET and for TypeScript/Node), and `placeholder` is what an app's Terraform first creates its container app with. They share one pipeline: publishing, scanning, a weekly rebuild and pruning.

| Image                | Registry path                                           | Contents                                                                                     |
| -------------------- | ------------------------------------------------------- | -------------------------------------------------------------------------------------------- |
| `python-app`         | `ghcr.io/jay-withers/dev-containers/python-app`         | `python:3.15-slim-bookworm`, Debian security updates applied, pip removed, non-root uid 10001, `/app/.venv/bin` on `PATH` |
| `python-app-builder` | `ghcr.io/jay-withers/dev-containers/python-app-builder` | + uv and git, running as root, with uv set never to download its own Python                  |
| `dotnet-app`         | `ghcr.io/jay-withers/dev-containers/dotnet-app`         | `mcr.microsoft.com/dotnet/aspnet:11.0.1-resolute` (the ASP.NET Core and .NET runtimes, no SDK), Ubuntu security updates applied, non-root uid 10001 |
| `dotnet-app-builder` | `ghcr.io/jay-withers/dev-containers/dotnet-app-builder` | + the .NET SDK, copied from `mcr.microsoft.com/dotnet/sdk:11.0.101-resolute`, running as root |
| `node-app`           | `ghcr.io/jay-withers/dev-containers/node-app`           | `node:26.13.1-bookworm-slim` with npm, npx, corepack and yarn removed, Debian security updates applied, `NODE_ENV=production`, non-root uid 10001 |
| `node-app-builder`   | `ghcr.io/jay-withers/dev-containers/node-app-builder`   | + npm (that Node release's own, copied from the same official image), running as root, `NODE_ENV=development` |
| `placeholder`        | `ghcr.io/jay-withers/dev-containers/placeholder`        | A static Go server on `alpine` answering 200 on every path on `$PORT` (default 8080), non-root uid 10001 |

`python-app-builder` is built `FROM` `python-app` at the same version in the same publish, so a venv built in one runs in the other on the same interpreter. A venv is bound to the minor version that created it. Pin both at the **same version**:

```dockerfile
FROM ghcr.io/jay-withers/dev-containers/python-app-builder:v1.2.3@sha256:... AS builder
COPY pyproject.toml uv.lock ./
RUN --mount=type=cache,target=/root/.cache/uv uv sync --frozen --no-install-project --no-dev --no-editable
COPY src ./src
RUN --mount=type=cache,target=/root/.cache/uv uv sync --frozen --no-dev --no-editable

FROM ghcr.io/jay-withers/dev-containers/python-app:v1.2.3@sha256:...
LABEL org.opencontainers.image.source="https://github.com/jay-withers/<app>"
COPY --from=builder --chown=10001:10001 /app/.venv /app/.venv
ENTRYPOINT ["<console-script>"]
```

`dotnet-app-builder` is the same arrangement for a .NET app: built `FROM` `dotnet-app` at the same version, with the SDK copied in, so an app builds against the exact runtime and OS it runs on. Its smoke test fails if the SDK brings a second .NET runtime, which is how the `aspnet` and `sdk` tags drifting apart shows. Its SDK should be the one the app's `mise.toml` pins, since CI tests on that. Pin both at the **same version**:

```dockerfile
FROM ghcr.io/jay-withers/dev-containers/dotnet-app-builder:v1.2.3@sha256:... AS builder
WORKDIR /src
COPY . .
RUN dotnet restore --locked-mode && dotnet publish src/<App> -c Release --no-restore -o /out

FROM ghcr.io/jay-withers/dev-containers/dotnet-app:v1.2.3@sha256:...
LABEL org.opencontainers.image.source="https://github.com/jay-withers/<app>"
COPY --from=builder --chown=10001:10001 /out /app
ENTRYPOINT ["dotnet", "/app/<App>.dll"]
```

`dotnet-app` is Ubuntu, not Microsoft's chiseled or distroless variant, deliberately: those have no apt, so the rebuild could not apply Ubuntu's fixes between Microsoft's releases. It listens where the base does (`ASPNETCORE_HTTP_PORTS=8080`), and replaces the base's own `app` user (uid 1654) with uid 10001, setting `APP_UID` to match.

`node-app-builder` is the same again for a TypeScript/Node app: built `FROM` `node-app` at the same version, with npm copied back in from the official image at the same tag, so `npm ci` runs on the Node and OS the app ships on. Node runs the app's `.ts` sources directly (type stripping; the smoke test checks it), so there is no build output: copy the sources and the production `node_modules` across. Its Node should be the one the app's `mise.toml` pins, since CI tests on that. Pin both at the **same version**:

```dockerfile
FROM ghcr.io/jay-withers/dev-containers/node-app-builder:v1.2.3@sha256:... AS builder
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts

FROM ghcr.io/jay-withers/dev-containers/node-app:v1.2.3@sha256:...
LABEL org.opencontainers.image.source="https://github.com/jay-withers/<app>"
COPY --from=builder /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src
ENTRYPOINT ["node", "/app/src/main.ts"]
```

An app whose base must be another image copies the binary out instead (`COPY --from=ghcr.io/jay-withers/dev-containers/node-app:v1.2.3@sha256:... /usr/local/bin/node /usr/local/bin/node`): security-testing runs on the ZAP image that way. `node-app` drops the official image's npm, npx, corepack and yarn, which vendor their own dependency trees for Trivy to report and which nothing at runtime needs, and replaces its `node` user (uid 1000) with uid 10001. Debian bookworm, like `python-app` and the ZAP image, so the binary copies across on the same glibc.

The app must set its own `org.opencontainers.image.source` label. The runtime images carry this repo's, and an app image that inherits it is linked to this repository's packages rather than its own.

`apt-get upgrade` in `python-app`, `dotnet-app` and `node-app` re-runs on every publish, because `cd-publish` passes the version as the `REBUILD` build arg. Without that, the weekly rebuild would restore the layer from the GHA cache and republish last week's packages. A fix reaches an app only when that app's Renovate digest PR merges and deploys.

`placeholder` is the image a new app's container app is **created** with, so the first `terraform apply` doesn't depend on a release that doesn't exist yet. Point the container at it, set `PORT` to the ingress target port, and keep the image under `ignore_changes`; the app's own pipeline deploys the real image over it:

```hcl
container {
  image = "ghcr.io/jay-withers/dev-containers/placeholder:latest"
  env {
    name  = "PORT"
    value = local.target_port
  }
}
lifecycle {
  ignore_changes = [template[0].container[0].image]
}
```

`latest`, unlike every other reference to these images: `schedule-prune` deletes all but the last ten releases and never `latest`, so a pinned version would vanish from under the next new app, and the usual case against a moving tag (a re-push deploys nothing) can't apply to an image only ever pulled at create. Set `args`, never `command`: a `command` replaces the placeholder's entrypoint.

It answers 200 on every path, so the app's own probes (`/healthz`, `/api/health`) pass before its first release. It ignores any `args`, and in a Container Apps job it exits 0 straight away, so the same image seeds an app's jobs too.

## Prerequisites (for local use)

- [Docker](https://www.docker.com/get-started/) installed and running
- An `amd64` or `arm64` host — `make build` builds for the host architecture, which BuildKit reports to the Dockerfiles as `TARGETARCH`

## Repository layout

```text
images/
  python-app/            # runtime base for the Python apps
  python-app-builder/    # FROM python-app + uv, for an app's builder stage
  dotnet-app/            # runtime base for the .NET apps
  dotnet-app-builder/    # FROM dotnet-app + the .NET SDK, for an app's build stage
  node-app/              # runtime base for the TypeScript/Node apps
  node-app-builder/      # FROM node-app + npm, for an app's build stage
  placeholder/           # first-revision image for a new container app
mise.toml                # pinned tools for working on this repo (python, pre-commit, shellcheck)
.pre-commit-config.yaml  # pre-commit hooks (+ .gitleaks.toml, commitlint.config.js)
scripts/                 # smoke tests, plus scheduled repo admin (GHCR pruning, image scanning)
Makefile                 # setup / lint / build / smoke-test targets (run `make help`)
```

## Pinning and patching

Each root image's `FROM` is pinned by digest, and Renovate bumps it. On top of that, `python-app`, `dotnet-app` and `node-app` run `apt-get upgrade` and `placeholder` runs `apk upgrade`, both behind the `REBUILD` build arg, so every publish (the weekly one included) picks up the distribution's current security fixes. That part is deliberately not reproducible: an unpinned, un-upgraded package would stay at whatever the upstream base was built with. `python-app-builder` adds uv, copied from Astral's image pinned by version and digest, and git (for uv's `git+https` dependencies such as appkit), installed unpinned like python-app's upgrades. `dotnet-app-builder` adds the SDK, copied from Microsoft's SDK image pinned by version and digest.

## Pre-commit hooks

This repo's own hooks (defined in [.pre-commit-config.yaml](.pre-commit-config.yaml)) run on every commit:

| Hook                   | What it checks                                                                                |
| ---------------------- | --------------------------------------------------------------------------------------------- |
| `gitleaks`             | Secret scanning                                                                               |
| `actionlint`           | GitHub Actions workflow linting                                                               |
| `zizmor`               | GitHub Actions security checks (rules turned off in `.github/zizmor.yml`)                     |
| `check-renovate`       | Renovate config validity                                                                      |
| `hadolint`             | Dockerfile linting (the binary pinned in `mise.toml`, so no Docker daemon needed)             |
| `commitlint`           | Conventional commit message format (commit-msg stage)                                         |
| Standard hooks         | Trailing whitespace, EOF newline, YAML/JSON validity and JSON formatting, merge conflicts, large files, line endings, submodules, and `no-commit-to-branch` (no direct commits to `main`) |

Install the tools (`mise.toml`) and hooks, and run them, via the [Makefile](Makefile):

```sh
make install # mise install, then install the pre-commit git hooks
make lint    # run all hooks against every file
make test    # run the script tests (scripts/test-prune-packages.sh, stubbed gh and curl)
```

## Smoke tests

Each image declares the commands that prove its tooling works in `images/<name>/smoke-tests` — one shell command per line, `#` comments allowed. [scripts/smoke-test.sh](scripts/smoke-test.sh) runs them inside the built image, and CI calls the same script, so what runs locally and what runs in CI cannot drift:

```sh
make build       # build the images first
make smoke-test  # run every image's smoke tests against the local builds

./scripts/smoke-test.sh python-app                                # one image, local tag
./scripts/smoke-test.sh python-app ghcr.io/o/r/python-app:v1.2.3  # one image, explicit ref
ARCH=arm64 ./scripts/smoke-test.sh python-app                     # also assert the image's architecture
```

Each list holds **only what that image adds**: every image is smoke-tested by the job that builds it, so a failure names the image that actually broke and leaf images never re-test the base tooling they inherit. Images and their lists are discovered from `images/`, so a new image needs no change to the script or the workflow — just its `Dockerfile` and its `smoke-tests`. A missing `smoke-tests` file fails rather than passing silently, since an untested image would otherwise look identical to a passing one.

## CI

| Workflow               | When it runs                                    | What it does                                                                                                                                                                                                                                                                                      |
| ---------------------- | ----------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `ci-pre-commit`        | Every PR to `main`                              | Installs all tools and runs `pre-commit run --all-files` to validate hooks                                                                                                                                                                                                                        |
| `ci-container-build`   | PRs that change `images/**`                     | Builds the root images (python-app, dotnet-app, node-app, placeholder), then each leaf FROM its parent (python-app-builder, dotnet-app-builder, node-app-builder), for `linux/amd64` and `linux/arm64` on native runners, smoke-testing each image on each architecture in the job that builds it |
| `ci-codeql`            | PRs, merges to `main`, Mondays 03:17 UTC        | CodeQL code scanning of the workflows; findings go to Security → Code scanning and never fail the job                                                                                                                                                                                             |
| `cd-tag`               | Every merge to `main`                           | Bumps the semver tag and cuts a GitHub release via the shared template, then calls `cd-publish`                                                                                                                                                                                                   |
| `cd-publish`           | Called by `cd-tag`/`schedule-weekly`, or manual | Checks out the tag, builds each image per architecture on a native runner, and merges the digests into one multi-arch manifest per image, published as that version and then — once the registry confirms it lists both architectures — as `latest`                                               |
| `schedule-weekly`      | Mondays 06:00 UTC, or run manually              | Bumps the patch version from the latest release and publishes it (new tag + `latest`) for OS patches                                                                                                                                                                                              |
| `schedule-patch-check` | Daily 05:00 UTC except Monday, or manual        | Scans `python-app:latest`, `dotnet-app:latest` and `node-app:latest` for fixable HIGH/CRITICAL OS findings (what each app's Trivy gate fails on) and dispatches `schedule-weekly` early when it finds one                                                                                         |
| `cd-scan`              | Last stage of `cd-publish`, or manual           | Scans the images just published for known vulnerabilities and reports the findings (see below)                                                                                                                                                                                                    |
| `schedule-prune`       | Mondays 08:00 UTC, or run manually              | Prunes old image versions and spent CI PR tags from GHCR (see below)                                                                                                                                                                                                                              |

## Vulnerability scanning

`cd-scan` runs [Trivy](https://trivy.dev/) via [scripts/scan-images.sh](scripts/scan-images.sh) as the **last stage of `cd-publish`**, against the version that was just published. It scans the multi-arch manifest for both `linux/amd64` and `linux/arm64`, reading each platform's layers straight out of the registry, so both architectures are covered from one runner with nothing emulated and nothing executed.

Scanning at publish time rather than on a timer means every report describes an exact, immutable version tag rather than whatever `latest` pointed at when a schedule fired, and every release is covered — including a mid-week Renovate tool bump, which a weekly scan would not report until the following Monday. Because `schedule-weekly` publishes a rebuild every Monday, a report still arrives at least weekly in a week with no merges. `cd-scan` is also callable on its own via `workflow_dispatch` with a `tag` input, to scan any published tag without republishing anything.

It is the final job in the publish run and gates nothing: every image is tagged and pullable before it starts, so a red `scan` job means the report failed, never that the release did.

**It reports; it never fails on a finding.** Nothing here is gated on a CVE, so a disclosure can't block a publish or stall a Renovate auto-merge. That is a deliberate trade: the fix for a finding is a package upgrade or a base refresh, and a red build wouldn't produce either. A scan that *fails to run* does fail the job, because an incomplete report otherwise reads as "nothing found".

The report goes two places:

- the **workflow run summary**, in full
- a **tracked GitHub issue** labelled `vulnerability-report`, which is what reaches your inbox. The first run assigns the issue to the repo owner, which is what subscribes you. Close the issue and the next run opens a fresh one — no secrets, no SMTP configuration.

GitHub emails subscribers on new issues and new comments, but *not* on body edits, and that split is what the workflow is built around:

- the **issue body** always holds the full report, refreshed every run. It is also where the next run reads the previous state from.
- the **comment** is the notification, so it carries a short digest — the headline, what changed since last time, and the per-image summary — rather than the whole report. Mail clients don't collapse `<details>`, so commenting the full report means posting every CVE table into your inbox.
- the **issue title** carries the numbers (`… — 5 to fix, 2 new`), because the title is the subject line of every notification the issue sends. The issue is always looked up by label, never by title, so it is free to change.
- a run where **nothing appeared and nothing cleared posts no comment at all** — it updates the body silently. An email therefore means something actually moved. A failed scan always comments, since incomplete numbers are worth knowing about.

That matters more than it sounds: `cd-scan` runs on every publish, not just the weekly one, so before this the average Renovate merge generated a report email identical to the last.

To get the email, GitHub notifications for **Issues** must be enabled on your account (Settings → Notifications → Subscriptions), which is the default for issues you're assigned to or participating in.

The report is organised by **what would fix each finding**, because that is the only thing a reader can act on:

- **Fixable by a rebuild** — findings in OS packages. `python-app`, `dotnet-app` and `node-app` run `apt-get upgrade` and `placeholder` `apk upgrade`, so the next publish clears them. This is the headline, because it is the only bucket that can reach zero. Rows are grouped by CVE rather than by package: one gnupg advisory is recorded against ten binary packages, and ten rows saying "apt upgrade" read no differently from one.
- **Vendored in pinned tool releases** — findings in Go modules compiled into a downloaded binary, or in the Python and npm trees a tool ships alongside itself. Nothing in this repo patches those; the artifact has to be rebuilt by its author. They are grouped by the tool that carries them, out of the headline, because the useful signal is *which* tool is dragging in risk — a tool that stays vulnerable long enough is a decision about whether to keep depending on it, not a number to drive to zero.

Every finding is attributed to the artifact that owns it — `/usr/local/bin/placeholder`, `/bin/uv`, `debian 12.x` — rather than left as a bare package name, since a `stdlib` finding is unactionable until you know which binary it came from. Trivy supplies this (the result target for a Go binary, `PkgPath` for a Python or npm package), so it is derived rather than maintained in a table, and a new tool or image needs no change to the script.

Detail tables are global, not per-image, with an *Images* column. `python-app-builder` is built `FROM` `python-app`, so per-image tables would repeat python-app's findings in the builder and any total across them would count the same finding twice. Findings are deduplicated on (CVE, package, owner) — the same CVE in two different binaries is two things to fix, but the same finding on both architectures is one finding seen twice — and the *Platforms* column shows where each was seen. Only HIGH/CRITICAL findings with a published fix are tabled; everything else is summarised numerically, because tabling several thousand MEDIUMs makes a report nobody reads. Tables are capped at `MAX_ROWS` (200), set above what these images actually carry, and the remainder is reported as a count rather than dropped silently.

Each report ends with a hidden `scan-state` marker listing what it found. The next run reads it back out of the issue body and leads with **what changed** — what appeared, what cleared — instead of restating the same totals every week. The state travels inside the report itself, so there is no separate store to keep in step; a missing or unreadable marker just means that run is a baseline.

### Kernel headers

Debian records every kernel CVE against `linux-libc-dev`, which on these bases accounts for the large majority of HIGH/CRITICAL findings. That package ships header files, not a kernel — a container uses the host's kernel — so none of those findings is reachable in these images. They are counted in their own column and excluded from the others rather than silently dropped. `IGNORE_PKGS` holds the list; set `IGNORE_PKGS=` to fold them back into the headline.

### Reading a finding

Fixable findings in these images come from three places, each with a different fix:

- **OS packages.** `python-app`, `dotnet-app` and `node-app` run `apt-get upgrade` (and `placeholder` `apk upgrade`), so these are patched to whatever Debian, Ubuntu (or Alpine) currently ships as of the build — the weekly rebuild, and `schedule-patch-check`'s early one, keep that current. A finding surviving here means the distribution has published no fix, or the fix needs a package added or removed, which `upgrade` won't do.
- **libraries vendored inside a binary** — the Go standard library compiled into `placeholder`'s server, or what is compiled into uv. A newer upstream release (Go for the placeholder build stage, uv for the builder) is what clears these, and Renovate raises those PRs. They are counted separately from the headline rather than presented as a to-do list.
- **kernel headers**, as above — nothing to fix.

Run a scan locally (needs `jq`, plus either `trivy` on `PATH` or Docker — the script falls back to running Trivy from a container):

```sh
make scan-images                                  # report on :latest for both architectures
make scan-images TAG=v1.2.3                       # report on a specific published version
make scan-images PLATFORMS=linux/arm64            # one architecture only
./scripts/scan-images.sh > report.md              # report to a file, progress to the terminal
IGNORE_PKGS= MAX_ROWS=500 make scan-images        # everything, kernel headers included
PREVIOUS_REPORT=old.md make scan-images           # diff against an earlier report
```

The script takes `REPO`, `TAG`, `PLATFORMS`, `IMAGES`, `IGNORE_PKGS`, `MAX_ROWS`, `PREVIOUS_REPORT`, `DIGEST_FILE`, `META_FILE`, and `TRIVY_IMAGE` as environment overrides — see the header of [scripts/scan-images.sh](scripts/scan-images.sh). Images are discovered from the `images/` directory, so a new image is scanned with no change here. The workflow takes the image `tag` as a `workflow_dispatch` input.

Trivy itself is intentionally installed at `latest` rather than pinned: no Renovate manager in this repo bumps an action's version input, so a pin would go stale and quietly stop detecting new CVEs. Each report records the exact Trivy version that produced it.

## Registry retention

Because `schedule-weekly` mints a new patch version every Monday, each package would otherwise gain a version a week indefinitely. `schedule-prune` runs two hours after that publish and prunes the backlog by calling [scripts/prune-packages.sh](scripts/prune-packages.sh), which keeps:

- the **10 most recent release versions** (tags matching `vMAJOR.MINOR.PATCH`) of every image, ordered by semver
- the throwaway **`pr-<run_id>-<arch>` tags** that `ci-container-build` pushes, until they are **7 days old**. They are only needed for the minutes between one CI run's root and leaf jobs, but the age floor means a prune landing mid-run can't pull the root image out from under a leaf job still building `FROM` it
- **every version carrying any other tag** — `latest`, anything applied by hand. Unrecognised tags are never touched
- the **untagged per-architecture child manifests** of each kept version

Everything else goes: release versions past the 10 most recent, expired PR tags, and untagged manifests that no kept version references (the per-architecture children of the versions being deleted, and leftovers from publish runs that pushed by digest and then failed before merging a manifest).

A version is only deleted when *every* tag on it is expendable — GHCR can delete a version but not an individual tag, so a PR build that happens to reproduce a release digest (both tags landing on one version) keeps that version alive until the release itself ages out.

That last point is why this is a script rather than an off-the-shelf "delete untagged versions" action. `cd-publish` pushes each architecture by digest with no tag, so every published version has untagged children in GHCR that its tagged manifest points at — deleting untagged versions indiscriminately breaks multi-arch manifests that are still tagged and in use. The script reads each kept version's children back out of the registry and excludes them, and if any of those manifests can't be read it skips untagged pruning for that image and exits non-zero rather than guessing.

Preview a prune, or run one by hand:

```sh
make prune-packages                            # dry run (the default): report what would be deleted
make prune-packages DRY_RUN=false              # actually delete
make prune-packages KEEP=20 DRY_RUN=false      # keep more history
make prune-packages PR_MAX_AGE_DAYS=1          # sweep PR tags sooner
```

The workflow takes the same `keep`, `pr_max_age_days`, and `dry_run` values as `workflow_dispatch` inputs. Deletion uses the repo's `GITHUB_TOKEN`, which is sufficient for packages scoped to this repo; if that ever stops being true, add a `PACKAGES_TOKEN` secret (a PAT with `delete:packages`) and the workflow uses it instead. A failed delete is retried twice, after 10s and then 30s (`DELETE_RETRY_DELAYS`), because a large backlog means hundreds of DELETEs and GitHub throttles a few of them part-way through. A 404 counts as success, since the version is already gone. A delete that still fails is logged with GitHub's own error message, and the job fails. Note that GitHub refuses to delete any version of a **public** package once it has more than 5,000 downloads. That shows up as one of these failures, and only GitHub support can resolve it. [scripts/test-prune-packages.sh](scripts/test-prune-packages.sh) covers the retry, 404 and failure paths against a stubbed `gh` (`make test`); a pre-commit hook runs it whenever either script changes, so CI does too.

## Dependency updates

[Renovate](https://docs.renovatebot.com/) is configured in [renovate.json](renovate.json) to keep pinned versions up to date automatically. The config extends the shared [`jay-withers/renovate`](https://github.com/jay-withers/renovate) preset (auto-merge policy, weekly schedule, ecosystem grouping/labels). It raises PRs for:

- GitHub Actions (`uses:` pins in workflows)
- Pre-commit hook revisions (`.pre-commit-config.yaml`)
- Dockerfile `FROM` base images
- Tool versions in `mise.toml`

Renovate will auto-approve and auto-merge PRs (squash) once the `ci-pre-commit` and `ci-container-build` workflows pass.

For platform (GitHub-native) auto-merge to engage, the repository must have **Allow auto-merge** enabled and a branch-protection rule on `main` requiring the CI status check. Without a protection rule, GitHub refuses to enable auto-merge and PRs sit until Renovate's next scheduled run. Both are configured for this repo via [jay-withers/github-repos](https://github.com/jay-withers/github-repos)'s Terraform root module (`terraform/ruleset.tf`), which manages branch protection and repo settings across every jay-withers repo.

To enable it, install the [Renovate GitHub App](https://github.com/apps/renovate) on the repository.
