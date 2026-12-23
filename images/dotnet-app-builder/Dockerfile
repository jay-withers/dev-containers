# Built FROM dotnet-app at the same version. CI and cd-publish always pass BASE_IMAGE explicitly.
ARG BASE_IMAGE="ghcr.io/jay-withers/dev-containers/dotnet-app:latest@sha256:81698bc041de3a9a88f3e5b52bebcd44fe8d792bd01b6b21f3a0eff9ca439955"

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
