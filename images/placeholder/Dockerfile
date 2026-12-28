# What an app's Terraform creates its container app with before the first release. It answers
# 200 on every path on $PORT, so the first revision is healthy whatever the probes check.
FROM golang:1.27-alpine@sha256:70bd7ddea8b6cbe5d6943cde279d6b67feb10cc924fb9100d1d8757c1575b280 AS build

WORKDIR /src
COPY main.go .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /placeholder main.go

# Alpine, not scratch: smoke-test.sh runs each image's checks through a shell.
FROM alpine:3.25@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e

LABEL org.opencontainers.image.source="https://github.com/jay-withers/dev-containers"

ARG REBUILD=""

RUN apk upgrade --no-cache \
    && adduser -S -D -H -u 10001 app

COPY --from=build /placeholder /usr/local/bin/placeholder

USER 10001
EXPOSE 8080
# ENTRYPOINT, not CMD: an app's `args` replace CMD but are passed to an ENTRYPOINT, which ignores them.
ENTRYPOINT ["/usr/local/bin/placeholder"]
# temporary: exercises ci-container-build
