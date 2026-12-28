# DuDuClaw OS

<div align="center">

[繁體中文](README.zh-TW.md) · **English**

</div>

DuDuClaw OS is the dedicated Linux appliance and core isolation foundation for [DuDuClaw](https://github.com/zhixuli0406/DuDuClaw) under **Dudu Technology Ltd. (嘟嘟數位科技有限公司)**'s **AI Systems & Security** product line. Built with Yocto, it turns an x86-64 box into a machine in which the AI agent is a native resident. It has a desktop of its own (an in-house Wayland compositor and shell, a lock screen, a first-run wizard, Cmd+K to hand work to the agent from anywhere), so a person and the AI share one machine without getting in each other's way: the agent's GUI work runs in a shadow workspace by default, and the moment you touch the keyboard or mouse, whatever it was driving on your desktop yields. The dashboard is served by the gateway, so the box is operable from a browser on the LAN with or without a screen.

![DuDuClaw OS desktop: home screen with the hand-off bar and dock](website/assets/screens/home-dark.png)

<sub>Desktop edition home screen (captured on v0.2.0; not yet re-shot for v1.0.0 GA — scheduled for C1 GA re-capture).</sub>

This repo is the **base-OS line**: the `meta-duduclaw/` Yocto layer (distro policy, machine configs, recipes for the `duduclaw-*` binaries) plus the `scripts/release-os.sh` build / sign / publish pipeline. The DuDuClaw platform's Rust workspace lives in its own repo and is vendored here as a trimmed snapshot.

[![Version](https://img.shields.io/badge/latest%20release-0.6.0-blue)](https://github.com/zhixuli0406/DuDuClaw-OS/releases)
[![GA Candidate](https://img.shields.io/badge/v1.0.0%20GA%20candidate-platform%201.89.0-amber)](https://github.com/zhixuli0406/DuDuClaw-OS/releases)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)

> **Status: latest published release is `v0.6.0` (pre-GA, 2026-12-23, embedding platform `v1.88.0`); source tree tracks the `v1.0.0` GA candidate (`VERSION = 1.0.0`, embedding platform `v1.89.0`, `DISTRO_VERSION = 1.89.0`).**
> - **Published `v0.6.0` (live downloads, QEMU OVMF verified)**: WIC images ship with **UEFI Secure Boot PE-signed UKIs**, **SHA-256 dm-verity** (six-partition GPT, read-only `dm-0`), **A/B atomic update with rollback**, **rootless gateway + rootless Podman**, **desktop-only maintenance-mode SSH (`duduclaw-maint`)**, and **Vulkan-enabled `llama.cpp` with CPU fallback** (`v0.6.0` does not yet enable TPM2-LUKS or bundle SPDX SBOM / `WRITTEN-OFFER.txt`).
> - **`v1.0.0` GA candidate (isolated `swtpm` verified, undergoing pre-release legal & security convergence)**: adds **TPM2-LUKS `/data` encryption (PCR 7 + Signed PCR 11)**, **Node Mesh OS primitives** (`duduclaw-spawnd.socket`, restricted gateway cgroup delegation, `0700` `/run/duduclaw/work` tmpfs, outbound WSS), GA version line `1.89.0`, and planned compliance bundle (`/usr/share/licenses`, SPDX SBOM, `WRITTEN-OFFER.txt`). Public downloads will switch from `v0.6.0` to `v1.0.0` upon formal release.
> - **Pending physical-hardware verification checklist**: **Intel N305 / AMD Ryzen 7 8845HS** physical UEFI/NVMe install & boot, physical dTPM/fTPM enrollment, and **iGPU Vulkan offload/performance** have not yet been verified on physical hardware.

**`v1.0.0` GA candidate highlights (in pre-release legal & security convergence)**: embedded platform synced to **v1.89.0** (`00aff05cda9a`) with GA version line (`VERSION = 1.0.0`, `DISTRO_VERSION = 1.89.0` without `-y1-bringup`, preserving rollback floor `1.73.4-y1-bringup`); **TPM2-LUKS** encrypts factory-prepared `/data` partitions as LUKS2 unlocked by **PCR 7 + Signed PCR 11** (verified under isolated `swtpm`; A/B UKIs share the PCR policy public key and sign per-slot PCR 11 measurements; existing ext4 `/data` upgrades preserve their format); **Node Mesh OS primitives** enable `duduclaw-spawnd.socket` with persistent daemon state, restricted gateway cgroup delegation, `0700` `/run/duduclaw/work` tmpfs, outbound WSS rules, and exact `duduclaw-sysd` gateway cgroup allowlist + T6 rescue UKI rollback fix; **v1.0.0 legal compliance hardening** declares the `duduclaw-shell` / `duduclaw-native-gui` combined binary as `GPL-3.0-or-later`, trims the bundled AI runtime set to **five open-source CLIs** (`20261225` bundle with full transitive licence collection, moving commercial CLIs to online Dashboard/CLI install), and removes the 3.5 GB offline Flatpak repository in favor of online Flathub; website and docs align with Dudu Technology Ltd.'s Plan B brand architecture and self-host Uncut Sans (OFL-1.1) with zero Google Fonts CDN connections. Already shipped in published **v0.6.0** (QEMU OVMF verified): **maintenance-mode SSH** (`duduclaw-maint`, UID/GID 4800) shipped **only** in the desktop appliance (`duduclaw-image-appliance`, excluded from minimal `duduclaw-image-ab`); **UEFI Secure Boot + dm-verity** on WIC images (while the Live installer ISO itself remains an unsigned `boot.conf` + `bzImage` environment with no auto-enrollment); **`llama.cpp`** with Vulkan (`GGML_VULKAN=ON`, Intel ANV / AMD RADV) and verified CPU fallback; generic x86-64 `pni-names`, `console=tty0` ordering, HDMI/DP audio, and Intel BE200 Wi-Fi 7 modules. Since v0.4.0, upgrades are **one-way** (no rollback below `1.73.4-y1-bringup`); 4-partition pre-v0.6.0 machines must reinstall to adopt the 6-partition verity layout, while 6-partition v0.6.0 is the A/B upgrade baseline for v1.0.0 GA. Full list: [CHANGELOG](CHANGELOG.md).

For maintenance SSH details, see [key enrollment and login](SECURITY.md#maintenance-ssh).

## Contents

- [Why DuDuClaw OS?](#why)
- [What's in the image](#whats-inside)
- [Desktop environment](#desktop)
- [Trust chain](#trust)
- [Quick start: download, verify, flash](#quickstart)
- [Build from source](#build)
- [Repo layout](#layout)
- [Documentation](#docs)
- [License](#license)

<a id="why"></a>

## Why DuDuClaw OS?

Installing Linux yourself and then `duduclaw` on top works fine. Putting that box behind a counter, or handing it to a customer with no engineer, means you also own updates, rollback, tamper resistance, and first-time setup. DuDuClaw OS builds those into the image:

| Need | Your own Linux + duduclaw | DuDuClaw OS |
|---|---|---|
| First-time setup | SSH in and edit config | Auto-provisioned on first boot; the dashboard appears on the LAN |
| System updates | Package manager; you fix failures | A/B dual-slot atomic update, automatic rollback on boot failure |
| Tamper resistance | Roll your own | Read-only root + dm-verity SHA-256 block verification (enabled on WIC images; QEMU OVMF verified mounting `dm-0`) |
| Boot trust | Secure Boot usually turned off | Self-signed UEFI Secure Boot (`PK`/`KEK`/`db`), PE-signed UKI per slot, first-boot key enrollment on WIC images (Live installer ISO remains unsigned `bzImage` with no auto-enrollment) |
| Disk keys | Manual LUKS | TPM2-LUKS `/data` encryption bound to PCR 7 + Signed PCR 11 (verified in isolated `swtpm` on `v1.0.0` GA candidate; not yet enabled in published `v0.6.0`; existing ext4 upgrades preserve format; physical dTPM/fTPM acceptance pending) |
| Desktop and apps | Install one by one | Own compositor/shell, Flathub online Flatpak integration (Chromium, LibreOffice, Steam installed on demand from the Launcher in `v1.0.0` GA), Chinese IME |
| One machine shared by a person and the AI | Separate windows, unaware of each other | Built-in delegation bar (Cmd+K); the agent's GUI work runs in a shadow workspace by default and never touches your windows or cursor; any input from you freezes an agent driving on your desktop |
| AI toolchain | `npm install -g` one vendor at a time, redone on every machine | Five open-source CLIs bundled in `v1.0.0` GA (`codex`, `qwen`, `kimi`, `opencode`, `vibe`), plus online Dashboard/CLI install for commercial CLIs (`claude`, `copilot`, `grok`, `cursor`, `kiro-cli`) — credentials on `/data` so an update never wipes them |
| Offline inference | Build llama.cpp yourself, write your own unit | Vulkan-enabled llama.cpp `llama-server` (Intel ANV / AMD RADV + verified x86-64-v3 CPU fallback); weights downloaded from the dashboard into `/data/duduclaw/models`, so delegation keeps working with no network |

<a id="whats-inside"></a>

## What's in the image

- **Yocto Project 6.0 "wrynose"** (LTS), default kernel Linux 6.18.
- Two machines: `duduclaw-qemux86-64` (the QEMU-bootable target) and `duduclaw-genericx86-64` (real x86-64 hardware, x86-64-v3 tune).
- Release groups — currently published as **v0.6.0** on GitHub Releases (all payloads under 2 GiB; binary/roothash payloads carry `.sha256` and `.minisig` sidecars, while `.manifest.json` files carry `.minisig` and have their SHA-256 digests recorded in the signed `SHA256SUMS` / `SHA256SUMS.minisig`):

| Artifact | Contents | Use |
|---|---|---|
| `duduclaw-os-<machine>-v<ver>.wic.zst` | **Desktop edition** `duduclaw-image-appliance`: published **v0.6.0** ships six-partition A/B + UEFI Secure Boot PE-signed UKI + dm-verity + desktop shell + IME + app compatibility layer + Vulkan `llama.cpp` + read-only root + firewall + desktop-only maintenance SSH (`duduclaw-maint`); **v1.0.0 GA** adds **TPM2-LUKS (PCR 7 + Signed PCR 11)**, **Node Mesh OS primitives**, five bundled open-source AI CLIs (commercial CLIs installed online), and online-only Flathub app installs | Whole-disk flash (`qemux86-64` & `genericx86-64`) |
| `duduclaw-os-<machine>-v<ver>.live-desktop.iso` | `duduclaw-image-live-desktop`: unsigned squashfs live installer (`boot.conf` + unsigned `bzImage`, no auto-enrollment) writing the signed **desktop edition** WIC (`duduclaw-image-appliance`) to the target SSD | Flash to USB, boot, install (`qemux86-64` & `genericx86-64`) |
| `duduclaw-os-duduclaw-genericx86-64-v<ver>.live.iso` & `.live.wic.zst` | **Base edition (minimal Live)** `duduclaw-image-live` / `duduclaw-image-ab`: published **v0.6.0** ships six-partition A/B + UEFI Secure Boot PE-signed UKI + dm-verity on the installed WIC (with **TPM2-LUKS PCR 7 + Signed PCR 11** merged into `main`, verified in isolated `swtpm`, and shipping with formal **v1.0.0 GA**), desktop shell, gateway, and default-deny firewall (SSH off by default) — without the app layer, compatibility layer, AI CLIs, `llama.cpp`, or desktop-only `duduclaw-maint` | USB installer ISO (unsigned live env) or whole-disk WIC (`genericx86-64`) |

<a id="desktop"></a>

## Desktop environment

Every DuDuClaw OS image boots straight into its own desktop, fully operable from the keyboard (the desktop edition adds the app layer and shipping hardening, see the table above):

- **In-house compositor and shell** — `duduclaw-comp` (Wayland compositor) + `duduclaw-shell` (the desktop shell): home screen, window switcher, lock screen, control center; Cmd+K summons the delegation bar over any app to hand work to an AI employee. The full shortcut list is on the docs site: [OS keyboard shortcuts](https://os.duduclaw.dudustudio.monster/docs/en/features/51-os-keyboard-shortcuts/).
- **First-run wizard** — language, account, theme and Wi-Fi are set in a graphical wizard on first boot; the installer ISO is a graphical wizard too (pick disk, confirm, write progress, reboot).
- **Input and audio** — fcitx5 Chinese IME, PipeWire / WirePlumber audio, XWayland for X11 apps.
- **Shared without getting in your way** — the agent has its own input seat; GUI tasks run on a headless shadow output by default (with an optional picture-in-picture preview) and never touch your windows, focus or cursor; human input always wins, with the compositor freezing an agent driving on your desktop (3–4 ms measured under QEMU); Super+Enter hands back, Super+Esc is the emergency stop; co-driving is off by default, consequential actions are approved first, and logins / payments are always handed to you. Full write-up on the docs site: [Desktop edition](https://os.duduclaw.dudustudio.monster/docs/en/features/52-desktop-edition/).
- **AI toolchain in the image** (desktop edition, `v1.0.0` GA) — five open-source coding CLIs bundled under `/opt/duduclaw/runtimes` (bundle stamp `20261225`, with full transitive licence/NOTICE texts under `/opt/duduclaw/runtimes/LICENSES/`), exposing five `/usr/bin` symlinks (`codex`, `qwen`, `kimi`, `opencode`, and `vibe`) on `PATH` at first boot. Proprietary commercial CLIs (`claude`, `copilot`, `grok`, `cursor-agent`, `kiro-cli`) are not pre-bundled and have no `/usr/bin` stubs; users install them online into `/data/duduclaw` via the Dashboard or CLI under each vendor's terms. Credentials all land in `/data/duduclaw` (mode 0700), so a system update never wipes them. Local inference runs on Vulkan-enabled llama.cpp `llama-server` (Intel ANV / AMD RADV, with verified x86-64-v3 CPU fallback); no model weights ship in the image — the dashboard downloads one into `/data/duduclaw/models`. Full details and how to regenerate the open-source bundle: [AI runtimes guide](docs/guides/ai-runtimes.md).
- **Apps** (desktop edition, `v1.0.0` GA) — Flatpak is preconfigured with the `/data/flatpak` installation and the online Flathub remote (`flathub`), so Chromium, LibreOffice, Steam, and other desktop apps install on demand from the Launcher (no offline Flatpak OSTree repository is bundled). The app compatibility layer is declared through `compat.d`: Bottles for Windows desktop apps, a KVM virtual machine + RDP for full Windows, Waydroid for Android (no GApps, self-setup); macOS apps are not run locally. Scope and the explicit non-promises are in the [app compatibility guide](docs/guides/app-compat.md) (on the docs site: <https://os.duduclaw.dudustudio.monster/docs/en/os/guides/app-compat/>).

The base image the installer ISO writes (`duduclaw-image-ab`) has the same desktop shell and gateway, just without the app layer; the dashboard is served by the gateway, so the box is operable from a browser on the LAN with or without a screen. What the desktop itself does with no monitor attached (whether it falls back to a purely headless box) has not been defined on real hardware yet; it is a bring-up open item.

<a id="trust"></a>

## Trust chain

Published **v0.6.0** images compose `kas/release-linux-builder.yml:kas/sb-signing.yml` (UEFI Secure Boot + dm-verity); the **v1.0.0 GA** candidate on `main` additionally composes `kas/tpm-luks.yml` (TPM2-LUKS `/data` encryption, verified in isolated `swtpm` and shipping with the formal v1.0.0 GA release):

- **UEFI Secure Boot + dm-verity** (`kas/sb-signing.yml`, **enabled in published v0.6.0 WIC images**) — self-signed `PK`/`KEK`/`db` enrollment artifacts in ESP, PE-signed UKIs per slot plus signed rescue UKI, and six-partition GPT with SHA-256 dm-verity (`root-a-verity` / `root-b-verity`). *(Boundary: the disposable Live installer ISO itself boots an unsigned `bzImage` via `boot.conf` with no key auto-enrollment; the signed trust chain applies to the embedded WIC written to the target disk and standalone `.wic.zst` images.)*
- **TPM2-LUKS `/data` encryption** (`kas/tpm-luks.yml`, **merged into `main`, isolated `swtpm` verified; shipping with formal v1.0.0 GA**) — factory-prepared `/data` partitions use LUKS2 unlocked via **PCR 7 + Signed PCR 11**; A/B UKIs share the PCR policy public key and each slot signs its own PCR 11 measurement. Upgrades from existing ext4 `/data` installations preserve their existing format. Not yet enabled in published `v0.6.0`; physical dTPM/fTPM acceptance on Intel N305 / AMD Ryzen 7 8845HS remains on the pending physical-hardware verification checklist.
- **A/B atomic update + rootless privilege model + desktop-only maintenance SSH (+ Node Mesh OS primitives in v1.0.0 GA)** — six-partition A/B updates verified by `duduclaw-sysd`, rollback floor `1.73.4-y1-bringup` (one-way upgrade from v0.4.0+), unprivileged `duduclaw` (uid 1000) gateway with rootless Podman, default-deny firewall (SSH off by default on both editions), and desktop-edition (`duduclaw-image-appliance`) per-window maintenance SSH (`duduclaw-maint`; excluded from minimal `duduclaw-image-ab`). Node Mesh OS primitives (`duduclaw-spawnd.socket`, restricted gateway cgroup delegation, `0700` `/run/duduclaw/work` tmpfs, outbound WSS rules, and exact `duduclaw-sysd` gateway cgroup allowlist + T6 rescue UKI rollback fix) are merged into `main` and will ship with the formal **v1.0.0 GA** release.
- **Signed release artifacts** (**enabled**) — every binary/roothash payload ships with a `.sha256` and a minisign `.minisig` sidecar; `.manifest.json` files ship with `.minisig` and have their SHA-256 digests recorded in the signed `SHA256SUMS` (`SHA256SUMS.minisig`). The public key is pinned in `scripts/release-os.sh` and re-verified fail-closed before upload. Vulnerability reporting: [SECURITY.md](SECURITY.md).

- **Default outbound endpoints**: DuDuClaw OS's default outbound network endpoints are **GitHub Releases** (images and A/B updates), **Flathub** (on-demand online Flatpak app installs), and the **control plane under commercial licensing mode**. **Open-source mode does not enforce mandatory outbound connections** (offline operation and local `llama.cpp` inference work without phoning home; cloud AI CLIs contact their respective vendor APIs only when configured and invoked by the user).

`scripts/release-os.sh` accepts colon-separated overlays via `DUDUCLAW_OS_KAS_OVERLAY` (e.g. `meta-duduclaw/kas/release-linux-builder.yml:meta-duduclaw/kas/sb-signing.yml:meta-duduclaw/kas/tpm-luks.yml`); default remains `kas/serial1.yml` for constrained local hosts.

<a id="quickstart"></a>

## Quick start: download, verify, flash

Download the artifact plus its `.sha256` and `.minisig` (or `SHA256SUMS` + `SHA256SUMS.minisig`) from [GitHub Releases](https://github.com/zhixuli0406/DuDuClaw-OS/releases), and verify before flashing:

```bash
minisign -V -P RWQyI00ugZ/+WVisQ2ZnKeTqFs8Ze8h2X11FO9Z8le0YubFMXYTwQD7n -m SHA256SUMS
shasum -a 256 -c SHA256SUMS
# or verify a single image:
minisign -V -P RWQyI00ugZ/+WVisQ2ZnKeTqFs8Ze8h2X11FO9Z8le0YubFMXYTwQD7n -m <file>
shasum -a 256 -c <file>.sha256
```

**Installer ISO: `.live-desktop.iso` = desktop edition; `.live.iso` = base image (desktop shell + gateway, no app layer)**

```bash
dd if=<iso> of=/dev/<usb> bs=4M conv=fsync    # or balenaEtcher
```

Boot the target in UEFI mode. **Note the boundary between the Live installer ISO and the installed target disk:** the Live installer ISO itself boots an unsigned `bzImage` via `loader/entries/boot.conf` with no Secure Boot auto-enrollment, so disable Secure Boot in firmware while booting the USB installer. For the **currently published v0.6.0 release**, the **embedded WIC image** written to the target SSD (identical to the standalone `.wic.zst`) carries **UEFI Secure Boot PE-signed UKIs**, **SHA-256 dm-verity**, and ESP `PK`/`KEK`/`db` enrollment payloads (`secure-boot-enroll force`), so on first boot from the installed SSD, firmware in **Setup Mode** enrolls the DuDuClaw keys automatically (or keep Secure Boot off if not enrolling self-signed keys). **TPM2-LUKS `/data` encryption (PCR 7 + Signed PCR 11)** and **Node Mesh OS primitives** are merged into `main`, verified in isolated `swtpm`, and will be provided once the formal **v1.0.0 GA** release is published. Boot from the USB stick, pick the target SSD in the graphical installer, and reboot: the installed v0.6.0 system is the six-partition A/B UKI + dm-verity + systemd-boot layout (upgradable to v1.0.0 GA via A/B once published), and the dashboard is reachable from a browser on the same LAN.

**Whole-disk image (`.wic.zst` = desktop edition; `.live.wic.zst` = base edition)**

```bash
zstd -d --long=27 <wic.zst>
dd if=<wic> of=/dev/<target-disk> bs=4M conv=fsync    # or bmaptool copy
```

> **Verification scope & pending physical-hardware checklist.**
> - **Published `v0.6.0` (QEMU OVMF verified)**: `duduclaw-qemux86-64` booted under QEMU OVMF with Secure Boot + dm-verity mounting read-only `dm-0` rootfs, `llama-server` CPU fallback without a GPU, plus static trust-chain and byte-for-byte ISO-embedded WIC verification across all three release groups.
> - **`v1.0.0` GA candidate (isolated `swtpm` verified, in legal & security convergence)**: TPM2-LUKS `/data` encryption (PCR 7 + Signed PCR 11) and Node Mesh OS primitives verified in isolated `swtpm`; formal release and download switchover await pre-release legal/security convergence (including `/usr/share/licenses`, SPDX SBOM, and `WRITTEN-OFFER.txt`).
> - **Pending physical-hardware verification checklist**: physical UEFI/NVMe boot and install on **Intel N305** and **AMD Ryzen 7 8845HS**, physical dTPM/fTPM TPM2-LUKS enrollment (PCR 7 + Signed PCR 11), **iGPU Vulkan offload and performance** (Intel ANV / AMD RADV), HDMI/DP audio, Intel BE200 Wi-Fi 7, headless boot, KVM/Windows VM, dual-display DRM, and multi-reboot NIC stability.
>
> **Upgrade boundaries.** Since v0.4.0, upgrades are **one-way** (devices cannot roll back below `1.73.4-y1-bringup` where the gateway ran as root). In addition, v0.6.0 introduced the **six-partition GPT layout** with `root-a-verity`/`root-b-verity`; four-partition pre-v0.6.0 machines (v0.4.0/v0.5.0) must reinstall via the installer rather than OTA-upgrading in place. Six-partition v0.6.0 is the A/B upgrade baseline for v1.0.0 GA, and upgrades from existing ext4 `/data` partitions preserve their existing format.

<a id="build"></a>

## Build from source

Prerequisites:

- Docker. The Yocto build runs inside a `duduclaw-yocto-builder` container (macOS has no native bitbake).
- A sibling checkout of the platform repo, needed only to refresh the vendored snapshots (`scripts/sync-platform.sh <platform-version>` does all four plus the version bump, see `docs/guides/platform-sync.md`; per recipe: `meta-duduclaw/recipes-duduclaw/duduclaw-cli/refresh-src.sh`; override the path with `DUDUCLAW_CLI_SRC_ROOT`).
- `minisign` and `gh` for signing and publishing.

```bash
./scripts/release-os.sh audit      # show OS + embedded-platform versions
./scripts/release-os.sh build      # kas build inside the running builder
./scripts/release-os.sh smoke      # headless QEMU boot to a login prompt
./scripts/release-os.sh package    # smoke gate + compress + sha256 + minisign
./scripts/release-os.sh sign       # sign a set made by package --no-sign on a builder
./scripts/release-os.sh publish    # upload to a GitHub Release
```

A remote builder (GCP, for example) never holds the signing key: run `package --no-sign` there, copy `artifacts/os/v<version>/<machine>/` back to the machine that has the key, then run `sign` and `publish`. A Linux builder with plenty of memory can set `DUDUCLAW_OS_KAS_OVERLAY=meta-duduclaw/kas/release-linux-builder.yml` instead of the default `serial1.yml` (SPDX still off, no `-j1`); pass the same value to `build`, `smoke` and `package`.

The log patterns `smoke` uses to decide "reached a login prompt" and "QEMU / kas gave up" have their own test: `scripts/tests/smoke-patterns.sh` (no Docker or QEMU needed; it checks each line of the samples in `scripts/tests/fixtures/smoke/`).

Every subcommand's `v<version>` is optional and defaults to the `VERSION` file, the OS's own release line, independent of the embedded platform version. Run `release-os.sh` with no argument for the full usage text. Builder container setup, cache and disk layout, and the role of each image recipe are in [`meta-duduclaw/README.md`](meta-duduclaw/README.md).

<a id="layout"></a>

## Repo layout

| Path | What |
|---|---|
| `meta-duduclaw/` | the Yocto layer (distro, machines, images, `duduclaw-*` recipes, kas configs) |
| `scripts/release-os.sh` | the `build → smoke → package → publish` pipeline |
| `VERSION` | the OS's independent release version |
| `docs/` | public docs, one subdir per type, indexed in `docs/README.md` |
| `wiki/` | internal bring-up notes, acceptance checklists, evidence logs |
| `appliance/` | the earlier Debian/mkosi appliance line, **frozen**, kept as a reference/transition artifact; the product is not built from here |

<a id="docs"></a>

## Documentation

- Website and docs site: <https://os.duduclaw.dudustudio.monster> (full-height blueprint with an interactive five-layer isometric cutaway, validation matrix, and image verification and download pages; the docs site lives at `/docs/` on the same domain, combining this repo's and the platform repo's public docs in zh-TW / en / ja, and never links to GitHub). GitHub itself is kept to the repo, Releases, Issues, and LICENSE.
- [`docs/README.md`](docs/README.md) — the documentation index for this repo (public docs, component references, internal notes, the placement rule).
- [`meta-duduclaw/README.md`](meta-duduclaw/README.md) — layer reference: layout, image roles, builder container, `kas build`.
- [`CHANGELOG.md`](CHANGELOG.md) — release history, Keep a Changelog format.
- [`CONTRIBUTING.md`](CONTRIBUTING.md) / [`SECURITY.md`](SECURITY.md) — how to contribute, how to report vulnerabilities.
- OS guides in this repo: [hardware requirements](docs/guides/hardware-requirements.md), [AI runtimes](docs/guides/ai-runtimes.md), [app compatibility layer](docs/guides/app-compat.md), [platform sync](docs/guides/platform-sync.md), [website & docs feature map](docs/feature-map.md). Platform-authored feature docs published on the docs site: [OS keyboard shortcuts](https://os.duduclaw.dudustudio.monster/docs/en/features/51-os-keyboard-shortcuts/), [local models](https://os.duduclaw.dudustudio.monster/docs/en/features/53-local-models/).

<a id="license"></a>

## License

The **DuDuClaw-OS build layer (`meta-duduclaw`) and first-party components** are licensed under **Apache License 2.0** (see [LICENSE](LICENSE)), the same license as the [DuDuClaw](https://github.com/zhixuli0406/DuDuClaw) platform.

The compiled **`duduclaw-shell` / `duduclaw-native-gui` desktop shell binary** statically links GPL-3.0-or-later upstream `gpui` crates (`ztracing`, `zlog`, `ztracing_macro`) and is therefore distributed under **GNU General Public License v3.0 or later (`GPL-3.0-or-later`)** (see [NOTICE](NOTICE) and [WRITTEN-OFFER.txt](WRITTEN-OFFER.txt)).

**Complete bootable images** include third-party open-source packages such as the **Linux kernel, systemd, and BusyBox**, each governed by its respective **GPL / LGPL / MIT / BSD / OFL** license. Published `v0.6.0` predates the compliance bundle; in-image `/usr/share/licenses`, the release **SPDX SBOM**, **`NOTICE`**, and **`WRITTEN-OFFER.txt`** ship with the formal **v1.0.0 GA** release. (The public website and documentation site self-host the open-source Uncut Sans typeface under SIL OFL-1.1 with standalone `UncutSans-LICENSE.txt` copies and zero Google Fonts CDN connections.)
