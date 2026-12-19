# Built FROM dotnet-app at the same version. CI and cd-publish always pass BASE_IMAGE explicitly.
ARG BASE_IMAGE="ghcr.io/jay-withers/dev-containers/dotnet-app:latest@sha256:6f1c1a3cca4d26a72421860456af0d44e22b3422b3e4ce5e4bb8c2d25802292f"

# Copied in rather than FROM, so this stays dotnet-app underneath; smoke-tests fails on a second runtime.
FROM mcr.microsoft.com/dotnet/sdk:11.0.101-resolute@sha256:6a14ece77c00a311b43289dd63ba7ae5aec70242374648fb9c32e629a1434f7d AS sdk

FROM ${BASE_IMAGE}

# Nothing from this stage ships but the published output.
# hadolint ignore=DL3002
USER 0

COPY --from=sdk /usr/share/dotnet /usr/share/dotnet

ENV DOTNET_NOLOGO=1 \
    DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1 \
    DOTNET_GENERATE_ASPNET_CERTIFICATE=false \
    NUGET_XMLDOC_MODE=skip
