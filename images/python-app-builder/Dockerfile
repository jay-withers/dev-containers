# Built FROM python-app at the same version, so a venv built here runs on the same interpreter.
ARG BASE_IMAGE="ghcr.io/jay-withers/dev-containers/python-app:latest@sha256:c26bab0b1189a9c884ca0459932998db45dbbbb978067fd01e40ca7545244e61"
FROM ${BASE_IMAGE}

# Only this stage runs as root, and nothing from it ships but the venv.
# hadolint ignore=DL3002
USER 0

# UV_PYTHON_DOWNLOADS=never stops uv fetching an interpreter of its own.
COPY --from=ghcr.io/astral-sh/uv:0.13.5@sha256:32a7bb39b496babbd997b0a39a4d66c126bdaf5661b302bf6f06abda8deca6ff /uv /uvx /bin/

# uv fetches `git+https://` dependencies (appkit) with the git CLI.
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get install -y --no-install-recommends git \
    && rm -rf /var/lib/apt/lists/*

# --no-editable belongs on each app's `uv sync`: an editable install links to /app/src, never copied.
ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never
