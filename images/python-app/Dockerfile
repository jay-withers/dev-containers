# Python app runtime, not a dev container. python-app-builder is built FROM it in the same
# publish, because a venv is bound to the exact interpreter that created it.
FROM python:3.15-slim-bookworm@sha256:703fe652e2a2e47adbeaad9e7513221004a80f013c7c2e01a5ddccf2854c43cc

# Inherited by every app image built FROM this one, so each app must set its own.
LABEL org.opencontainers.image.source="https://github.com/jay-withers/dev-containers"

ENV PATH="/app/.venv/bin:$PATH" \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1

# cd-publish sets this to the version, so the apt layer re-runs instead of restoring last
# week's packages from the GHA cache.
ARG REBUILD=""

# pip goes: it vendors stale certifi and urllib3 that Trivy reports, and apps run from a venv
# built without it. Numeric user: runAsNonRoot resolves it without reading /etc/passwd.
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get upgrade -y --no-install-recommends \
    && rm -rf /var/lib/apt/lists/* \
    && python -m pip uninstall --yes --root-user-action=ignore pip \
    && useradd --system --uid 10001 --create-home --shell /usr/sbin/nologin app

# Created before USER, so /app is root-owned and nothing else under it is writable.
WORKDIR /app

USER 10001
