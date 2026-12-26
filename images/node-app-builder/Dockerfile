# Built FROM node-app at the same version. CI and cd-publish always pass BASE_IMAGE explicitly.
ARG BASE_IMAGE="ghcr.io/jay-withers/dev-containers/node-app:latest@sha256:10f3d910fe6b3b87bfb359443c5e8e10295ebf89b88756ace72343d4b691eaca"

# npm is copied from the official image at node-app's tag: keep the two tags equal.
FROM node:26.15.1-bookworm-slim@sha256:91800df00693b328158b9ed5ed77eb28d63afdba500fed37789eed57dc17e214 AS node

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
