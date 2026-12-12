# Built FROM dotnet-app at the same version. CI and cd-publish always pass BASE_IMAGE explicitly.
ARG BASE_IMAGE="ghcr.io/jay-withers/dev-containers/dotnet-app:latest@sha256:bea79b459dc9127c01825a7705f80c04bf99d0b6610fba2c0bceef1315e754e0"

# Copied in rather than FROM, so this stays dotnet-app underneath; smoke-tests fails on a second runtime.
FROM mcr.microsoft.com/dotnet/sdk:11.0.100-resolute@sha256:2794448a07118a6eaf00f29ab5d2bf44928517ce5ff86505a63a69230374f599 AS sdk

FROM ${BASE_IMAGE}

# Nothing from this stage ships but the published output.
# hadolint ignore=DL3002
USER 0

COPY --from=sdk /usr/share/dotnet /usr/share/dotnet

ENV DOTNET_NOLOGO=1 \
    DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1 \
    DOTNET_GENERATE_ASPNET_CERTIFICATE=false \
    NUGET_XMLDOC_MODE=skip
