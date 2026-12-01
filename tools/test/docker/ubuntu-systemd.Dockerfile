# Ubuntu 24.04 with systemd as PID 1, for testing the server scripts (tools/test/test-server-scripts.sh).
# Close to a fresh VPS image: systemd, OpenSSH server, iptables for ufw, no hardening applied.
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -q \
 && apt-get install -y -q --no-install-recommends systemd systemd-sysv dbus openssh-server iproute2 iptables \
      procps ca-certificates curl python3 kmod cron logrotate rsyslog \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /root/.ssh && chmod 700 /root/.ssh \
 && printf 'PasswordAuthentication yes\nPermitRootLogin yes\n' >> /etc/ssh/sshd_config
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
