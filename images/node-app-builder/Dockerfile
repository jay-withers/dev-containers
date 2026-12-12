# Built FROM node-app at the same version. CI and cd-publish always pass BASE_IMAGE explicitly.
ARG BASE_IMAGE="ghcr.io/jay-withers/dev-containers/node-app:latest@sha256:b1ffdd64ec35e9715d5c0a6a5d937a12518bdbde977de61ea13df88ee3b70721"

# npm is copied from the official image at node-app's tag: keep the two tags equal.
FROM node:26.13.1-bookworm-slim@sha256:0042e17d232a87a2cd485be1da7900fca4d10a4ad11b29e9285da1d2e54798c9 AS node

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
