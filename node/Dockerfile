# syntax=docker/dockerfile:1
FROM debian:13-slim

ARG OPENNEBULA_VERSION=7.4
ARG DEBIAN_RELEASE=13

ENV DEBIAN_FRONTEND=noninteractive \
    ONE_VERSION=${OPENNEBULA_VERSION}

LABEL org.opencontainers.image.description="OpenNebula 7.4 lab KVM node: libvirt/QEMU runtime with unique per-container host identity. See CHANGELOG.md in the repository for release notes." \
      org.opencontainers.image.documentation="https://github.com/SergioZ3R0/opennebula-lab/blob/main/CHANGELOG.md"

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        gnupg \
        wget \
        apt-transport-https \
        curl \
        procps \
        openssh-server \
        openssh-client \
        tini \
        iproute2 \
        iputils-ping \
        iputils-tracepath \
        net-tools \
        netcat-openbsd \
        dnsutils \
        traceroute \
        mtr-tiny \
        tcpdump \
        lsof \
        psmisc \
        jq \
        less \
        nano \
        tree \
        htop \
        file \
        unzip \
        zip \
        git \
        bash-completion \
        iptables \
        sudo \
        ruby \
        ruby-webrick \
        bc \
        gawk \
        netbase \
        dbus \
    && mkdir -p /etc/apt/keyrings \
    && wget -q -O- https://downloads.opennebula.io/repo/repo2.key \
        | gpg --dearmor --yes --output /etc/apt/keyrings/opennebula.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/opennebula.gpg] https://downloads.opennebula.io/repo/${OPENNEBULA_VERSION}/Debian/${DEBIAN_RELEASE} stable opennebula" \
        > /etc/apt/sources.list.d/opennebula.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        opennebula-node-kvm \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/* \
        /usr/share/doc/* /usr/share/man/* /usr/share/locale/* \
        /etc/ssh/ssh_host_* \
    && mkdir -p /run/sshd

COPY entrypoint.sh /entrypoint.sh
COPY motd /etc/motd
RUN chmod +x /entrypoint.sh \
    && echo '[ -r /etc/bash_completion ] && . /etc/bash_completion' >> /etc/bash.bashrc \
    && echo 'alias ll="ls -alF"' >> /root/.bashrc \
    && echo 'alias ll="ls -alF"' >> /home/oneadmin/.bashrc 2>/dev/null || true \
    && chown oneadmin:oneadmin /home/oneadmin/.bashrc 2>/dev/null || true

# libvirt/qemu debug-friendly logging to stdout
ENV LIBVIRT_LOG_FILTERS="1:libvirt 1:qemu" \
    LIBVIRT_LOG_OUTPUTS="1:stderr"

ENTRYPOINT ["/usr/bin/tini", "--", "/entrypoint.sh"]
