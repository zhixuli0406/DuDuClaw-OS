# Secure Boot, dm-verity, and TPM2 Installation Information (GPL-3.0 §6)

This document provides the **Installation Information** required under Section 6
of the GNU General Public License, version 3 (GPL-3.0) for DuDuClaw OS images
and hardware appliances shipped by **Dudu Technology Ltd.**

DuDuClaw OS does **not** lock users out of modifying or running modified
versions of GPLv3 (or any other open-source) software on their hardware. All
UEFI Secure Boot keys, dm-verity root hashes, and TPM2 PCR policy keys used by
DuDuClaw OS are user-replaceable via standard UEFI firmware controls and the
open-source build scripts shipped in this repository.

---

## 1. Trust Chain Overview

Production DuDuClaw OS A/B images (`duduclaw-image-ab` and
`duduclaw-image-appliance`) built with `meta-duduclaw/kas/sb-signing.yml` (and
optionally `meta-duduclaw/kas/tpm-luks.yml`) use the following verified boot
chain:

1. **UEFI Secure Boot (`PK` / `KEK` / `db`)**:
   - Factory images enroll a self-signed key hierarchy (`PK.auth`, `KEK.auth`,
     `db.auth`) staged on the EFI System Partition (ESP) at
     `/loader/keys/auto/` when the firmware is in UEFI Setup Mode.
   - `systemd-boot` and all Unified Kernel Images (UKIs: primary slot A
     `duduclaw-os_<version>.efi`, slot B `duduclaw-os_<version>.slot-b.efi`,
     and rescue `duduclaw-os-rescue.efi`) are PE-signed with the `db` key
     (`UKI_SB_KEY` / `UKI_SB_CERT`).
   - After first-boot provisioning completes, `/boot/loader/loader.conf`
     transitions `secure-boot-enroll` from `force` to `off`.
2. **dm-verity Root Filesystem Integrity**:
   - Root slots are read-only `ext4` images paired with SHA-256 dm-verity hash
     trees on dedicated GPT partitions.
   - The expected root hash and hash partition UUID are embedded directly in
     each signed UKI's kernel command line as:
     `roothash=<64-hex-sha256> hashdev=PARTUUID=<uuid>`
   - At boot, `initramfs-module-duduclaw-verity` opens the dm-verity target
     before switching root.
3. **TPM2 PCR 11 Signed Policy for `/data` LUKS2 Encryption** (when built with
   `DUDUCLAW_TPM_ENABLE = "1"`):
   - Each UKI embeds a signed TPM2 PCR 11 policy produced by `ukify` using an
     RSA-2048 policy keypair (`pcr-private.pem` / `pcr-public.pem`).
   - At runtime, `duduclaw-data-open.sh` reads
     `/run/systemd/tpm2-pcr-public-key.pem` and
     `/run/systemd/tpm2-pcr-signature.json` to unlock `/data` via
     `systemd-cryptsetup` / `systemd-repart`.

Because the device owner has full physical access to UEFI Firmware Setup, the
owner can clear or replace the vendor keys at any time and boot their own
unsigned or self-signed builds.

---

## 2. Prerequisites

- Physical console access to the device (keyboard + display, or serial console
  on headless hardware / QEMU OVMF).
- A Linux build host (or the Yocto builder container defined in
  `meta-duduclaw/docker/Dockerfile.yocto-builder`) with:
  - `openssl`
  - `efitools` (`cert-to-efi-sig-list`, `sign-efi-sig-list`, `efi-updatevar`)
  - `sbsigntool` (`sbsign`, `sbverify`)
  - `cryptsetup` (`veritysetup`)
  - `systemd-ukify` (`ukify`) and `systemd-measure` (for TPM2 PCR signing)
- If `/data` is encrypted with TPM2+LUKS2, **back up your recovery key or
  data** before clearing Secure Boot keys or changing the PCR policy keypair
  (see Section 6).

---

## 3. Entering UEFI Setup Mode and Clearing Existing Keys

To replace DuDuClaw OS's factory Secure Boot keys with your own keys (or to
disable Secure Boot completely):

1. Reboot the hardware and enter the UEFI Firmware Setup utility (commonly
   `Del`, `F2`, `F10`, or `Esc` during POST; from a running Linux root shell
   you may also run `systemctl reboot --firmware-setup`).
2. Navigate to **Security** -> **Secure Boot** (exact menu labels vary by
   motherboard vendor).
3. Perform one of the following:
   - **To run unsigned modified software**: set **Secure Boot** to **Disabled**,
     save settings, and exit. No further signing steps are required (note that
     TPM2 PCR-sealed `/data` will require your recovery key or passphrase when
     Secure Boot is disabled).
   - **To run your own signed software under Secure Boot**:
     1. Select **Key Management** (or **Secure Boot Customization** ->
        **Custom**).
     2. Choose **Clear Secure Boot Keys** / **Delete Platform Key (PK)** (often
        labeled **Reset to Setup Mode**).
     3. Confirm that the firmware status reports **Setup Mode** (no `PK`
        enrolled).
     4. Save and exit.

On QEMU OVMF test instances, starting with a fresh copy of `OVMF_VARS` places
the virtual firmware directly in Setup Mode.

---

## 4. Generating Your Own Secure Boot and TPM2 PCR Key Hierarchy

DuDuClaw OS ships the exact key generation script used for official builds at
`meta-duduclaw/scripts/sb-keygen.sh`. Run it on a trusted Linux host with
`openssl` and `efitools` installed:

```bash
./meta-duduclaw/scripts/sb-keygen.sh --out "$HOME/.my-duduclaw-sb"
```

This generates:

- `PK.key`, `PK.crt`, `PK.esl`, `PK.auth` — your Platform Key
- `KEK.key`, `KEK.crt`, `KEK.esl`, `KEK.auth` — your Key Exchange Key
- `db.key`, `db.crt`, `db-backup.crt`, `db.esl`, `db.auth` — your primary and
  backup Signature Database keys
- `offline-backup/db-backup.key` — offline recovery signing key (move off the
  build host to secure offline storage)
- `pcr-private.pem` (`0400`) and `pcr-public.pem` (`0444`) — your RSA-2048
  TPM2 PCR 11 policy keypair
- `GUID.txt` — signature list owner GUID

Keep `PK.key`, `KEK.key`, and `offline-backup/db-backup.key` offline. Only the
build-time leaf files (`db.key`, `db.crt`, `PK.auth`, `KEK.auth`, `db.auth`,
and for TPM builds `pcr-private.pem` and `pcr-public.pem`) are staged into the
builder's short-lived `tmpfs` mount.

---

## 5. Building and Signing Modified Images, UKIs, and dm-verity

### Option A: Full Reproducible Rebuild with Yocto / kas (Recommended)

This path rebuilds modified GPLv3 packages (or any layer changes), recomputes
the dm-verity hash tree, embeds the new `roothash=` and `hashdev=` kernel
arguments, signs `systemd-boot` and all three UKIs with your `db.key`, stages
your `PK.auth`/`KEK.auth`/`db.auth` onto the ESP at `/loader/keys/auto/`, and
embeds your signed TPM2 PCR 11 policy:

1. Apply your source or recipe modifications in `meta-duduclaw/` (or point a
   recipe at your modified GPLv3 source tree).
2. Mount a short-lived `tmpfs` at `/workspace/sb-keys` inside the builder
   container (`chmod 0700`) and copy your build-time key set:
   - `db.key` (`0400` or `0600`)
   - `db.crt` (`0444`)
   - `PK.auth`, `KEK.auth`, `db.auth` (`0444`)
   - For TPM2 builds: `pcr-private.pem` (`0400`) and `pcr-public.pem` (`0444`)
3. Run the build with the Secure Boot (+ optional TPM2) kas overlays:

```bash
# Secure Boot + dm-verity:
KAS_TARGET=duduclaw-image-appliance \
  kas build meta-duduclaw/kas/duduclaw-os-genericx86-64.yml:meta-duduclaw/kas/sb-signing.yml

# Secure Boot + dm-verity + TPM2 signed PCR policy:
KAS_TARGET=duduclaw-image-appliance \
  kas build meta-duduclaw/kas/duduclaw-os-genericx86-64.yml:meta-duduclaw/kas/sb-signing.yml:meta-duduclaw/kas/tpm-luks.yml
```

4. Flash the resulting `.wic` image (or install via the rebuilt Live ISO) while
   the target hardware is in UEFI Setup Mode. On first boot, `systemd-boot`
   reads `/loader/keys/auto/{PK,KEK,db}.auth` (driven by `secure-boot-enroll
   force` in `/loader/loader.conf`), enrolls your keys atomically, and boots
   your modified OS under your own Secure Boot trust chain.

### Option B: Manually Re-signing a Modified Rootfs / UKI Without Full Rebuild

If you modify an existing rootfs partition or kernel/initramfs offline:

1. **Recompute dm-verity hash tree**:

```bash
veritysetup format rootfs-modified.ext4 rootfs-modified.verity \
  | tee verity-format.out
# Extract the 64-hex "Root hash:" value from verity-format.out.
```

Write `rootfs-modified.ext4` to the target root slot partition (root A or root
B) and `rootfs-modified.verity` to its paired verity partition.

2. **Rebuild and sign the UKI with `ukify`**:

```bash
ukify build \
  --linux=bzImage \
  --initrd=initramfs.cpio.gz \
  --cmdline="rootwait root=PARTUUID=<ROOT_SLOT_PARTUUID> console=tty0 console=ttyS0,115200 roothash=<NEW_64_HEX_ROOTHASH> hashdev=PARTUUID=<VERITY_PARTUUID>" \
  --secureboot-private-key="$HOME/.my-duduclaw-sb/db.key" \
  --secureboot-certificate="$HOME/.my-duduclaw-sb/db.crt" \
  --pcr-private-key="$HOME/.my-duduclaw-sb/pcr-private.pem" \
  --pcr-public-key="$HOME/.my-duduclaw-sb/pcr-public.pem" \
  --phases=: \
  --output=duduclaw-os_custom.efi
```

(`rootwait` is required so the kernel/initramfs waits for slow storage devices
before `initramfs-module-duduclaw-verity` resolves `root=PARTUUID=` and
`hashdev=PARTUUID=`, matching `duduclaw-image-ab.bb`'s `UKI_CMDLINE`. Omit
`--pcr-private-key`, `--pcr-public-key`, and `--phases=:` if you are not using
TPM2 PCR 11 policy signing.)

3. **Sign `systemd-boot` with the same `db.key`**:

```bash
sbsign \
  --key "$HOME/.my-duduclaw-sb/db.key" \
  --cert "$HOME/.my-duduclaw-sb/db.crt" \
  --output BOOTX64.EFI \
  systemd-bootx64.efi
```

4. **Install onto the ESP**:
   - Copy `BOOTX64.EFI` to `/EFI/BOOT/BOOTX64.EFI` and
     `/EFI/systemd/systemd-bootx64.efi`.
   - Copy `duduclaw-os_custom.efi` to `/EFI/Linux/`.
   - Copy `PK.auth`, `KEK.auth`, and `db.auth` to `/loader/keys/auto/` and set
     `secure-boot-enroll force` in `/loader/loader.conf` (or enroll manually
     in UEFI Setup Mode using `efi-updatevar`:
     `efi-updatevar -f db.auth db`, `efi-updatevar -f KEK.auth KEK`,
     `efi-updatevar -f PK.auth PK` — always enroll `PK` last).

---

## 6. Re-binding TPM2 PCR Policy Keys for `/data` LUKS2 Storage

When `DUDUCLAW_TPM_ENABLE = "1"` is active, `/data` (partition GUID
`DUDUCLAW_AB_DATA_PARTUUID`) is sealed to the TPM2 using PCR 7 plus the UKI's
signed PCR 11 public key (`/run/systemd/tpm2-pcr-public-key.pem`), matching
`duduclaw-data-open.sh`.

If you replace the PCR signing keypair (`pcr-private.pem` / `pcr-public.pem`)
with your own, **never wipe the existing TPM2 keyslot before the new unlock
path and recovery key are verified working**:

1. **Before switching to the new UKI**, confirm and test a non-TPM LUKS2 unlock
   slot (recovery key or passphrase) on `/data`, and back it up offline:

```bash
# Inspect existing keyslots on /data:
cryptsetup luksDump /dev/disk/by-partuuid/<DATA_PARTUUID>

# Enroll a recovery key if one is not already backed up:
systemd-cryptenroll --recovery-key /dev/disk/by-partuuid/<DATA_PARTUUID>

# Verify the recovery key / passphrase actually unlocks /data before proceeding:
cryptsetup open --test-passphrase /dev/disk/by-partuuid/<DATA_PARTUUID>
```

2. Connect a physical display/keyboard or serial console (`console=ttyS0,115200`)
   — **a headless device without console access cannot prompt interactively for
   a recovery key** — and boot your modified, self-signed maintenance UKI
   (carrying your new `pcr-public.pem`, signed PCR 11 policy, and an unlocked
   maintenance shell independent of `data.mount`, as detailed in Stage (b)
   below). Confirm `/data` unlocks cleanly with your verified recovery key
   before adding the new TPM2 slot.
3. **Add** a new TPM2 keyslot bound to your own PCR 7 + signed PCR 11 public
   key **without wiping existing slots yet**:

```bash
systemd-cryptenroll \
  --tpm2-device=auto \
  --tpm2-pcrs=7 \
  --tpm2-public-key=/run/systemd/tpm2-pcr-public-key.pem \
  --tpm2-public-key-pcrs=11 \
  /dev/disk/by-partuuid/<DATA_PARTUUID>
```

4. Reboot into your modified, self-signed UKI and verify unattended TPM2 unlock
   succeeds with your new policy (`cat /run/duduclaw-tpm-status.json` reports
   `"mode":"luks-unlocked","detail":"ok"`).
5. **Only after** confirming both unattended boot with the new TPM2 slot and
   your backed-up recovery key, inspect `cryptsetup luksDump` to identify the
   old vendor TPM2 keyslot index (`<OLD_TPM2_SLOT_ID>`) and remove only that
   old slot:

```bash
cryptsetup luksDump /dev/disk/by-partuuid/<DATA_PARTUUID>
systemd-cryptenroll --wipe-slot=<OLD_TPM2_SLOT_ID> /dev/disk/by-partuuid/<DATA_PARTUUID>
```

For a fresh installation on a newly formatted `/data` partition, `duduclaw-data-open.sh`
automatically detects a pristine factory ext4 `/data` and seals it to whatever
`pcr-public.pem` your booted UKI provides.

### Recovery Path if Headless Boot Fails After TPM2 Key Rotation

Because `duduclaw-data-open.sh` unlocks `/data` non-interactively (`headless=yes,tries=1`),
a mismatched PCR 7/11 policy or Secure Boot state will leave `/data` locked
(`/run/duduclaw-tpm-status.json` reports `"mode":"needs-recovery"`) without
prompting on the console. Note two important platform constraints:

- **Shipping images lock interactive `root` login** and do not provide an
  unauthenticated root shell on the installed production OS.
- **The Live installer ISO boots an unsigned `bzImage`**, so its UEFI PCR 7
  measurement differs from your installed, Secure-Boot-signed UKI. **Do not**
  bind a target PCR 7 TPM2 policy from inside the Live ISO environment — a
  policy sealed under Live ISO PCR 7 will fail to unseal under your signed UKI.

Use the following **two-stage recovery procedure** to preserve `/data` and
restore unattended headless boot:

#### Stage (a): Unlock, Verify, and Preserve the Recovery Keyslot in the Live ISO

1. Boot the **DuDuClaw OS Live installer ISO** (or any standard Linux live USB
   with `cryptsetup` and `systemd-cryptenroll`).
2. Identify the `/data` LUKS2 partition and verify your offline recovery key
   unlocks and mounts it cleanly:

```bash
lsblk -o NAME,FSTYPE,PARTUUID,SIZE

# Unlock LUKS2 interactively using your backed-up recovery key:
cryptsetup open --type luks2 /dev/disk/by-partuuid/<DATA_PARTUUID> duduclaw-data

# Verify /data mounts cleanly (and back up critical files if desired):
mkdir -p /mnt/data
mount /dev/mapper/duduclaw-data /mnt/data
ls -la /mnt/data
umount /mnt/data
cryptsetup close duduclaw-data
```

3. Inspect keyslots with `cryptsetup luksDump /dev/disk/by-partuuid/<DATA_PARTUUID>`.
   **Keep your verified recovery keyslot intact and do NOT wipe any existing
   TPM2 keyslot during Stage (a).** Only remove a superseded TPM2 keyslot after
   a replacement TPM2 slot has been enrolled and verified on a real reboot in
   Stage (b).

#### Stage (b): Re-bind TPM2 Under Your Own Self-Signed Maintenance Boot Media and Verify Before Wiping

Because TPM2 PCR 7 must reflect your real enrolled Secure Boot chain (`PK`/
`KEK`/`db` + your `db.crt`), and shipping images lock interactive `root` login
(so they do not provide an interactive recovery shell when `data.mount` fails),
perform TPM2 re-enrollment from a **separate, conflict-free maintenance boot
image signed with your same `db.key`/`db.crt`** (fulfilling GPL-3.0 §6
Installation Information) with an attached physical display/keyboard or serial
console.

> **Verification status note:** This dual-disk maintenance re-enrollment flow
> is derived from the repository's verified Secure Boot, `dm-verity`,
> `duduclaw-data-open`, and `/etc/fstab` implementation, and is pending live
> end-to-end verification on dual-disk physical hardware.

1. **Prepare a conflict-free maintenance boot image on external USB signed with
   your same `db.key`/`db.crt` (WITHOUT `tpm-luks.yml` and WITHOUT duplicate
   `PARTLABEL=ESP` / `PARTLABEL=duduclaw-data`)**:
   - **Do NOT** include `meta-duduclaw/kas/tpm-luks.yml` or keep the shipping
     `/etc/fstab` `PARTLABEL=duduclaw-data /data` mount in the maintenance
     media: `duduclaw-data-open-generator` emits `generator.early/data.mount`
     (which conflicts with `systemd.mask=data.mount` and with a mandatory
     `/etc/fstab` entry), and duplicate `PARTLABEL=ESP` / `PARTLABEL=duduclaw-data`
     partitions across the external USB and internal NVMe cause mount and device
     ambiguity. Likewise, do not rely on OE-core's removed `debug-tweaks`
     feature or systemd's `rescue.target` / `emergency.target` (which
     `duduclaw-rescue` masks to `/dev/null`).
   - Use either of these two conflict-free options on a dedicated **external USB
     flash drive** (never flashing onto the internal NVMe disk, and never
     copying only a maintenance `.efi` onto the internal ESP):
     - **Option (i) — Self-signed RAM/squashfs maintenance boot image
       (recommended):** Build or take a RAM/squashfs Linux maintenance UKI or
       EFI kernel containing `cryptsetup`, `systemd-cryptenroll`, and
       `tpm2-tools`, sign the EFI image with your **same** `db.key`/`db.crt`
       via `sbsign`, and copy **only the public key** `pcr-public.pem` (never
       `pcr-private.pem`) onto the USB media. Because it boots purely in RAM
       without mounting internal disks, it has zero `PARTLABEL` and zero
       `generator.early/data.mount` conflicts.
     - **Option (ii) — Self-signed Yocto maintenance USB image derived from
       `duduclaw-image-appliance-test.bb` without `tpm-luks.yml`:** Start from
       `meta-duduclaw/recipes-core/images/duduclaw-image-appliance-test.bb`
       (`DUDUCLAW_IMAGE_TEST_LOGIN = "1"` enables OE-core Wrynose's
       `serial-autologin-root` and `empty-root-password`; optionally add
       `allow-root-login` for local `tty1` console login), **omit**
       `meta-duduclaw/kas/tpm-luks.yml` so `duduclaw-data-open-generator` is
       not installed, install `systemd-crypt` and `tpm2-tools`, give the USB
       image distinct GPT labels and UUIDs (for example `PARTLABEL=maint-esp` /
       `PARTLABEL=maint-data` and non-colliding `DUDUCLAW_AB_*_PARTUUID`
       values), remove the mandatory `PARTLABEL=duduclaw-data` (`/data`) line
       from the maintenance image's `/etc/fstab` **and** either rebind
       `duduclaw_ab_static_fstab`'s `/boot` entry from `PARTLABEL=ESP` to the
       maintenance USB's own `PARTUUID` (or `PARTLABEL=maint-esp`) or remove
       the `/boot` line from the maintenance `/etc/fstab` altogether (so dual-disk
       boot cannot mount the internal NVMe's `PARTLABEL=ESP`), sign with
       `meta-duduclaw/kas/sb-signing.yml` (`db.key`/`db.crt`), and copy only
       the public `pcr-public.pem` onto the USB media.
   - **Why `tpm-luks.yml` is not needed on the maintenance image:** UEFI Secure
     Boot **PCR 7** depends on your enrolled `PK`/`KEK`/`db` and the `db.crt`
     that verified the maintenance EFI binary — identical to your production UKI
     because both are signed by the same `db.key`/`db.crt`. Signed **PCR 11**
     (`--tpm2-public-key=<path-to-your-pcr-public.pem> --tpm2-public-key-pcrs=11`)
     binds the LUKS2 policy to your **RSA-2048 public key (`pcr-public.pem`)**,
     **not** to the maintenance image's own PCR 11 measurement — so a TPM2
     keyslot enrolled from this maintenance environment unseals cleanly under
     your production UKI signed by the matching `pcr-private.pem`.
2. **Boot the external maintenance USB drive** via the UEFI boot menu (with a
   physical display/keyboard or serial console attached and Secure Boot enabled
   under your enrolled `PK`/`KEK`/`db`). The internal NVMe disk — including
   partition 6 (`/data`, `PARTUUID=dedec1a0-0000-4000-8000-00000000000f` on the
   A/B+verity layout) — stays completely untouched. Confirm Secure Boot is
   active, locate the internal NVMe `/data` LUKS2 partition explicitly
   (`TRAN=nvme`, `FSTYPE=crypto_LUKS`, typically `/dev/nvme0n1p6`), and verify
   your offline recovery key unlocks it cleanly:

```bash
# Confirm Secure Boot is active under your enrolled keys (PCR 7 matches db.crt):
bootctl status

# Identify the internal NVMe /data LUKS2 partition (e.g., /dev/nvme0n1p6) explicitly:
lsblk -o NAME,MODEL,TRAN,FSTYPE,PARTLABEL,PARTUUID,SIZE

# Verify your offline recovery key unlocks the internal NVMe /data partition cleanly,
# then close the mapping (replace /dev/nvme0n1p6 with your verified internal NVMe /data node):
cryptsetup open --type luks2 /dev/nvme0n1p6 duduclaw-data
cryptsetup close duduclaw-data
```

3. **Add the new TPM2 keyslot** on the internal NVMe `/data` partition bound to
   current target PCR 7 and your staged `pcr-public.pem` for signed PCR 11
   (authenticating with your offline recovery key when prompted; **do not wipe
   any existing slot yet**):

```bash
systemd-cryptenroll \
  --tpm2-device=auto \
  --tpm2-pcrs=7 \
  --tpm2-public-key=/path/to/pcr-public.pem \
  --tpm2-public-key-pcrs=11 \
  /dev/nvme0n1p6
```

   *(Alternatively, for a clean reprovision after backing up `/data` in Stage
   (a), reformatting the internal NVMe `/data` partition as a pristine `ext4`
   labeled `duduclaw-new` causes `duduclaw-data-open.sh` to re-seal it
   automatically to your booted production UKI's PCR 7 +
   `/run/systemd/tpm2-pcr-public-key.pem` on first boot.)*
4. **Unplug the external maintenance USB drive and reboot into your internal
   NVMe production self-signed UKI** without manual intervention, and confirm
   unattended headless unlock succeeds
   (`/run/duduclaw-tpm-status.json` reports `"mode":"luks-unlocked","detail":"ok"`).
5. **Only after** confirming unattended boot succeeds under the new TPM2 slot
   (and while keeping the verified recovery keyslot intact), boot the external
   maintenance USB drive once more, inspect `cryptsetup luksDump /dev/nvme0n1p6`,
   and wipe only the superseded old TPM2 keyslot by its exact slot ID:

```bash
systemd-cryptenroll --wipe-slot=<OLD_TPM2_SLOT_ID> /dev/nvme0n1p6
```

---

## 7. Verification Checklist

After booting your modified, self-signed system, confirm the full chain:

```bash
# 1. Confirm Secure Boot is enabled under your enrolled keys:
bootctl status

# 2. Confirm the EFI image signature against your db.crt:
sbverify --cert "$HOME/.my-duduclaw-sb/db.crt" /boot/EFI/Linux/duduclaw-os_*.efi

# 3. Confirm dm-verity is active on the root device (mapper name: duduclaw-vroot):
veritysetup status duduclaw-vroot || dmsetup status duduclaw-vroot

# 4. Confirm TPM2 unlock status (when TPM2 is enabled):
cat /run/duduclaw-tpm-status.json
```

---

## 8. Corresponding Source and Support

- Complete Corresponding Source Code and build layers:
  <https://github.com/zhixuli0406/DuDuClaw-OS>
- Three-year Written Offer for Corresponding Source Code:
  [WRITTEN-OFFER.txt](../../WRITTEN-OFFER.txt)
- Compliance inquiries: **Dudu Technology Ltd.** — `info@dudustudio.monster`
