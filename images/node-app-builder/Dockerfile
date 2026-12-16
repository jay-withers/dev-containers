# Built FROM node-app at the same version. CI and cd-publish always pass BASE_IMAGE explicitly.
ARG BASE_IMAGE="ghcr.io/jay-withers/dev-containers/node-app:latest@sha256:a0c4bde451c16d6a34d97407e3d4b7b656fc4b50c57c6568f68172e99bb8b815"

# npm is copied from the official image at node-app's tag: keep the two tags equal.
FROM node:26.15.0-bookworm-slim@sha256:4a5807762790d6e489c993634938788d597859e636be4c5219f4f3690119ba2f AS node

FROM ${BASE_IMAGE}

# Nothing from this stage ships but what an app copies out.
# hadolint ignore=DL3002
USER 0

COPY --from=node /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
    && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx

# A build installs dev dependencies too: an app's typecheck and tests run here.
ENV NODE_ENV=development \
    NPM_CONFIG_UPDATE_NOTIFIER=false \
    NPM_CONFIG_FUND=false
