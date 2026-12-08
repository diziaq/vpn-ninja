# Ubuntu 24.04 with PowerShell 7 (linux-arm64 tarball, LESSONS L20), curl (also as curl.exe, as the Windows
# scripts call it) and python3, for tools/test/test-ru-probe-windows.sh: both the test Xray server and the
# client side of the Windows package run in containers of this image.
# Build context: a folder holding powershell.tar.gz (the official PowerShell linux-arm64 release).
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -q \
 && apt-get install -y -q --no-install-recommends ca-certificates curl python3 procps libicu74 \
 && rm -rf /var/lib/apt/lists/* \
 && ln -s /usr/bin/curl /usr/local/bin/curl.exe
COPY powershell.tar.gz /tmp/powershell.tar.gz
RUN mkdir -p /opt/pwsh && tar -xzf /tmp/powershell.tar.gz -C /opt/pwsh && rm /tmp/powershell.tar.gz \
 && chmod 755 /opt/pwsh/pwsh && ln -s /opt/pwsh/pwsh /usr/local/bin/pwsh
