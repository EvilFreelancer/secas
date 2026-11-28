# The toolbox container

The security work of this repository runs inside one container. It carries the
whole toolchain from [security-tools.md](security-tools.md), the repository is
bind-mounted into it, and the agent drives it through the `make` targets below.
The host stays clean: nothing but Docker and QEMU is installed on it, and the
only files the container can touch are the ones in this repository.

This replaces the host installer as the default. `make install` on the host
still works and is the fallback when Docker is unavailable - see
[the fallback](#fallback-installing-on-the-host).

## Why a container

**The suite is large and Kali-specific.** Around 120 packages, most of them
Kali-only. On a Debian or Ubuntu host the installer skips roughly half of the
offensive set because the distro does not ship it. In a Kali container the same
list installs whole, and `make install` keeps its meaning as the list of record.

**It is reproducible and disposable.** A broken toolchain is a rebuild, not a
weekend of `apt` archaeology. `make reset` drops everything the container kept
in its volumes.

**Isolation from the host.** Responder, Bettercap and Metasploit write to their
own filesystem. A hostile sample or a poisoned dependency never touches the
host's Python, Node or shell config.

The container is **not** a security boundary for kernel exploits, and it is not
network-isolated - it sees everything the host sees. Both are intentional, and
both matter for the [scope rules](#what-the-container-does-not-give-you).

## Prerequisites

- Docker Engine with the Compose plugin, and the operator in the `docker` group;
- roughly 20 GB of free disk for the image, plus room for evidence;
- Linux on the host (the container uses host networking, which is why the lab
  and the LAN are reachable from it).

## Getting it up

```bash
make build        # build the image: full toolchain, several minutes
make up           # start it in the background
make shell        # shell in, as the unprivileged analyst user
```

`make up` builds the image first if it is missing. The usual day-to-day form is
`make exec CMD='...'` for a single command, which needs no interactive session.

Two optional privileges are overrides, not defaults:

```bash
make gui-shell    # X11 forwarding for Burp Suite, Ghidra, Cutter, Maltego, Autopsy
make dock-shell   # mount the host docker socket (container-security work, BloodHound CE)
make gpu-shell    # pass /dev/dri through, for hashcat
```

Both also work as knobs on any start, for example `X11=1 make up`.

State is inspectable and reversible.

```bash
make status       # container state, image, volumes
make logs         # container log
make down         # stop it, keep the volumes
make reset        # stop it and delete the volumes
```

## What is inside

| | |
| --- | --- |
| Base | Kali rolling, x86_64 |
| Account | `analyst`, uid/gid mirroring the host user, passwordless `sudo` |
| Working directory | `/secs`, the mounted repository |
| Toolchain | the `OFFENSIVE` and `DEFENSIVE` lists in the [Makefile](../Makefile), plus the `pipx` and `go` tools, Metasploit and NetExec |
| Wordlists | `/opt/wordlists` (volume, seeded), `/usr/share/seclists`, `/usr/share/wordlists` |
| Capabilities | `NET_ADMIN`, `NET_RAW`, `SYS_PTRACE` - raw packets, spoofing, gdb; no `--privileged` |
| Networking | `network_mode: host` |
| GPU | only with `make gpu-shell` (`/dev/dri`); OpenCL ICDs are in the image either way so hashcat also runs on the CPU |

The uid mirroring is why files written into the repository keep your ownership
instead of turning up as `root`. The `sudo` is there because a good part of the
documented workflow assumes it (`sudo tcpdump`, `sudo apt install` to extend the
image at run time). Files you do want root-owned you can create as root.

### Volumes

| Path | Type | Holds |
| --- | --- | --- |
| `/secs` | bind, the repository | skills, docs, evidence, lab disk images |
| `/opt/wordlists` | named volume | wordlists you download or build |
| `/home/analyst/.cache` | named volume | shell history, tool caches |
| `/home/analyst/.local` | named volume | `pip --user` installs, local scripts |
| `/home/analyst/.msf4` | named volume | Metasploit config, loot, workspace state |

Nothing lives only inside the container. Evidence goes to the repository, so it
survives `make reset` and is visible from the host - which is exactly what the
engagement records in `maintaining-engagement-state` need.

## Networking, and the lab

With host networking `127.0.0.1` **inside the container is the host**. That is
what makes the lab work: the Metasploitable 3 VM publishes its services on the
host loopback, so the container attacks it over `127.0.0.1:<forward>` without
any extra plumbing, and reverse shells from the guest reach the container
directly.

The VM itself runs on the **host**, not in the container - QEMU is not in the
image, only `qemu-utils` for inspecting the disk under `dist/`. Start and stop it
from the host with `make vm-run` / `make vm-stop`, then do the work inside the
container. The lab guide is [metasploitable3.md](metasploitable3.md).

The same host networking means the container reaches the LAN as the host does,
including its default route. Scans, poisoning and spoofing behave the way they
would from the host binary.

Costs of host networking worth knowing before they surprise you:

- listening sockets are shared with the host, so a port already bound on the
  host cannot be bound in the container (Metasploit `LHOST` handlers, an
  `nc -l`, Vivado-style fixed ports);
- ARP-based techniques (`arp-scan`, Responder, Bettercap) see and affect the
  host's real segment, not a private one;
- there is no NAT between you and the target: the source address a target sees
  is the host's, and its logs will say so.

## Evidence and engagement state

Evidence is written inside the container into the mounted tree, so it is on the
host immediately and survives a container re-create. It is deliberately
**untracked**: target addresses, credentials and loot are session data, so
`engagements/` and `loot/` are in `.gitignore` and a clean checkout carries no
trace of what was tested.

```bash
eng 10.10.10.10            # cd engagements/10.10.10.10, create state.md
nmap -sV 10.10.10.10 | evidence nmap
loot                       # scratch space for tool output and samples
```

`eng`, `evidence` and `loot` are shell helpers defined in
[docker/zshrc](../docker/zshrc); they are conveniences, the naming convention in
[AGENTS.md](../AGENTS.md) is the rule. Because the tree is mounted read-write,
what you capture is on the host the moment it is written - back it up, and
commit the parts that belong with the engagement.

## GPU and wireless

Both need something the default start does not pass through.

**Hashcat** is unusable without a device. `make gpu-shell` hands over `/dev/dri`
(Intel, AMD), and the image carries the OpenCL ICDs, so without it hashcat still
enumerates a CPU device instead of dying on `No devices found`. An NVIDIA card
needs the host's NVIDIA Container Toolkit and a `runtime: nvidia` line in
`compose.gpu.yaml`; start that through `docker compose` directly.

**Wireless** works because the container shares the host network namespace:
`wlp*`/`wlan*` interfaces of the host are visible, and `NET_ADMIN` allows monitor
mode and injection. The cost is that `airmon-ng`, `iw` and `kismet` act on the
host's real adapter - putting it into monitor mode drops the host's own Wi-Fi
association, so do it knowingly and put the adapter back afterwards. There is no
USB passthrough to arrange, since the interface is a kernel object shared through
the namespace rather than a device node.

## Egress proxy

Off by default. Some sources - GitHub raw, cloud CLI installers, pip indexes -
are only reachable through a proxy on a filtered network, so the build and the
container both accept one.

```bash
PROXY=192.168.1.1:7891 make build      # build through it
PROXY=192.168.1.1:7891 make shell      # and for run-time installs
```

The scheme is optional (`PROXY=host:port`). `NO_PROXY_LIST` decides what bypasses
it and defaults to loopback, the RFC1918 ranges and `.local`, so LAN targets stay
direct.

Two things to keep in mind, because a proxy changes what a scan means.

**Only some tools honour it.** `apt`, `pipx`, `go`, `git`, `curl` and `wget` do;
`nmap`, `masscan`, Metasploit and most raw-socket tooling ignore it entirely and
always go direct. So a target can be reachable by `curl` and unreachable by
`nmap`, and neither result tells you what the other will say.

**If a target is outside the no-proxy list, HTTP traffic to it goes through the
proxy.** That changes the source address the target sees and can make private
addresses fail if the proxy cannot route them. For a scan-heavy session either
keep targets inside `NO_PROXY_LIST` or start the container with
`NO_PROXY_LIST=*` for pure-LAN work.

## Extending the toolchain

Installing at run time is fine and persists only until the container is
recreated, so a tool you want permanently belongs in the `Makefile` lists and a
rebuild.

```bash
sudo apt install <pkg>                 # ad hoc, inside the container
pipx install <pkg>                     # ad hoc, into /usr/local/bin
make build                             # after editing the Makefile lists
```

`pipx`, `go` and `apt` all resolve to the same paths the image build used, so a
run-time install lands in the same place a baked one would.

## What the container does not give you

**Not a kernel boundary.** `NET_ADMIN`, `NET_RAW` and `SYS_PTRACE` are real
privileges and a kernel bug can be a host escape. Treat the container as a
convenient sandbox, not as the containment for a live malware detonation; for
that use a disposable VM.

**Not the docker socket by default.** `make dock-shell` mounts it, and a
container with the socket can start privileged containers on the host.
Convenient for Trivy, `dive` and BloodHound CE, but it is a full host grant.

**Not the lab's isolation.** The VM is loopback-only, but the container sits on
the host network. Authorized scope is still the operator's call per session -
the container does not enforce it, [AGENTS.md](../AGENTS.md) does.

**No X11 unless asked.** `make gui-shell` runs `xhost +local:`, which allows any
local client on your display. It is not reverted on `make down`; run
`xhost -local:` if you want the display closed again.

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `docker daemon not reachable by <user>` | Not in the `docker` group, or the daemon is down. `sudo usermod -aG docker $USER`, re-login. |
| Entrypoint reports `raw sockets unavailable` | Container started without `that cap_add` set - always start through `make up`. |
| `bind: address already in use` inside | Host port taken. `ss -ltnp \| grep <port>` on the host, pick another. |
| GUI tool prints `cannot open display` | Started without the X11 override, or `DISPLAY` unset. Use `make gui-shell`. |
| Files in the repo owned by `root` | Something ran as root and wrote without `--preserve`. `sudo chown -R $(id -u):$(id -g) .` |
| Target sees the wrong source address | Expected with host networking; the target sees the host's address. |
| Build fails on a package | Kali rolling moves. Re-run `make build`; if it persists, the package name in the `Makefile` list needs updating. |
| `nmap` dies with `/usr/lib/nmap/nmap: Operation not permitted` | Started with bare `docker run` instead of compose. The packaged binary carries file capabilities that need `NET_ADMIN` in the bounding set. Use `make up` / `make exec`. |
| Build stops with `no space left on device` | The image unpacks to roughly 22 GB and the export needs that again. Free space (`docker image prune -a`, `docker builder prune`), then rebuild. |
| `permission denied ... docker.sock` inside | Started without the socket overlay, or the container predates it. `make dock-shell` (recreates the container with the socket and its group). |

## Fallback: installing on the host

Without Docker the original path still applies - `make install`,
`make install-offensive`, `make install-defensive` against the host's package
manager. The skill procedure is written for both: paths and `sudo` are the same,
and `network_mode: host` means network behaviour matches too. What differs is
that a host install pollutes the host and that non-Kali hosts silently skip the
Kali-only half of the list.
