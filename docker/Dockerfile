# SECS toolbox image.
#
# A Kali rolling container that carries the full toolchain this repository
# catalogues, plus the shell ergonomics a security engineer needs. The tool list
# itself is NOT duplicated here: the build runs the repository's own
# `make install-all`, so the image and the host installer stay in sync.
#
# The image is built as root (package installation) and then drops to an
# unprivileged `analyst` account whose uid/gid mirror the host user, so files
# written into the bind-mounted repo keep host ownership. `analyst` gets
# passwordless sudo, because a good part of the documented workflow
# (`sudo apt install`, `sudo tcpdump`, ...) assumes it is available.

FROM kalilinux/kali-rolling:latest

ARG HOST_UID=1000
ARG HOST_GID=1000
# Extra Makefile WITH= items baked at build time, e.g. --build-arg SECS_WITH=metasploit
ARG SECS_WITH=""

# Optional egress proxy. Some vendor repositories (GitHub raw, cloud CLIs, pip
# indexes) are only reachable through one on a filtered network; apt, pipx, go
# and the vendor installers all honour these. `make build PROXY=host:port` passes
# them, and they are cleared from the layer history by nothing - a proxy baked
# into the image env is fine and is overridden per run by the compose file.
ARG http_proxy=""
ARG https_proxy=""
ARG no_proxy="localhost,127.0.0.1,::1"
ENV http_proxy=${http_proxy} \
    https_proxy=${https_proxy} \
    no_proxy=${no_proxy}

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    PIPX_HOME=/opt/pipx \
    PIPX_BIN_DIR=/usr/local/bin \
    GOPATH=/opt/go \
    GOBIN=/usr/local/bin \
    VISUAL=vim \
    EDITOR=vim \
    PAGER=less

# --- base system -----------------------------------------------------------
# git/curl for the install recipes, xauth+libgl for X11-forwarded GUI tools,
# qemu-utils to inspect the lab disk images under dist/, zsh/tmux for the shell.
# Kali rolls through geo-mirrors and a slow one fails the whole build, so every
# apt call gets retries and a bounded timeout. The config file carries the same
# settings into the toolchain layer, where the Makefile calls apt itself.
RUN set -eux; \
    printf 'Acquire::Retries "5";\nAcquire::http::Timeout "30";\nAcquire::https::Timeout "30";\nAcquire::ForceIPv4 "true";\n' \
        > /etc/apt/apt.conf.d/80-retries

RUN set -eux; \
    retry() { n=0; until "$@"; do n=$((n + 1)); \
        if [ "$n" -ge 5 ]; then echo "giving up after $n attempts: $*" >&2; return 1; fi; \
        echo "attempt $n failed, retrying: $*" >&2; sleep 10; done; }; \
    retry apt-get update; \
    retry apt-get -y --fix-missing full-upgrade; \
    retry apt-get -y --no-install-recommends --fix-missing install \
        ca-certificates curl wget git make sudo \
        tmux zsh vim less jq unzip xz-utils file tree ripgrep \
        procps psmisc iproute2 iputils-ping dnsutils netcat-openbsd socat \
        python3 python3-venv python3-pip pipx golang default-jdk \
        x11-utils xauth libgl1 libglib2.0-0 dbus-x11 fonts-dejavu-core \
        qemu-utils; \
    rm -rf /var/lib/apt/lists/*

# --- toolchain -------------------------------------------------------------
# Build context is the repo root; only the Makefile-driven pieces are copied.
COPY .dockerignore Makefile /opt/secs-build/

# The catalog comes from the Makefile, so there is one list of record. It goes to
# apt in slices rather than one call: a layer is committed only when it ends, so
# a single 80-package layer loses everything on interruption. The apt archive
# cache mount survives between attempts, which makes a retry pick up the packages
# already downloaded. `make install-all` afterwards finds everything present and
# is left with the pipx, go, Metasploit and NetExec parts.
COPY docker/install-pkgs.sh /usr/local/bin/install-pkgs
RUN chmod 0755 /usr/local/bin/install-pkgs

RUN --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    --mount=type=cache,target=/var/cache/apt,sharing=locked \
    set -eux; apt-get update

RUN --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    --mount=type=cache,target=/var/cache/apt,sharing=locked \
    install-pkgs 1 15
RUN --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    --mount=type=cache,target=/var/cache/apt,sharing=locked \
    install-pkgs 16 30
RUN --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    --mount=type=cache,target=/var/cache/apt,sharing=locked \
    install-pkgs 31 45
RUN --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    --mount=type=cache,target=/var/cache/apt,sharing=locked \
    install-pkgs 46 60
RUN --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    --mount=type=cache,target=/var/cache/apt,sharing=locked \
    install-pkgs 61 99

RUN set -eux; \
    cd /opt/secs-build; \
    make install-all WITH="$(echo ${SECS_WITH} | tr ',' ' ')"; \
    apt-get -y --fix-broken --fix-missing install; \
    rm -rf /var/lib/apt/lists/* /tmp/secs-make.log

# OpenCL runtime so hashcat has a device at all. The GPU itself only appears when
# compose.gpu.yaml is in play (`make gpu-shell`); without it hashcat falls back to
# these CPU/ICD devices rather than erroring out.
RUN set -eux; \
    apt-get update; \
    apt-get -y --no-install-recommends install pocl-opencl-icd || true; \
    apt-get -y --no-install-recommends install intel-opencl-icd || true; \
    rm -rf /var/lib/apt/lists/*

# Wordlist seed area (a named volume is mounted over it at run time).
# Docker *client* only. Kali's docker.io brings dockerd and no CLI binary, and the
# daemon lives on the host anyway - the compose.docker.yaml overlay mounts its
# socket. The static upstream build is the only packaging that ships the CLI.
ARG DOCKER_CLI_VERSION=28.5.2
RUN set -eux; \
    base="https://download.docker.com/linux/static/stable/x86_64"; \
    tmp="$(mktemp -d)"; \
    if ! curl -fsSL "$base/docker-${DOCKER_CLI_VERSION}.tgz" -o "$tmp/docker.tgz"; then \
        echo "version ${DOCKER_CLI_VERSION} unavailable, falling back to 27.5.1" >&2; \
        curl -fsSL "$base/docker-27.5.1.tgz" -o "$tmp/docker.tgz"; \
    fi; \
    tar -xzf "$tmp/docker.tgz" -C "$tmp" --strip-components=1; \
    install -m 0755 "$tmp/docker" /usr/local/bin/docker; \
    if [ -f "$tmp/docker-compose" ]; then install -m 0755 "$tmp/docker-compose" /usr/local/bin/docker-compose; fi; \
    rm -rf "$tmp"; \
    docker --version

# Wordlist seed area (a named volume is mounted over it at run time).
RUN set -eux; \
    mkdir -p /opt/wordlists; \
    for f in /usr/share/wordlists/rockyou.txt /usr/share/wordlists/rockyou.txt.gz; do \
        [ -e "$f" ] && cp -a "$f" /opt/wordlists/ || true; done; \
    cat > /opt/wordlists/README <<'EOF'
Drop extra wordlists here. This directory is a persistent volume, so files stay
between container runs. The image-seeded copy is a starting point only; the full
SecLists tree is at /usr/share/seclists and /usr/share/wordlists.
EOF

# --- unprivileged operator account ----------------------------------------
RUN set -eux; \
    if getent group "${HOST_GID}" >/dev/null; then \
        grp="$(getent group "${HOST_GID}" | cut -d: -f1)"; \
    else \
        groupadd -g "${HOST_GID}" analyst; grp=analyst; \
    fi; \
    if getent passwd "${HOST_UID}" >/dev/null; then \
        usr="$(getent passwd "${HOST_UID}" | cut -d: -f1)"; \
        if [ "$usr" != analyst ]; then \
            usermod -l analyst -d /home/analyst -m -g "$grp" -s /usr/bin/zsh "$usr"; \
        fi; \
    else \
        useradd -m -u "${HOST_UID}" -g "$grp" -s /usr/bin/zsh analyst; \
    fi; \
    usermod -aG sudo analyst; \
    printf 'analyst ALL=(ALL) NOPASSWD:ALL\n' > /etc/sudoers.d/90-secs-analyst; \
    chmod 0440 /etc/sudoers.d/90-secs-analyst; \
    chown -R analyst:"$grp" /home/analyst

# --- shell ergonomics ------------------------------------------------------
COPY docker/entrypoint.sh /usr/local/bin/secs-entrypoint
COPY docker/zshrc /home/analyst/.zshrc
COPY docker/profile.sh /etc/profile.d/10-secs.sh
RUN set -eux; \
    chmod 0755 /usr/local/bin/secs-entrypoint; \
    chmod 0644 /etc/profile.d/10-secs.sh; \
    chown analyst /home/analyst/.zshrc; \
    printf 'source /etc/profile.d/10-secs.sh\n' >> /root/.bashrc; \
    printf 'source /etc/profile.d/10-secs.sh\n' >> /etc/bash.bashrc

# Metasploit's database helper wants a postgres cluster; initialize the layout
# once so the first analyst `msfdb init` inside the container is quick.
RUN set -eux; \
    mkdir -p /var/lib/postgresql /var/log/postgresql /opt/go/bin; \
    chown -R postgres:postgres /var/lib/postgresql /var/log/postgresql 2>/dev/null || true

WORKDIR /secs
ENV HOME=/home/analyst

# Starts as root only to raise the ambient capability set and drop to `analyst`;
# see docker/entrypoint.sh for why a non-root start cannot do it alone.
ENTRYPOINT ["/usr/local/bin/secs-entrypoint"]
CMD ["zsh"]
