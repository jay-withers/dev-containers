# Built FROM node-app at the same version. CI and cd-publish always pass BASE_IMAGE explicitly.
ARG BASE_IMAGE="ghcr.io/jay-withers/dev-containers/node-app:latest@sha256:17679bdc8ec5ab74ad29d280ccf26de69d4a7d178880e98e5224aded13786287"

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
