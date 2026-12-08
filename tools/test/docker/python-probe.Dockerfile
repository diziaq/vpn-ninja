# Ubuntu 24.04 with python3 and curl (nothing else), for tools/test/test-probe-py.sh: the Linux run of the probe
# package and its throwaway Xray server both run in containers of this image.
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -q \
 && apt-get install -y -q --no-install-recommends ca-certificates curl python3 procps \
 && rm -rf /var/lib/apt/lists/*
