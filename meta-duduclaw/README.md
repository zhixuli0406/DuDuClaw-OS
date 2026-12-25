# meta-duduclaw — DuDuClaw OS Yocto layer

The product layer of DuDuClaw OS: distro policy, the two machine
definitions, the image recipes, and the recipes that build the `duduclaw-*`
Rust binaries from vendored snapshots of the
[DuDuClaw](https://github.com/zhixuli0406/DuDuClaw) platform workspace. The
repo-root [`README.md`](../README.md) is the product overview; this file is
the layer's reference: what is in it and how to build it.

The dated bring-up narrative that used to live in this file (why each
decision was made, the bugs hit on the way, verification transcripts) is
archived unchanged in
[`wiki/impl/meta-duduclaw-bring-up-notes-2026-08.md`](../wiki/impl/meta-duduclaw-bring-up-notes-2026-08.md);
the raw boot/build transcripts are under
[`wiki/reports/bring-up-evidence/`](../wiki/reports/bring-up-evidence/).
Release-by-release status is in the repo-root [`CHANGELOG.md`](../CHANGELOG.md).

## Target release

Yocto Project **6.0 "wrynose"** (LTS, supported to 2028-04); kernel
`linux-yocto` **6.18**. Upstream is pinned as three separate repos —
bitbake, openembedded-core, meta-yocto — at exact commits in
`kas/duduclaw-os.yml`. There is deliberately no `poky` checkout: for this
release the `poky` repo carries no `wrynose-*` tag, and its similarly named
legacy tags are unrelated ~2012 releases (the dead end is written up in the
bring-up notes, "Why three repos, not one poky checkout").

kas drives the build: one YAML pins every upstream commit, declares the
layer set, and carries the build-time `local.conf` lines, so there is no
hand-maintained `bblayers.conf` and no `oe-init-build-env` ritual.
`kas build` / `kas shell` are the only commands needed.

## Layer layout

```
meta-duduclaw/
├── conf/
│   ├── layer.conf
│   ├── distro/duduclaw-os.conf              # INIT_MANAGER=systemd, EFI + systemd-boot, UKI
│   │   └── include/duduclaw-platform-version.inc   # embedded platform version — NOT the OS
│   │                                          # release version (that is the repo-root VERSION file)
│   └── machine/
│       ├── duduclaw-qemux86-64.conf         # QEMU bring-up / test machine (KMACHINE=qemux86-64)
│       └── duduclaw-genericx86-64.conf      # real x86-64 hardware, x86-64-v3 tune, i915/amdgpu firmware
├── classes/                                 # duduclaw-{secure-boot,ab-dualsign-uki,verity,tpm,rescue-boot,
│                                            #   ab-partflags,data-partflags}.bbclass
├── recipes-core/
│   ├── images/                              # image recipes + shared .inc payload sets (see "Images")
│   ├── initrdscripts/ os-release/ systemd/
├── recipes-duduclaw/                        # duduclaw-cli / -sysd / -comp / -shell: vendored *-src/ snapshot
│                                            #   + refresh-src.sh each; plus OS glue recipes: ab-update,
│                                            #   firstboot, data-binds, data-open, persist-seed, firewall,
│                                            #   journald, secaudit-scan, rescue, os-installer, live-tweaks,
│                                            #   flatpak-setup, flatpak-kiosk-verify, polkit-flatpak,
│                                            #   compat-runners, steam-devices, ai-runtimes, llama-server,
│                                            #   legal-notices, podman (rootless engine for the gateway, desktop edition)
├── recipes-containers/container-host-config/ # bbappend: overlay storage + rootless containers.conf drop-in
├── recipes-ai/llama-cpp/                    # llama.cpp v0.4.0 — llama-server / llama-cli (Vulkan + CPU fallback)
├── recipes-kernel/linux/                    # linux-yocto 6.18 bbappend + per-machine config fragments
├── recipes-graphics/mesa/                   # Mesa version pin (LLVM codegen fix for the GUI stack)
├── recipes-multimedia/pipewire/             # PipeWire / WirePlumber audio backend wiring
├── recipes-connectivity/duduclaw-network-config/
├── recipes-support/                         # fcitx5, fcitx5-chewing, libchewing, extra-cmake-modules, sbsigntool
├── recipes-security/gitleaks/
├── recipes-waydroid/                        # waydroid, libgbinder, libglibutil, python3-gbinder
├── files/wic/                               # .wks.in partition layouts (single-root, +/data, A/B)
├── kas/
│   ├── duduclaw-os.yml                      # base build config (qemux86-64) — start here
│   ├── duduclaw-os-genericx86-64.yml        # real-hardware machine config
│   ├── sb-signing.yml                       # Secure Boot signing overlay (mounts repo-root sb-keys/)
│   ├── tpm-luks.yml                         # TPM2 + LUKS overlay (pins meta-security / meta-tpm)
│   ├── serial1.yml                          # release overlay: -j1 serial build (OOM guard), SPDX off
│   └── release-linux-builder.yml            # release overlay for a 16 vCPU / 64 GB Linux builder: SPDX off, 4 threads
├── docker/Dockerfile.yocto-builder          # Linux build container for macOS hosts
└── scripts/sb-keygen.sh                     # self-signed PK/KEK/db generation
```

## Images

| Recipe | What it is | Role |
|---|---|---|
| `duduclaw-image-appliance` | **Desktop edition**: A/B update chain + the desktop stack + online Flathub carriage (Chromium / LibreOffice / Steam installed on demand) + five bundled open-source AI CLIs + app compatibility layer + rootless Podman (no setuid binaries besides `newuidmap`/`newgidmap`) + read-only root + firewall + login hardening | **Shipping image** — the `.wic.zst` in each release, and the payload of `duduclaw-image-live-desktop` |
| `duduclaw-image-appliance-test` | Same payload, root serial autologin | QEMU test variant, never shipped |
| `duduclaw-image-ab` | **Base image**: A/B GPT layout + update chain on top of `duduclaw-image` (which already carries the desktop stack — comp/shell, IME, audio, XWayland — and the gateway); firewall included since 2026-10-15; no app layer, no container engine, no read-only root | Payload of the `duduclaw-image-live` ISO since v0.1.0; a bring-up artifact |
| `duduclaw-image-live` (+ `-live-initramfs`) | squashfs live environment with the graphical installer; writes the image named by `DUDUCLAW_INSTALL_PAYLOAD_IMAGE` (default `duduclaw-image-ab`) to the target disk | The base-edition installer `.iso`, shipped with every release since v0.1.0 |
| `duduclaw-image-live-desktop` | Same live environment, payload = `duduclaw-image-appliance` (desktop edition) | The desktop-edition installer `.iso` (added 2026-09-04, alongside v0.1.0, and shipped with every release since) |
| `duduclaw-image-flatpak` | Flatpak / bubblewrap / ostree / polkit carriage on top of `-data` | Building block |
| `duduclaw-image-data` | `/data` partition + first-boot provisioning on top of `duduclaw-image` | Building block |
| `duduclaw-image` | `duduclaw-sysd` + `duduclaw` payload on top of `-minimal` | Building block |
| `duduclaw-image-minimal` | Console-only UKI + systemd-boot image | Bring-up / smoke |

### Optional protected daemons

`duduclaw-spawnd` and `duduclaw-updated` are base packages from DuDuClaw
`v1.88.0` (`df4c5a7feca7067fc982d498f58d3fb7de90262c`). Build the recipes
by name or add the packages to an integration image in `local.conf`:

```bitbake
IMAGE_INSTALL:append = " duduclaw-spawnd duduclaw-updated"
```

Both units are disabled by default. Protected deployment must provision the
upstream accounts, trust, slot state and runtime evidence before enabling the
services. Install both packages together for protected deployment. Spawnd owns
the shared `duduclaw-tcb.slice` definition, including its 512 MiB memory
reservation, which updated also uses.

Full spawnd activation requires the account management tools from `shadow`,
`getent` from `glibc-utils`, `mkfs.ext4` from `e2fsprogs-mke2fs`, and the
SSH client and key generator from `openssh-ssh` and `openssh-keygen`. The
image must provide GNU `id` from `coreutils` for `id --groups`.

The spawnd control socket is systemd-activated and owned by
`root:duduclaw` with mode `0660`. Spawnd creates `allocation.sock` itself.
Its allocation journal uses schema 3 and its socket accepts wire schemas 1
and 2. Updated creates its control socket with mode `0660` and owner
`root:<gateway gid>`. Set `DUDUCLAW_BOOTSTRAP_ROOT_SHA256` in BitBake
configuration to the independently published lowercase root fingerprint.
An empty value disables bootstrap staging.

Refresh the checked-in source workspaces, lockfiles and crate fetch lists from
the layer repository root with Python 3.11+, Cargo, rsync and a populated Cargo
registry cache:

```sh
scripts/sync-protected-daemons.sh /path/to/DuDuClaw
```

The script reads the pinned Git objects and resolves both production
workspaces offline. BitBake fetches the lockfile's checksummed registry crates
in `do_fetch` and compiles with Cargo's frozen mode.
Cargo and CMake honor Yocto's `PARALLEL_MAKE` up to four jobs, including the
single-job limit from `kas/serial1.yml`. An explicit Cargo jobs flag within
that limit can reduce parallelism further.

### Service accounts and privileges

In the layer since 2026-10-15 and shipped in v0.4.0 (rootless gateway; v0.3.0
and earlier ran it as root). Checklist:
[`../wiki/eval/rootless-verification-2026-10.md`](../wiki/eval/rootless-verification-2026-10.md);
evidence from the two QEMU rounds on the qemux86-64 test image:
[`../wiki/reports/rootless-verification/2026-10-15.md`](../wiki/reports/rootless-verification/2026-10-15.md).

| Account / unit | Runs as | Notes |
|---|---|---|
| `duduclaw-gateway.service` | `duduclaw` (uid/gid 1000, fixed) | `NoNewPrivileges`, `RestrictNamespaces`; supplementary groups `duduclaw-ipc`, `duduclaw-kiosk`; `TMPDIR=/data/duduclaw/tmp`; `DOCKER_HOST`/`CONTAINER_HOST` point at the Podman socket |
| `duduclaw-podman.socket`/`.service` (desktop edition) | `duduclaw` | socket `/run/duduclaw-podman/podman.sock` (root 0711 dir); `podman system service`, `Delegate=yes` + `DelegateSubgroup=supervisor`, `KillMode=mixed` (a restart kills running sandboxes), `ProtectSystem=strict` with the gateway home read-only (`XDG_CACHE_HOME` in the store), bounding set `CAP_SETUID CAP_SETGID CAP_DAC_OVERRIDE CAP_SYS_ADMIN` (only setuid newuidmap/newgidmap can use it), no NNP, no `ProtectKernelTunables` (breaks netavark/crun), `InaccessiblePaths=` for root control sockets; store `/data/system/containers/duduclaw`; loads an nftables rule that drops loopback connections from its own cgroup, re-added on firewall reloads without restarting podman |
| `duduclaw-sysd.service` | root | the gateway's only root entry point, `--allowed-uid 1000`; `--require-main-pid-of duduclaw-gateway.service --min-rollback-version …` are appended at build time from `DUDUCLAW_MIN_ROLLBACK_VERSION` (`1.73.4-y1-bringup` since v0.4.0) |
| `duduclaw-home-owner.service` | root, oneshot | `systemd-tmpfiles` with `Z` over `/data/duduclaw` before anything runs as uid 1000 (replaces `chown -R`, which followed symlinks); moves root-only state (machine-id, entropy seed, rescue audit log) to `/data/system` once |
| `duduclaw-factory-reset.service` | root, oneshot | wipes the gateway, kiosk and container data at boot when `/data/system/factory-reset.pending` holds `clear_network=0` or `clear_network=1`; refuses a marker that is not root-owned or is group/world-writable |
| `duduclaw-rollback-prune.service` | root, oneshot | after `boot-complete.target`, deletes ESP entries older than `DUDUCLAW_MIN_ROLLBACK_VERSION` (`conf/distro/include/duduclaw-rollback-floor.inc`, `1.73.4-y1-bringup` since v0.4.0; the unit is skipped while it is empty) — no way back to a pre-rootless image by design |
| `duduclaw-data-migrate.service`, `duduclaw-secaudit-scan.service` | `duduclaw` | they only touch the gateway's own tree |
| `duduclaw-llama-server.service` | `duduclaw` | no `EnvironmentFile=`; `llama-server-run` reads only the four `LLAMA_*` keys from the gateway's settings file as uid 1000 and binds 127.0.0.1 |
| `duduclaw-kiosk.service` | `duduclaw-kiosk` | comp's shell-control/codrive sockets (0660) and codrive token (0640) belong to group `duduclaw-ipc` (members: the kiosk user and `duduclaw`); the gateway sets volume through comp's `get_audio`/`set_audio`/`set_audio_output` verbs, PipeWire sockets stay 0600 |

A/B image builds stop at `do_rootfs` if `DUDUCLAW_MIN_ROLLBACK_VERSION` is
empty (no platform guards). With it set, as in v0.4.0, A/B updates install
from the root-owned `/data/system/updates`. `/data` is mounted `nosuid,nodev`.
The iwd D-Bus policy for `duduclaw` covers only Station, Network,
KnownNetwork, AgentManager and property reads.

The Flatpak polkit grant now keys on the empty `duduclaw-flatpak` group, so
the gateway has no Flatpak rights. `duduclaw-cli` ships
`fs.protected_hardlinks/symlinks=1` and `kernel.yama.ptrace_scope=1`.
`runuser` is not in the image (util-linux builds it only with PAM); act as
the gateway with `setpriv --reuid=duduclaw --regid=duduclaw --init-groups`.

Shared payload sets:
`duduclaw-image-{data,flatpak,desktop,compat,runtimes}.inc`;
read-only root wiring: `duduclaw-ro-root.inc`.
`duduclaw-image-runtimes.inc` (the AI payload: `nodejs` + `nodejs-npm`,
`duduclaw-ai-runtimes`, `llama-cpp`, `duduclaw-llama-server`) is required
only by `duduclaw-image-appliance` — deliberately not by `desktop.inc`,
which `duduclaw-image-live` shares, so ~2 GB of coding agents stays out of
the installer ISO. It is also why `DUDUCLAW_AB_SLOT_SIZE_MB` is 8192 on the
appliance image; see [`../docs/guides/ai-runtimes.md`](../docs/guides/ai-runtimes.md)
for the budget and the refresh procedure.

## Usage

The release pipeline (`scripts/release-os.sh build / smoke / package / sign /
publish`) uses `kas/serial1.yml` by default. Set
`DUDUCLAW_OS_KAS_OVERLAY` to a colon-separated list of overlay paths in merge
order. An empty value uses the base config. The release Linux builder
overlay permits four jobs and disables SPDX generation.

### Secure Boot and dm-verity release builds

Append `kas/sb-signing.yml` to enable the v0.6.0 trust chain. Generate the
enrollment payloads offline with `scripts/sb-keygen.sh` in this layer
(requires `efitools`). Mount a short-lived tmpfs at `/workspace/sb-keys`
in the builder with mode `0700` (or `0500` after staging) and stage only `db.key` (mode 0400 or 0600, readable by
the builder), `db.crt`, and the pre-signed `PK.auth`, `KEK.auth` and
`db.auth`. Public enrollment files must be writable only by their owner.
Use a non-swapping tmpfs or a builder with swap disabled.
Keep the PK, KEK, and backup private keys offline. Clear the staged key
material after the last build, including on failure. Smoke and package
use public verification artifacts and can run after key cleanup.

```sh
export DUDUCLAW_OS_KAS_OVERLAY=meta-duduclaw/kas/serial1.yml:meta-duduclaw/kas/sb-signing.yml
scripts/release-os.sh build --image duduclaw-image-live-desktop
scripts/release-os.sh smoke --ovmf-secboot
scripts/release-os.sh package v0.6.0 --no-sign
```

The desktop ISO build also builds its appliance WIC dependency. For
`duduclaw-image-ab`, build `duduclaw-image-live` and pass
`--image duduclaw-image-ab` when packaging. Packaging checks the WIC
partition table, the ESP enrollment files, EFI signatures and verity
metadata, and confirms the corresponding release ISO embeds that WIC.
QEMU packaging selects OVMF Secure Boot firmware and gates on a serial
login prompt. ISO media boot and Secure Boot enrollment status require
separate acceptance.

The output includes the WIC, the matching live ISO for the stock release
recipe, and slot B UKI, verity tree and roothash inputs for OTA tooling.
Each payload has a 2 GiB per-asset limit and its own checksum and
signature. Run `sign` on the offline minisign key host after
`package --no-sign`. TPM2-LUKS activation is deferred from v0.6.0 and
targeted for v1.0.0 GA.

### Host prerequisites

The reference dev host is macOS on Apple Silicon; any Linux host with Docker
works the same way with the platform flag dropped.

- **Docker Desktop with a large VM disk and ≥ 12 GB RAM.** A cold build of
  the appliance image peaks around 30 GB in `TMPDIR` on top of the
  download and sstate caches; the reference host runs an ~89 GB VM disk and
  still has to prune between multi-image builds.
- **A case-sensitive filesystem for `DL_DIR` / `SSTATE_DIR`.** bitbake
  refuses a case-insensitive `TMPDIR`, and macOS APFS bind mounts are
  case-insensitive by default. The reference host uses a dedicated volume:
  `diskutil apfs addVolume disk3 "Case-sensitive APFS" DuDuClawYoctoCache`
  (mounted at `/Volumes/DuDuClawYoctoCache`).
- **A Docker named volume for `TMPDIR`** (`docker volume create
  duduclaw-yocto-tmpdir`). `TMPDIR` on a virtiofs bind mount was observed
  to lose writes under concurrent workers; the caches are fine on the bind
  mount because their access pattern is fetch-once / read-much-later.
- **Run bitbake as the container's non-root `yocto` user (uid 1000).**
  OE-core refuses to run as root. Rebuild the builder image after editing
  the Dockerfile instead of patching a running container: a `useradd`
  applied live evaporates on the next container recreate and then trips
  `do_package_qa`'s `host-user-contaminated` check as a false positive.
  Check with `docker exec -u 1000 duduclaw-yocto id` → `uid=1000(yocto)
  gid=1000(yocto)`.

The full story behind each item is in the bring-up notes, "磁碟策略".

### Builder container

```bash
docker build --platform linux/arm64 \
    -f meta-duduclaw/docker/Dockerfile.yocto-builder \
    -t duduclaw-yocto-builder \
    meta-duduclaw/docker

docker run -d --name duduclaw-yocto --platform linux/arm64 \
    -v "$(git rev-parse --show-toplevel)":/workspace \
    -v /Volumes/DuDuClawYoctoCache:/yocto-cache \
    -v duduclaw-yocto-tmpdir:/yocto-vmfs \
    -w /workspace \
    duduclaw-yocto-builder -c "sleep infinity"
```

The container is long-lived; `release-os.sh` only `exec`s into one that is
already up, refuses to start a build while another kas/bitbake process
is in flight, and refuses when the Mac volume holding `$HOME` has less than
`DUDUCLAW_MIN_HOST_FREE_GB` (30) GB free — Docker Desktop's sparse
`Docker.raw` grows on that volume and the engine crashes mid-image when it
fills (seen 2026-09-06).

### Build

```bash
# qemux86-64, image selected via KAS_TARGET (the kas file's own target: field is not the source of truth)
docker exec -u 1000 duduclaw-yocto bash -c \
    "cd /workspace && KAS_TARGET=duduclaw-image-appliance kas build meta-duduclaw/kas/duduclaw-os.yml"

# real hardware
docker exec -u 1000 duduclaw-yocto bash -c \
    "cd /workspace && KAS_TARGET=duduclaw-image-appliance kas build meta-duduclaw/kas/duduclaw-os-genericx86-64.yml"
```

Do not run two kas configs concurrently in one build dir: they rewrite the
same `build/conf/local.conf` and bitbake fails with cascading
"metadata not deterministic" errors.

### Boot under QEMU

OVMF (UEFI firmware for QEMU) is a host-side tool the image does not depend
on; build it once:

```bash
docker exec -u 1000 duduclaw-yocto bash -c \
    "cd /workspace && kas shell meta-duduclaw/kas/duduclaw-os.yml -c 'bitbake ovmf'"
```

Headless serial boot (`slirp` because an unprivileged container has no
`/dev/net/tun`):

```bash
docker exec -u 1000 duduclaw-yocto bash -c \
    "cd /workspace && kas shell meta-duduclaw/kas/duduclaw-os.yml -c \
     'runqemu duduclaw-image-appliance nographic serial wic ovmf slirp'"
```

`duduclaw-genericx86-64` cannot be booted this way (`runqemu` has no
support for it); real-hardware validation is a separate, still-open step.

Interactive bitbake shell for ad-hoc debugging:

```bash
docker exec -u 1000 duduclaw-yocto bash -c \
    "cd /workspace && kas shell meta-duduclaw/kas/duduclaw-os.yml"
```

### Secure Boot keys

Generate the PK/KEK/db chain offline with `scripts/sb-keygen.sh` (default
output `~/.duduclaw-sb/`). Follow the [release key staging procedure](#secure-boot-and-dm-verity-release-builds)
to mount the leaf signing pair and authenticated enrollment payloads on a
short-lived builder tmpfs. Keep the offline chain and backup private keys on
the key host.

## Machine-name aliasing gotchas

Two separate checks stand between a custom machine name and a booting
kernel; both are handled in this layer but bite anyone adding a machine:

- `linux-yocto_6.18.bb` hardcodes `COMPATIBLE_MACHINE` as an anchored regex
  of upstream machine names. A custom name fails it even when the machine
  `require`s `qemux86-64.conf`, because the check is a textual `MACHINE`
  match. `recipes-kernel/linux/linux-yocto_6.18.bbappend` extends the regex
  for both machines.
- Passing that is not enough: `kernel-yocto.bbclass` looks up the BSP
  definition by `KMACHINE` (defaults to `${MACHINE}`) and fails with
  "Could not locate BSP definition". `KMACHINE = "qemux86-64"` in the QEMU
  machine config reuses the upstream BSP metadata; the real-hardware machine
  sets `KMACHINE = "common-pc-64"`.

## Status

See the repo-root [`CHANGELOG.md`](../CHANGELOG.md). v0.1.0 (2026-09-04) was
the first tagged bring-up release; v0.2.0 (2026-09-09) resynced the
embedded platform snapshot to v1.63.0; v0.3.0 (2026-10-13, published
2026-10-14) resynced it to v1.73.1 with `duduclaw-shell` 1.65.3 and was the
first release built on the GCP Linux builder; v0.4.0 (2026-10-16) resynced
it to v1.73.4 and moved the gateway to the unprivileged `duduclaw` account
with rootless Podman (a one-way upgrade: rollback floor
`1.73.4-y1-bringup`); v0.5.0 (2026-12-23) resynced the embedded platform to
v1.88.0, dropped Gemini CLI from the desktop runtime bundle (retaining nine
vendor CLIs), and shipped per-window maintenance SSH (`duduclaw-maint`);
**v0.6.0** (2026-12-23) enabled self-signed Secure Boot and SHA-256
dm-verity across the six-partition GPT layout, switched `llama.cpp` to
Vulkan (`GGML_VULKAN=ON`, Intel ANV / AMD RADV with verified CPU fallback),
and enabled `pni-names` / `console=tty0` ordering plus N305/8845HS audio
and Intel BE200 Wi-Fi 7 modules on `duduclaw-genericx86-64`.

For v0.6.0, `duduclaw-qemux86-64` booted under QEMU OVMF with Secure Boot
and dm-verity active to the login prompt (rootfs mounted read-only as
`dm-0`), and `llama-server` CPU inference passed under QEMU without a GPU.
All three v0.6.0 release groups (`qemux86-64` live-desktop/appliance,
`genericx86-64` live-desktop/appliance, `genericx86-64` minimal live)
passed static trust-chain verification and byte-for-byte ISO-embedded WIC
checks. Real-hardware acceptance on `duduclaw-genericx86-64` (Intel N305 /
AMD Ryzen 7 8845HS) and TPM2-LUKS activation remain tracked for **v1.0.0 GA**.
