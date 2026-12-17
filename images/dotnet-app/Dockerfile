# .NET app runtime, not a dev container. Ubuntu rather than chiseled or distroless: those have
# no apt, so security fixes would wait on Microsoft's releases.
FROM mcr.microsoft.com/dotnet/aspnet:11.0.1-resolute@sha256:ec42ae2b180bd5ac1bb71d9aa746edacde13428a75ebc4d859917742a63edc30

# Inherited by every app image built FROM this one, so each app must set its own.
LABEL org.opencontainers.image.source="https://github.com/jay-withers/dev-containers"

# APP_UID is the base image's own name for its non-root user, read by the SDK's tooling.
ENV APP_UID=10001 \
    DOTNET_CLI_TELEMETRY_OPTOUT=1

# Forces the apt layer past the GHA cache on every publish, as in python-app.
ARG REBUILD=""

# uid 10001, numeric, as in python-app; its group matches python-app's.
# pebble is Ubuntu's service manager: unused here, and its Go build fails Trivy's gate.
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get upgrade -y --no-install-recommends \
    && rm -rf /var/lib/apt/lists/* \
    && rm -f /usr/bin/pebble \
    && userdel --remove app \
    && useradd --system --uid 10001 --create-home --shell /usr/sbin/nologin app

# Created before USER, so /app is root-owned and nothing else under it is writable.
WORKDIR /app

USER 10001
