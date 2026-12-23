# DuDuClaw OS

<div align="center">

[繁體中文](README.zh-TW.md) · **English**

</div>

DuDuClaw OS is the dedicated Linux appliance and core isolation foundation for [DuDuClaw](https://github.com/zhixuli0406/DuDuClaw) under **Dudu Technology Ltd. (嘟嘟數位科技有限公司)**'s **AI Systems & Security** product line. Built with Yocto, it turns an x86-64 box into a machine in which the AI agent is a native resident. It has a desktop of its own (an in-house Wayland compositor and shell, a lock screen, a first-run wizard, Cmd+K to hand work to the agent from anywhere), so a person and the AI share one machine without getting in each other's way: the agent's GUI work runs in a shadow workspace by default, and the moment you touch the keyboard or mouse, whatever it was driving on your desktop yields. The dashboard is served by the gateway, so the box is operable from a browser on the LAN with or without a screen.

![DuDuClaw OS desktop: home screen with the hand-off bar and dock](website/assets/screens/home-dark.png)

<sub>Desktop edition home screen (captured on v0.2.0; not yet re-shot for v0.6.0 — scheduled for re-capture before v1.0.0 GA).</sub>

This repo is the **base-OS line**: the `meta-duduclaw/` Yocto layer (distro policy, machine configs, recipes for the `duduclaw-*` binaries) plus the `scripts/release-os.sh` build / sign / publish pipeline. The DuDuClaw platform's Rust workspace lives in its own repo and is vendored here as a trimmed snapshot.

[![Version](https://img.shields.io/badge/version-0.6.0-blue)](https://github.com/zhixuli0406/DuDuClaw-OS/releases)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)

> **Status: pre-GA preview (0.6.0, embedding platform v1.88.0).** Published v0.6.0 images ship with **self-signed Secure Boot + dual-signed UKI**, **dm-verity block verification** (six-partition GPT), **A/B atomic update with rollback**, **rootless gateway + rootless Podman**, **maintenance-mode SSH (`duduclaw-maint`)**, and **Vulkan-enabled `llama.cpp` with CPU fallback**. `v1.0.0` will mark the first GA (adding TPM2-LUKS disk encryption, GA version line without `-y1-bringup`, and real-hardware acceptance). All runtime boot verification so far is under QEMU OVMF; **real x86-64 hardware acceptance (Intel N305 / AMD Ryzen 7 8845HS) is still pending**.

**New in v0.5.0 & v0.6.0** (2026-12-23): embedded platform synced to **v1.88.0**; desktop AI runtime bundle drops Gemini CLI and ships **nine vendor CLIs** (`20261222` bundle); **maintenance-mode SSH** (`duduclaw-maint`, UID/GID 4800) ships in the desktop appliance (`duduclaw-image-appliance`) with per-window public keys from the dashboard and a restricted menu (excluded from the minimal base image `duduclaw-image-ab`); **Secure Boot + dm-verity** are enabled in published v0.6.0 WIC images (verified on QEMU OVMF booting to login prompt with read-only `dm-0` rootfs, plus static trust-chain and byte-for-byte ISO-embedded WIC verification across all three target groups; the Live installer ISO itself remains an unsigned `boot.conf` + `bzImage` environment); **`llama.cpp`** builds with Vulkan (`GGML_VULKAN=ON`, Intel ANV / AMD RADV) and verified CPU fallback; generic x86-64 preserves systemd predictable network names (`pni-names`), prioritizes `console=tty0` while retaining serial console, and adds N305/8845HS HDMI/DP audio + Intel BE200 Wi-Fi 7 kernel modules. Since v0.4.0, the gateway runs as uid 1000 (`duduclaw`) with rootless Podman and upgrades are **one-way** (no rollback below `1.73.4-y1-bringup`); 4-partition pre-v0.6.0 installations must reinstall to adopt the 6-partition verity layout. Full list: [CHANGELOG](CHANGELOG.md).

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
| Tamper resistance | Roll your own | Read-only root + dm-verity SHA-256 block verification (enabled in v0.6.0; QEMU OVMF verified mounting `dm-0`) |
| Boot trust | Secure Boot usually turned off | Self-signed Secure Boot (`PK`/`KEK`/`db`), dual-signed UKI per slot, first-boot key enrollment — enabled in v0.6.0 (QEMU OVMF verified) |
| Disk keys | Manual LUKS | TPM2 + LUKS disk encryption (not yet enabled in v0.6.0; targeted for v1.0.0 GA) |
| Desktop and apps | Install one by one | Own compositor/shell, Flatpak offline repo (Chromium and LibreOffice install from the Launcher with no network), Chinese IME |
| One machine shared by a person and the AI | Separate windows, unaware of each other | Built-in delegation bar (Cmd+K); the agent's GUI work runs in a shadow workspace by default and never touches your windows or cursor; any input from you freezes an agent driving on your desktop |
| AI toolchain | `npm install -g` one vendor at a time, redone on every machine | Nine vendor CLIs in the image: `claude`, `codex`, `qwen`, `kimi`, `copilot`, `grok`, `agent` / `cursor-agent` (Cursor), `opencode`, `vibe` (Gemini CLI removed in v0.5.0) — working at first boot, credentials on `/data` so an update never wipes them |
| Offline inference | Build llama.cpp yourself, write your own unit | Vulkan-enabled llama.cpp `llama-server` (Intel ANV / AMD RADV + verified x86-64-v3 CPU fallback); weights downloaded from the dashboard into `/data/duduclaw/models`, so delegation keeps working with no network |

<a id="whats-inside"></a>

## What's in the image

- **Yocto Project 6.0 "wrynose"** (LTS), default kernel Linux 6.18.
- Two machines: `duduclaw-qemux86-64` (the QEMU-bootable target) and `duduclaw-genericx86-64` (real x86-64 hardware, x86-64-v3 tune).
- Published v0.6.0 release groups (all payloads under 2 GiB; binary/roothash payloads carry `.sha256` and `.minisig` sidecars, while `.manifest.json` files carry `.minisig` and have their SHA-256 digests recorded in the signed `SHA256SUMS` / `SHA256SUMS.minisig`):

| Artifact | Contents | Use |
|---|---|---|
| `duduclaw-os-<machine>-v<ver>.wic.zst` | **Desktop edition** `duduclaw-image-appliance`: six-partition A/B + Secure Boot + dm-verity + desktop shell + offline Flatpak repo (Chromium / LibreOffice) + IME + app compatibility layer + nine AI CLIs + Vulkan `llama.cpp` + read-only root + firewall + maintenance SSH (`duduclaw-maint`) | Whole-disk flash (`qemux86-64` & `genericx86-64`) |
| `duduclaw-os-<machine>-v<ver>.live-desktop.iso` | `duduclaw-image-live-desktop`: unsigned squashfs live installer (`boot.conf` + `bzImage`, no auto-enrollment) writing the signed **desktop edition** WIC (`duduclaw-image-appliance`) to the target SSD | Flash to USB, boot, install (`qemux86-64` & `genericx86-64`) |
| `duduclaw-os-duduclaw-genericx86-64-v<ver>.live.iso` & `.live.wic.zst` | **Base edition (minimal Live)** `duduclaw-image-live` / `duduclaw-image-ab`: same six-partition A/B + Secure Boot + dm-verity layout on the installed WIC, desktop shell, gateway, and default-deny firewall (SSH off by default) — without the app layer, compatibility layer, AI CLIs, `llama.cpp`, or desktop-only `duduclaw-maint` | USB installer ISO (unsigned live env) or whole-disk WIC (`genericx86-64`) |

<a id="desktop"></a>

## Desktop environment

Every DuDuClaw OS image boots straight into its own desktop, fully operable from the keyboard (the desktop edition adds the app layer and shipping hardening, see the table above):

- **In-house compositor and shell** — `duduclaw-comp` (Wayland compositor) + `duduclaw-shell` (the desktop shell): home screen, window switcher, lock screen, control center; Cmd+K summons the delegation bar over any app to hand work to an AI employee. The full shortcut list is on the docs site: [OS keyboard shortcuts](https://os.duduclaw.dudustudio.monster/docs/en/features/51-os-keyboard-shortcuts/).
- **First-run wizard** — language, account, theme and Wi-Fi are set in a graphical wizard on first boot; the installer ISO is a graphical wizard too (pick disk, confirm, write progress, reboot).
- **Input and audio** — fcitx5 Chinese IME, PipeWire / WirePlumber audio, XWayland for X11 apps.
- **Shared without getting in your way** — the agent has its own input seat; GUI tasks run on a headless shadow output by default (with an optional picture-in-picture preview) and never touch your windows, focus or cursor; human input always wins, with the compositor freezing an agent driving on your desktop (3–4 ms measured under QEMU); Super+Enter hands back, Super+Esc is the emergency stop; co-driving is off by default, consequential actions are approved first, and logins / payments are always handed to you. Full write-up on the docs site: [Desktop edition](https://os.duduclaw.dudustudio.monster/docs/en/features/52-desktop-edition/).
- **AI toolchain in the image** (desktop edition) — nine vendor coding CLIs bundled under `/opt/duduclaw/runtimes` (bundle stamp `20261222`), with ten `/usr/bin` symlinks (`claude`, `codex`, `qwen`, `kimi`, `copilot`, `grok`, `agent`, `cursor-agent`, `opencode`, and `vibe`) on `PATH` at first boot. Credentials all land in `/data/duduclaw` (mode 0700), so a system update never wipes them. Gemini CLI was removed from the image in v0.5.0 (platform removed it in v1.75.0); Antigravity (`agy`) was never bundled and was removed from the platform in v1.77.1. Local inference runs on Vulkan-enabled llama.cpp `llama-server` (Intel ANV / AMD RADV, with verified x86-64-v3 CPU fallback); no model weights ship in the image — the dashboard downloads one into `/data/duduclaw/models`. What is deliberately *not* bundled, and how to regenerate the payload: [AI runtimes guide](docs/guides/ai-runtimes.md).
- **Apps** (desktop edition) — the image carries an offline Flatpak repo: Chromium and LibreOffice install from the Launcher with no network; other apps, Steam included, come from Flathub. The app compatibility layer is declared through `compat.d`: Bottles for Windows desktop apps, a KVM virtual machine + RDP for full Windows, Waydroid for Android (no GApps, self-setup); macOS apps are not run locally. Scope and the explicit non-promises are in the [app compatibility guide](docs/guides/app-compat.md) (on the docs site: <https://os.duduclaw.dudustudio.monster/docs/en/os/guides/app-compat/>).

The base image the installer ISO writes (`duduclaw-image-ab`) has the same desktop shell and gateway, just without the app layer; the dashboard is served by the gateway, so the box is operable from a browser on the LAN with or without a screen. What the desktop itself does with no monitor attached (whether it falls back to a purely headless box) has not been defined on real hardware yet; it is a bring-up open item.

<a id="trust"></a>

## Trust chain

Starting in **v0.6.0**, published images are built with `kas/release-linux-builder.yml:kas/sb-signing.yml` and enable the boot-and-rootfs trust chain:

- **Secure Boot + dm-verity** (`kas/sb-signing.yml`, **enabled in v0.6.0 WIC images**) — self-signed `PK`/`KEK`/`db` enrollment artifacts in ESP, dual-signed UKI per slot plus signed rescue UKI, and six-partition GPT with SHA-256 dm-verity (`root-a-verity` / `root-b-verity`). Verified on QEMU OVMF booting to login prompt with Secure Boot active and rootfs mounted read-only as `dm-0`; static trust-chain and byte-for-byte ISO-embedded WIC verification passed on all three v0.6.0 release groups. *(Note: the disposable Live installer ISO itself boots an unsigned `bzImage` via `boot.conf` with no key auto-enrollment; the signed trust chain applies to the embedded WIC written to the target disk and standalone `.wic.zst` images.)*
- **A/B atomic update + rootless privilege model + maintenance SSH** (**enabled**) — six-partition A/B updates verified by `duduclaw-sysd`, rollback floor `1.73.4-y1-bringup` (one-way upgrade from v0.4.0+), unprivileged `duduclaw` (uid 1000) gateway with rootless Podman, default-deny firewall (SSH off by default on both editions), and desktop-edition (`duduclaw-image-appliance`) per-window maintenance SSH (`duduclaw-maint`; not included in minimal `duduclaw-image-ab`).
- **Signed release artifacts** (**enabled**) — every binary/roothash payload ships with a `.sha256` and a minisign `.minisig` sidecar; `.manifest.json` files ship with `.minisig` and have their SHA-256 digests recorded in the signed `SHA256SUMS` (`SHA256SUMS.minisig`). The public key is pinned in `scripts/release-os.sh` and re-verified fail-closed before upload. Vulnerability reporting: [SECURITY.md](SECURITY.md).
- **TPM2 + LUKS** (`kas/tpm-luks.yml`, **targeted for v1.0.0 GA**) — not yet enabled in v0.6.0; non-bricking TPM2-LUKS data encryption and real-hardware dTPM/fTPM acceptance are tracked for v1.0.0 GA.

`scripts/release-os.sh` accepts colon-separated overlays via `DUDUCLAW_OS_KAS_OVERLAY` (e.g. `meta-duduclaw/kas/release-linux-builder.yml:meta-duduclaw/kas/sb-signing.yml`); default remains `kas/serial1.yml` for constrained local hosts.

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

Boot the target in UEFI mode. **Note the boundary between the Live installer ISO and the installed target disk:** the Live installer ISO itself boots an unsigned `bzImage` via `loader/entries/boot.conf` with no Secure Boot auto-enrollment, so disable Secure Boot in firmware while booting the USB installer. The **embedded WIC image** written to the target SSD (identical to the standalone `.wic.zst`) carries PE-signed UKIs, SHA-256 dm-verity, and ESP `PK`/`KEK`/`db` enrollment payloads (`secure-boot-enroll force`), so on first boot from the installed SSD, firmware in **Setup Mode** enrolls the DuDuClaw keys automatically (or keep Secure Boot off if not enrolling self-signed keys). Boot from the USB stick, pick the target SSD in the graphical installer, and reboot: the installed system is the six-partition A/B UKI + dm-verity + systemd-boot layout, and the dashboard is reachable from a browser on the same LAN.

**Whole-disk image (`.wic.zst` = desktop edition; `.live.wic.zst` = base edition)**

```bash
zstd -d --long=27 <wic.zst>
dd if=<wic> of=/dev/<target-disk> bs=4M conv=fsync    # or bmaptool copy
```

> **v0.6.0 verification scope.** On the GCP builder, `duduclaw-qemux86-64` booted under QEMU OVMF with Secure Boot and dm-verity active to the login prompt (rootfs mounted read-only as `dm-0`), and `llama-server` CPU fallback inference was verified under QEMU without a GPU. All three v0.6.0 release groups (QEMU live-desktop/appliance, Generic live-desktop/appliance, Generic live) passed static trust-chain checks (six-partition GPT, ESP enrollment keys, EFI signatures, dm-verity roothash, `pni-names` / `99-default.link`, `console=tty0` ordering) and byte-for-byte ISO-embedded WIC verification. **Not yet verified on real hardware:** Intel N305 and AMD Ryzen 7 8845HS physical boot/install, Vulkan iGPU offload, HDMI/DP audio, Wi-Fi 7, headless boot, KVM/Windows VM, and multi-reboot NIC stability (tracked for v1.0.0 GA).
>
> **Upgrade boundaries.** Since v0.4.0, upgrades are **one-way** (devices cannot roll back below `1.73.4-y1-bringup` where the gateway ran as root). In addition, v0.6.0 introduced a **six-partition GPT layout** with `root-a-verity`/`root-b-verity`; four-partition pre-v0.6.0 machines (v0.4.0/v0.5.0) must reinstall via the installer rather than OTA-upgrading in place. Six-partition v0.6.0 is the A/B upgrade baseline for v1.0.0 GA.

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

- Website and docs site: <https://os.duduclaw.dudustudio.monster> (home and download pages; the docs site lives at `/docs/` on the same domain, combining this repo's and the platform repo's public docs in zh-TW / en / ja, and never links to GitHub). GitHub itself is kept to the repo, Releases, Issues, and LICENSE.
- [`docs/README.md`](docs/README.md) — the documentation index for this repo (public docs, component references, internal notes, the placement rule).
- [`meta-duduclaw/README.md`](meta-duduclaw/README.md) — layer reference: layout, image roles, builder container, `kas build`.
- [`CHANGELOG.md`](CHANGELOG.md) — release history, Keep a Changelog format.
- [`CONTRIBUTING.md`](CONTRIBUTING.md) / [`SECURITY.md`](SECURITY.md) — how to contribute, how to report vulnerabilities.
- OS guides in this repo: [hardware requirements](docs/guides/hardware-requirements.md), [AI runtimes](docs/guides/ai-runtimes.md), [app compatibility layer](docs/guides/app-compat.md), [platform sync](docs/guides/platform-sync.md). Platform-authored feature docs published on the docs site: [OS keyboard shortcuts](https://os.duduclaw.dudustudio.monster/docs/en/features/51-os-keyboard-shortcuts/), [local models](https://os.duduclaw.dudustudio.monster/docs/en/features/53-local-models/).

<a id="license"></a>

## License

Apache License 2.0, the same license as the [DuDuClaw](https://github.com/zhixuli0406/DuDuClaw) platform. See [LICENSE](LICENSE).
