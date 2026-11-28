#!/bin/sh
# SECS container entrypoint.
#
# Starts as root only to hand the operator account an *ambient* capability set:
# a non-root process gets an empty effective set from `cap_add` alone, because
# capabilities are only effective for uid 0. setpriv raises the ambient caps and
# then drops to the analyst uid, so the shell - and every tool it starts - keeps
# NET_ADMIN, NET_RAW and SYS_PTRACE while files written into the mounted repo
# stay owned by the host user.
#
# It also prints a short paragraph about the sandbox (mount, capabilities, mount
# of the socket, display, proxy) so the state is stated rather than assumed. No
# check aborts the start: a reduced container is still useful for static work.
set -u

ANALYST=analyst
# setpriv wants the modifier repeated per capability, not once per list.
CAPS="+net_admin,+net_raw,+sys_ptrace"
AGRP="$(id -gn "$ANALYST" 2>/dev/null || echo "$ANALYST")"

state() { printf '  %-22s %s\n' "$1" "$2"; }

drop_privileges() {
    setpriv --reuid="$ANALYST" --regid="$AGRP" --keep-groups \
        --inh-caps "$CAPS" --ambient-caps "$CAPS" \
        env HOME="/home/$ANALYST" USER="$ANALYST" LOGNAME="$ANALYST" SHELL=/usr/bin/zsh \
        "$@" 2>/dev/null \
    || setpriv --reuid="$ANALYST" --regid="$AGRP" --keep-groups \
        env HOME="/home/$ANALYST" USER="$ANALYST" LOGNAME="$ANALYST" SHELL=/usr/bin/zsh \
        "$@"
}

# Everything below runs in the context the operator will get, so the report is
# about the shell, not about this root stub.
as_operator() {
    if [ "$(id -u)" = 0 ]; then drop_privileges "$@"; else "$@"; fi
}

# Capability bits of the operator context: 12 NET_ADMIN, 13 NET_RAW, 19 SYS_PTRACE.
probe_cap() {
    as_operator python3 - "$1" <<'PY' 2>/dev/null
import sys
bit = int(sys.argv[1])
for line in open("/proc/self/status"):
    if line.startswith("CapEff:"):
        sys.exit(0 if int(line.split()[1], 16) & (1 << bit) else 1)
sys.exit(1)
PY
}

if [ -z "${SECS_QUIET:-}" ]; then
echo "SECS toolbox - Kali $(uname -m), $(. /etc/os-release && echo "${VERSION:-rolling}")"
echo

if [ -f /secs/AGENTS.md ]; then
    state "repository" "mounted at /secs"
else
    state "repository" "NOT mounted - /secs is empty, bind-mount the repo"
fi

state "operator" "uid $(id -u "$ANALYST" 2>/dev/null || echo '?') ($ANALYST, host-matching)"

if as_operator sudo -n true 2>/dev/null; then
    state "sudo" "passwordless"
else
    state "sudo" "unavailable"
fi

if probe_cap 13; then
    state "raw sockets" "available (NET_RAW)"
else
    state "raw sockets" "unavailable - no SYN scan, no captures"
fi

if probe_cap 12; then
    state "net admin" "available (NET_ADMIN)"
else
    state "net admin" "absent - no ARP spoof / packet injection"
fi

if probe_cap 19; then
    state "ptrace" "available (SYS_PTRACE) - gdb, strace"
fi

if [ -S /var/run/docker.sock ]; then
    state "docker socket" "mounted"
else
    state "docker socket" "not mounted (compose.docker.yaml adds it)"
fi

if [ -n "${DISPLAY:-}" ] && [ -d /tmp/.X11-unix ]; then
    state "x11" "DISPLAY=${DISPLAY} forwarded"
else
    state "x11" "not forwarded (compose.x11.yaml adds it)"
fi

if [ -n "${http_proxy:-}" ]; then
    state "egress proxy" "${http_proxy} (bypass: ${no_proxy:-none})"
else
    state "egress proxy" "none - direct"
fi

state "evidence" "/secs/engagements/<target>/"
state "wordlists" "/opt/wordlists, /usr/share/seclists"
state "lab" "metasploitable3 runs on the host, reached over 127.0.0.1"
echo
echo "Authorization gate first: AGENTS.md. Everything active needs scope + approval."
echo
fi

# `exec` cannot launch a shell function in dash, so the entrypoint stays a parent
# and returns the child's status. tini is PID 1 here (compose `init: true`), so
# signal handling does not depend on this script exec-ing.
as_operator "$@"
exit $?
