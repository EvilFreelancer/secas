#!/bin/sh
# Install a slice of the toolchain catalog from the Makefile.
#
#   install-pkgs <from> <to>
#
# The catalog is read from `make print-lists`, so the Makefile stays the single
# list of record, and the slice is the line range requested. Names the release
# does not carry are reported and skipped, the same way the per-package installer
# in the Makefile skips them.
#
# Slicing exists because a build that installs all ~80 packages in one layer and
# gets interrupted loses everything: the layer is only committed when it ends.
# One layer per slice means an interruption costs the current slice alone, and
# the apt archive cache mount keeps already-downloaded packages for the retry.
set -eu

from="${1:?usage: install-pkgs <from> <to>}"
to="${2:?usage: install-pkgs <from> <to>}"

pkgs="$(make -s -C /opt/secs-build print-lists | tr ' ' '\n' | sed -n "${from},${to}p")"
[ -n "$pkgs" ] || exit 0

avail=""
missing=""
for p in $pkgs; do
    if apt-cache show "$p" >/dev/null 2>&1; then
        avail="$avail $p"
    else
        missing="$missing $p"
    fi
done
[ -z "$missing" ] || echo "not in this release, skipped:$missing"
[ -n "$avail" ] || exit 0

retry() {
    n=0
    until "$@"; do
        n=$((n + 1))
        if [ "$n" -ge 4 ]; then
            echo "giving up after $n attempts: $*" >&2
            return 1
        fi
        echo "attempt $n failed, retrying: $*" >&2
        sleep 10
    done
}

retry apt-get -y --no-install-recommends --fix-missing install $avail
