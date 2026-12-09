# Node app runtime, not a dev container. Bookworm for apt and the same glibc as the ZAP
# image, so the node binary copies across as it is.
FROM node:26.13.1-bookworm-slim@sha256:0042e17d232a87a2cd485be1da7900fca4d10a4ad11b29e9285da1d2e54798c9

# Inherited by every app image built FROM this one, so each app must set its own.
LABEL org.opencontainers.image.source="https://github.com/jay-withers/dev-containers"

ENV NODE_ENV=production

# Forces the apt layer past the GHA cache on every publish, as in python-app.
ARG REBUILD=""

# npm, npx, corepack and yarn go: they vendor trees Trivy reports, and nothing installs at runtime.
# uid 10001, numeric, as in python-app.
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get upgrade -y --no-install-recommends \
    && rm -rf /var/lib/apt/lists/* \
    && rm -rf /usr/local/lib/node_modules /opt/yarn-* \
    && rm -f /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack \
        /usr/local/bin/yarn /usr/local/bin/yarnpkg \
    && userdel --remove node \
    && useradd --system --uid 10001 --create-home --shell /usr/sbin/nologin app

# Created before USER, so /app is root-owned and nothing under it is writable.
WORKDIR /app

USER 10001
