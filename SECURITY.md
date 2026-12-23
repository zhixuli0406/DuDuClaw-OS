# Security Policy

## Supported Versions

DuDuClaw OS is in pre-GA preview (`v0.6.0`, with `v1.0.0` planned as the
first GA release). Only the latest tagged release receives fixes; there is
no long-term support line yet.

| Version | Supported |
|---------|-----------|
| Latest tagged release (`v0.x`) | :white_check_mark: |
| Older tags | :x: |

## Reporting a Vulnerability

**Do NOT open a public GitHub issue for security vulnerabilities.**

### Preferred: GitHub Private Vulnerability Reporting

1. Go to the [Security Advisories](https://github.com/zhixuli0406/DuDuClaw-OS/security/advisories) page
2. Click **"Report a vulnerability"**
3. Fill in the details and submit

### Alternative: Email

Send an email to **louis.li@dudustudio.monster** with the subject
`[SECURITY] Brief description`, the affected release (tag and machine), the
impact, and minimal steps to reproduce.

Response timeline and disclosure handling follow the platform repo's
[SECURITY.md](https://github.com/zhixuli0406/DuDuClaw/blob/main/SECURITY.md).

## Scope

In scope for this repo:

- The Yocto layer (`meta-duduclaw/`): image recipes, boot chain, A/B
  update chain, Secure Boot / dm-verity / TPM wiring, firewall and
  hardening, first-boot provisioning.
- The release pipeline (`scripts/release-os.sh`) and the published
  release artifacts.

Out of scope here (report to the platform repo instead): vulnerabilities in
the DuDuClaw gateway, dashboard, or `duduclaw-*` binaries — the sources
under `meta-duduclaw/recipes-duduclaw/*/files/*-src/` are vendored
snapshots of the [DuDuClaw platform](https://github.com/zhixuli0406/DuDuClaw).

The frozen `appliance/` Debian/mkosi line is not shipped and is not
maintained for security fixes.

## Release Artifact Security

Starting in v0.6.0, releases publish signed disk/ISO artifacts and A/B OTA
inputs across three target groups (`qemux86-64` live-desktop/appliance,
`genericx86-64` live-desktop/appliance, and `genericx86-64` minimal live):

- whole-disk images (`duduclaw-os-<machine>-v<version>.wic.zst` for the
  desktop edition and `duduclaw-os-duduclaw-genericx86-64-v<version>.live.wic.zst`
  for the minimal base edition),
- desktop-edition installer ISOs
  (`duduclaw-os-<machine>-v<version>.live-desktop.iso`),
- base-edition installer ISO
  (`duduclaw-os-duduclaw-genericx86-64-v<version>.live.iso`),
- per-group OTA inputs (`.slot-b.efi`, `.verity-x86-64.raw`,
  `.verity-x86-64.roothash`) and `.manifest.json`.

Every binary/roothash payload (`.wic.zst`, `.live-desktop.iso`, `.live.iso`,
`.slot-b.efi`, `.verity-x86-64.raw`, `.verity-x86-64.roothash`) ships with
an individual `.sha256` sidecar and `.minisig` signature. Each
`.manifest.json` ships with a `.minisig` signature and has its SHA-256
digest recorded in the signed `SHA256SUMS` / `SHA256SUMS.minisig` (not as a
standalone `.manifest.json.sha256` sidecar). All signatures use the OS
release key pinned in `scripts/release-os.sh` (`OS_RELEASE_PUBKEY`) and
re-verified fail-closed before anything is uploaded.

Verify before flashing:

```bash
minisign -V -P RWQyI00ugZ/+WVisQ2ZnKeTqFs8Ze8h2X11FO9Z8le0YubFMXYTwQD7n -m SHA256SUMS
shasum -a 256 -c SHA256SUMS
# or verify a single binary/roothash payload:
minisign -V -P RWQyI00ugZ/+WVisQ2ZnKeTqFs8Ze8h2X11FO9Z8le0YubFMXYTwQD7n -m <file>
shasum -a 256 -c <file>.sha256
```

Artifacts are distributed only via GitHub Releases on this repo. Starting
in **v0.6.0**, published WIC images (both standalone `.wic.zst` and the
embedded WIC installed onto the target SSD by the Live ISO) are built with
`kas/sb-signing.yml` and enable **self-signed Secure Boot** (`PK`/`KEK`/`db`
enrollment payloads in ESP, dual-signed UKIs) and **SHA-256 dm-verity**
block verification on a six-partition GPT layout (verified on QEMU OVMF
booting to login prompt with rootfs mounted read-only as `dm-0`). The
disposable Live installer ISO media itself boots an unsigned `bzImage` via
`boot.conf` with no Secure Boot auto-enrollment. **TPM2-sealed LUKS** disk
encryption is not yet enabled in v0.6.0 and is targeted for v1.0.0 GA.
Releases through v0.5.0 were built without Secure Boot signing or
dm-verity.

## Runtime Privilege Model

Shipped in v0.4.0 (2026-10-16), both editions; v0.3.0 and earlier ran the
gateway as root. Checked under QEMU on the qemux86-64 test variant of the
desktop image in two rounds (the second passed 35 of 36 checks; evidence in
`wiki/reports/rootless-verification/2026-10-15.md`). Not yet verified: the
A/B upgrade from a v0.3.0 device, the LLM-backed container flows, and real
hardware.

- The DuDuClaw gateway, every AI CLI it runs and the local model server
  execute as the unprivileged `duduclaw` account (uid 1000) with
  `NoNewPrivileges`. AI employees share that uid, so the design assumes an
  attacker who controls uid 1000. Root services do not read configuration
  from that account's home; where root needs a value from it (the boot
  health check's gateway port in `config.toml`), it is read as uid 1000
  with a size cap and a timeout. Root login shells run `duduclaw` and the
  bundled AI CLIs through `setpriv` as uid 1000 with no new privileges, and
  the kernel refuses TIOCSTI keystroke injection to unprivileged callers;
  that shell function covers interactive login shells only (`sh -c
  duduclaw` runs as root). `duduclaw-sysd` is the only root service the
  gateway can call. The A/B images (`duduclaw-image-ab` and the desktop
  edition built on it) are refused at build time unless the platform
  release in which sysd also checks that the caller is the gateway's main
  process is vendored. Non-A/B development images
  (`duduclaw-image`, `-data`, `-flatpak`) are not refused and run sysd with
  the uid check only.
- A/B updates install only from the root-owned `/data/system/updates`,
  filled by `duduclaw-sysd` after it verified the release signature and the
  version. The gateway reaches the kiosk's audio through three fixed
  compositor verbs, not through the PipeWire socket; its Wi-Fi access is
  limited to the iwd interfaces the network page uses. `/data` is mounted
  `nosuid,nodev`.
- The desktop edition runs containers with rootless Podman as the same
  account. Every setuid/setgid bit in the image is removed except on
  `newuidmap`/`newgidmap`, and the build fails if another one survives, if
  any file carries file capabilities, or if first-boot postinsts are left
  that could add either back. A
  firewall rule drops connections that containers (through pasta) open
  towards services on the host itself.
- Ownership of the gateway's data is repaired at boot with
  `systemd-tmpfiles` (never follows symlinks), not `chown -R`; root-only
  state (machine-id, entropy seed, rescue audit log) lives in
  `/data/system`, outside the gateway's home.
- Once a rootless image has passed the boot health gate, ESP entries older
  than the configured rollback floor are deleted, so neither a requested
  rollback nor systemd-boot's automatic fallback can bring back an image
  whose gateway ran as root. By design there is no way back to a
  pre-rootless image after that. The floor is `1.73.4-y1-bringup`, the
  image version of v0.4.0 itself. Known gap: before the first rootless
  image is blessed, code running as uid 1000 on it can make its trial boots
  fail and so trigger systemd-boot's fallback to the previous image.
- SSH (dropbear) is off by default on both editions. The dashboard's
  maintenance mode starts it and opens port 22 in the default-deny
  firewall; closing the window stops dropbear, ends every session and
  closes the port. See [Maintenance SSH](#maintenance-ssh) for per-window public keys.
- What remains: kernel bugs reachable from an unprivileged user namespace,
  and whatever `duduclaw-sysd`'s request handlers allow a uid-1000 caller to
  do (that code is in the platform repo).

## Maintenance SSH

Shipped in the desktop appliance (`duduclaw-image-appliance`) starting in
v0.5.0; the minimal base image (`duduclaw-image-ab`) keeps SSH disabled by
default and does not include the `duduclaw-maint` package.

An administrator supplies one public key when opening an SSH maintenance
window in the dashboard. Connect from an allowed LAN or VPN address as
`duduclaw-maint` (UID and GID 4800). Its forced command is a restricted
menu. Dropbear rejects root and password login and disables port forwarding.

The window key is stored under `/run/duduclaw-maint-ssh`. Closing the window
removes the key, stops the listener and terminates active sessions. The
host key is stored in `/data/system/dropbear`. Factory reset removes the
host key, window state, SSH audit history and any legacy enrolled keys.

## Disclosure Policy

We follow [coordinated vulnerability disclosure](https://en.wikipedia.org/wiki/Coordinated_vulnerability_disclosure):
give us reasonable time to fix the issue before public disclosure, and do
not exploit a vulnerability beyond what is necessary to demonstrate it.
