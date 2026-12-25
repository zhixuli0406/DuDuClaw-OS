#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/bin"
export PATH="$tmp/bin:$PATH"

fail() { echo "trust-chain: $*" >&2; exit 1; }
assert_equal() {
    [[ "$1" == "$2" ]] || fail "expected '$2', got '$1'"
}

boot_native=meta-duduclaw/recipes-core/systemd/systemd-boot-native_%.bbappend
grep -Fxq 'inherit python3native' "$boot_native" ||
    fail "systemd-boot-native must include Python in its native sysroot"
grep -Fxq 'addtask install after do_prepare_recipe_sysroot' "$boot_native" ||
    fail "systemd-boot-native must prepare its recipe sysroot before do_install"

check_ovmf_tpm_bbappend() {
    python3 -B - "$1" <<'PYOVMF'
import sys
from pathlib import Path

expected = 'PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"'
path = Path(sys.argv[1])
if not path.is_file():
    sys.exit(f"missing {path}")

raw_lines = path.read_text(encoding="utf-8").splitlines()
active_lines = []
for line in raw_lines:
    if line.rstrip().endswith("\\"):
        sys.exit(f"line continuation is not allowed in {path}: {line!r}")
    stripped = line.strip()
    if not stripped or stripped.startswith("#"):
        continue
    active_lines.append(line)

if active_lines != [expected]:
    sys.exit(f"expected single exact assignment {expected!r}, got {active_lines!r}")
PYOVMF
}

ovmf_bbappend=meta-duduclaw/recipes-core/ovmf/ovmf_git.bbappend
check_ovmf_tpm_bbappend "$ovmf_bbappend" ||
    fail "ovmf_git.bbappend must contain only the exact PACKAGECONFIG[tpm] assignment"

# Negative fixtures: reject disabled-field matches, extra PACKAGECONFIG fields,
# backslash continuations, extra assignments, overwrites, clears, overrides,
# comment-only definitions, weak defaults, and legacy TPM_ENABLE.
ovmf_fixture="$tmp/ovmf-fixture.bbappend"
require_ovmf_rejection() {
    local label="$1"
    if check_ovmf_tpm_bbappend "$ovmf_fixture" 2>"$tmp/out"; then
        fail "ovmf_git.bbappend gate accepted invalid case: $label"
    fi
}
printf 'PACKAGECONFIG[tpm] = ",-D TPM2_ENABLE=TRUE,,"\n' > "$ovmf_fixture"
require_ovmf_rejection "flag only in disable field"
printf 'PACKAGECONFIG[tpm] = "-D OTHER=TRUE,-D TPM2_ENABLE=TRUE,,"\n' > "$ovmf_fixture"
require_ovmf_rejection "flag in disable field with other enable flag"
printf 'PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,,,,"'"\n" > "$ovmf_fixture"
require_ovmf_rejection "7-field PACKAGECONFIG"
printf '%s\n%s\n' \
    'PACKAGECONFIG[tpm] = "\' \
    '-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"' > "$ovmf_fixture"
require_ovmf_rejection "backslash line continuation in assignment"
printf '%s\n%s\n' \
    '# comment \' \
    'PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"' > "$ovmf_fixture"
require_ovmf_rejection "backslash continuation on comment line"
printf '%s\n%s\n' \
    'PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,," \' \
    '# trailing comment' > "$ovmf_fixture"
require_ovmf_rejection "trailing backslash continuation"
printf '%s\n%s\n' \
    'PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"' \
    'PACKAGECONFIG[tpm] = "-D OTHER=TRUE,-D OTHER=FALSE,,"' > "$ovmf_fixture"
require_ovmf_rejection "subsequent overwrite"
printf '%s\n%s\n' \
    'PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"' \
    'PACKAGECONFIG[tpm] = ""' > "$ovmf_fixture"
require_ovmf_rejection "subsequent clear"
printf '%s\n%s\n' \
    'PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"' \
    'PACKAGECONFIG:remove = "tpm"' > "$ovmf_fixture"
require_ovmf_rejection "extra PACKAGECONFIG:remove assignment"
printf '%s\n%s\n' \
    'PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"' \
    'PACKAGECONFIG[tpm]:remove = "-D TPM2_ENABLE=TRUE"' > "$ovmf_fixture"
require_ovmf_rejection "subsequent :remove override"
printf '%s\n%s\n' \
    'PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"' \
    'unset PACKAGECONFIG[tpm]' > "$ovmf_fixture"
require_ovmf_rejection "subsequent unset"
printf '# PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"\n' > "$ovmf_fixture"
require_ovmf_rejection "commented-out assignment"
printf 'PACKAGECONFIG[tpm] ?= "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"\n' > "$ovmf_fixture"
require_ovmf_rejection "weak default assignment"
printf 'PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE -D TPM_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"\n' > "$ovmf_fixture"
require_ovmf_rejection "obsolete TPM_ENABLE flag"
printf 'PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE -D TPM2_ENABLE=FALSE,-D TPM2_ENABLE=FALSE,,"\n' > "$ovmf_fixture"
require_ovmf_rejection "enable field overridden to FALSE"

cat > "$tmp/bin/docker" <<'MOCK'
#!/bin/sh
echo 'Docker must not run during plan or dry-run' >&2
exit 97
MOCK
chmod +x "$tmp/bin/docker"

base=meta-duduclaw/kas/duduclaw-os.yml
serial=meta-duduclaw/kas/serial1.yml
sb=meta-duduclaw/kas/sb-signing.yml
linux_builder=meta-duduclaw/kas/release-linux-builder.yml
output="$(env -u DUDUCLAW_OS_KAS_OVERLAY scripts/release-os.sh build --dry-run)"
[[ "$output" == *"kas config: $base:$serial"* ]] || fail "default overlay"
output="$(DUDUCLAW_OS_KAS_OVERLAY= scripts/release-os.sh build --dry-run)"
[[ "$output" == *"kas config: $base"$'\n'* ]] || fail "disabled overlay"
output="$(DUDUCLAW_OS_KAS_OVERLAY="$linux_builder:$sb" scripts/release-os.sh plan)"
[[ "$output" == *"$base:$linux_builder:$sb"* ]] || fail "plan chain order"
output="$(DUDUCLAW_OS_KAS_OVERLAY="$serial:$sb" scripts/release-os.sh build --dry-run)"
[[ "$output" == *"kas config: $base:$serial:$sb"* ]] || fail "dry-run chain order"
cp "$sb" "$tmp/overlay with spaces.yml"
output="$(DUDUCLAW_OS_KAS_OVERLAY="$serial:$tmp/overlay with spaces.yml" scripts/release-os.sh build --dry-run)"
[[ "$output" == *"kas config: $base:$serial:$tmp/overlay with spaces.yml"* ]] || fail "overlay path with spaces"

for bad in ":$sb" "$sb:" "$serial::$sb" "$serial:$tmp/missing.yml" "$tmp/missing.yml:$sb"; do
    if DUDUCLAW_OS_KAS_OVERLAY="$bad" scripts/release-os.sh plan >"$tmp/out" 2>&1; then
        fail "invalid overlay chain accepted: $bad"
    fi
    grep -Eq 'empty entry|overlay does not exist' "$tmp/out" || fail "invalid overlay diagnostic"
done

installer=meta-duduclaw/recipes-duduclaw/duduclaw-os-installer/files/duduclaw-os-install.sh
# Load only the lookup function: never execute the installer or write a device.
sed -n '/^find_data_partition() {$/,/^}$/p' "$installer" > "$tmp/lookup"
source "$tmp/lookup"
cat > "$tmp/bin/lsblk" <<'MOCK'
#!/bin/sh
case "$*" in
    '-lnpo NAME,TYPE /dev/vda')
        printf '%s\n' '/dev/vda disk' '/dev/vda1 part' '/dev/vda4 part'
        ;;
    '-lnpo NAME,TYPE /dev/nvme0n1')
        printf '%s\n' '/dev/nvme0n1 disk' '/dev/nvme0n1p4 part' '/dev/nvme0n1p6 part'
        ;;
    '-srnpo NAME,TYPE /dev/mapper/duduclaw-vroot')
        printf '%s\n' '/dev/dm-0 dm' '/dev/nvme0n1p2 part' '/dev/nvme0n1 disk' \
            '/dev/nvme0n1p3 part' '/dev/nvme0n1 disk'
        if [ "${AMBIGUOUS:-0}" = 1 ]; then
            printf '%s\n' '/dev/vda3 part' '/dev/vda disk'
        fi
        ;;
    '-srnpo NAME,TYPE /dev/vda2')
        printf '%s\n' '/dev/vda2 part' '/dev/vda disk'
        ;;
    *) exit 1 ;;
esac
MOCK
cat > "$tmp/bin/blkid" <<'MOCK'
#!/bin/sh
[ "$1 $2 $3" = '-p -o export' ] || exit 99
case "$4" in
    /dev/vda4) echo PART_ENTRY_NAME=duduclaw-data ;;
    /dev/nvme0n1p4)
        [ "${AMBIGUOUS:-0}" = 0 ] || echo PART_ENTRY_NAME=duduclaw-data
        ;;
    /dev/nvme0n1p6)
        [ "${MISSING:-0}" = 0 ] || exit 2
        echo PART_ENTRY_UUID=dedec1a0-0000-4000-8000-00000000000f
        ;;
    /dev/vda1) echo PART_ENTRY_NAME=duduclaw-data-backup ;;
    *) exit 2 ;;
esac
MOCK
chmod +x "$tmp/bin/lsblk" "$tmp/bin/blkid"
assert_equal "$(find_data_partition /dev/vda)" /dev/vda4
assert_equal "$(find_data_partition /dev/nvme0n1)" /dev/nvme0n1p6
if AMBIGUOUS=1 find_data_partition /dev/nvme0n1; then fail "ambiguous data partitions accepted"; fi
if MISSING=1 find_data_partition /dev/nvme0n1; then fail "missing data partition accepted"; fi
if find_data_partition /dev/missing; then fail "missing disk accepted"; fi

cat > "$tmp/bin/findmnt" <<'MOCK'
#!/bin/sh
echo "$ROOT_FIXTURE"
MOCK
cat > "$tmp/bin/systemd-repart" <<'MOCK'
#!/bin/sh
printf '%s\n' "$*" >> "$REPART_CALLS"
MOCK
chmod +x "$tmp/bin/findmnt" "$tmp/bin/systemd-repart"
repart=meta-duduclaw/recipes-duduclaw/duduclaw-firstboot/files/duduclaw-firstboot-repart.sh
# Redirect the stamp to the fixture; all device-related commands are mocked.
sed "s|^STAMP=.*|STAMP=$tmp/stamp|" "$repart" > "$tmp/repart.sh"
export REPART_CALLS="$tmp/repart-calls"
run_repart() {
    : > "$REPART_CALLS"
    ROOT_FIXTURE="$1" bash "$tmp/repart.sh" >"$tmp/out" 2>&1
    assert_equal "$(cat "$REPART_CALLS")" "$2"
}
run_repart /dev/mapper/duduclaw-vroot '--dry-run=no --definitions=/usr/lib/repart.d /dev/nvme0n1'
run_repart /dev/vda2 '--dry-run=no --definitions=/usr/lib/repart.d /dev/vda'
AMBIGUOUS=1 run_repart /dev/mapper/duduclaw-vroot ''
run_repart /dev/unknown ''
run_repart '' ''

# Exercise the real generator with sandboxed device paths and blkid exports.
data_files=meta-duduclaw/recipes-duduclaw/duduclaw-data-open/files
touch "$tmp/data-device"
sed -e "s|^DATA_DEV=.*|DATA_DEV=$tmp/data-device|" \
    -e "s|/dev/tpm0|$tmp/tpm0|g" -e "s|/dev/tpmrm0|$tmp/tpmrm0|g" \
    -e "s|/run/duduclaw-tpm-|$tmp/duduclaw-tpm-|g" \
    "$data_files/duduclaw-data-open-generator" > "$tmp/data-generator"
mv "$tmp/bin/blkid" "$tmp/lookup-blkid"
cat > "$tmp/bin/blkid" <<'MOCK'
#!/bin/sh
[ "$FS_TYPE" != unavailable ] || exit 2
printf 'TYPE=%s\nLABEL=%s\n' "$FS_TYPE" "$FS_LABEL"
MOCK
chmod +x "$tmp/bin/blkid"
check_data_state() {
    local type="$1" label="$2" tpm="$3" expected="$4"
    rm -rf "$tmp/early"
    rm -f "$tmp/tpm0" "$tmp/duduclaw-tpm-status.json"
    if [[ "$tpm" == yes ]]; then touch "$tmp/tpm0"; fi
    FS_TYPE="$type" FS_LABEL="$label" bash "$tmp/data-generator" "$tmp/normal" "$tmp/early"
    if [[ "$expected" == mapper ]]; then
        grep -qx 'What=/dev/mapper/duduclaw-data' "$tmp/early/data.mount"
        grep -qx 'Requires=duduclaw-data-open.service' "$tmp/early/data.mount"
        [[ -e "$tmp/duduclaw-tpm-managed-data" ]]
    else
        [[ ! -e "$tmp/early/data.mount" && ! -e "$tmp/duduclaw-tpm-managed-data" ]]
        grep -q "\"mode\":\"$expected\"" "$tmp/duduclaw-tpm-status.json"
    fi
}
check_data_state crypto_LUKS '' yes mapper
check_data_state crypto_LUKS '' no mapper
check_data_state ext4 duduclaw-new yes mapper
check_data_state ext4 duduclaw-data yes plain-legacy-upgrade
check_data_state ext4 duduclaw-new no plain-fail-open
check_data_state ext4 duduclaw-data no plain-fail-open
rm -rf "$tmp/early"
rm -f "$tmp/duduclaw-tpm-status.json"
touch "$tmp/tpm0"
FS_TYPE=unavailable FS_LABEL= bash "$tmp/data-generator" "$tmp/normal" "$tmp/early"
[[ ! -e "$tmp/early/data.mount" && ! -e "$tmp/duduclaw-tpm-status.json" ]] ||
    fail "unavailable device replaced the plain fstab mount"
mv "$tmp/lookup-blkid" "$tmp/bin/blkid"

# Use the staging code on a disposable tree with no block-device commands.
# Redirect the inventory tempfile to this fixture on non-Linux hosts.
sed -e '/^main "\$@"$/d' -e "s|/run/duduclaw-data-inventory|$tmp/inventory|" \
    -e "s|^HANDOFF=.*|HANDOFF=$tmp/handoff|" \
    "$data_files/duduclaw-data-open.sh" > "$tmp/staging.sh"
mkdir -p "$tmp/plain/duduclaw-kiosk/shell" "$tmp/plain/duduclaw" "$tmp/handoff"
for file in duduclaw-kiosk/shell/oobe_state.json duduclaw/pending-account.json duduclaw/pending-network.json; do
    printf '{"fixture":"%s"}\n' "$file" > "$tmp/plain/$file"
done
# GNU stat syntax is required by the target script; translate it on macOS.
cat > "$tmp/bin/stat" <<'MOCK'
#!/bin/sh
case "$(uname)" in
    Darwin) case "$2" in
        %s) exec /usr/bin/stat -f %z "$4" ;;
        %h) exec /usr/bin/stat -f %l "$4" ;;
    esac ;;
esac
exec /usr/bin/stat "$@"
MOCK
chmod +x "$tmp/bin/stat"
run_stage() { bash -c 'source "$1"; stage_installer_files "$2"' _ "$tmp/staging.sh" "$tmp/plain"; }
run_stage || fail "installer handoff rejected valid input"
for file in duduclaw-kiosk/shell/oobe_state.json duduclaw/pending-account.json duduclaw/pending-network.json; do
    cmp "$tmp/plain/$file" "$tmp/handoff/payload/$file"
    [[ "$(find "$tmp/handoff/payload/$file" -perm 0600 -print)" ]]
done
mkdir "$tmp/plain/duduclaw/system"
touch "$tmp/plain/duduclaw/system/.provisioned"
if run_stage; then fail "provisioned data accepted for conversion"; fi
rm "$tmp/plain/duduclaw/system/.provisioned"
rmdir "$tmp/plain/duduclaw/system"
rm "$tmp/plain/duduclaw/pending-account.json"
ln -s "$tmp/plain/duduclaw/pending-network.json" "$tmp/plain/duduclaw/pending-account.json"
if run_stage; then fail "symlink accepted for handoff"; fi
rm "$tmp/plain/duduclaw/pending-account.json"
dd if=/dev/zero of="$tmp/plain/duduclaw/pending-account.json" bs=1048576 count=1 2>/dev/null
if run_stage; then fail "oversized aggregate handoff accepted"; fi
rm "$tmp/bin/stat"

# Fault injection uses shell functions and private directories. These cases
# never mount a filesystem, touch a GPT or enroll a real key.
sed -e '/^main "\$@"$/d' -e "s|/dev/tpm0|$tmp/tpm0|g" \
    -e "s|/run/duduclaw-data-|$tmp/runtime/data-|g" \
    -e "s|/sys/firmware/efi/efivars/SecureBoot-[a-f0-9-]*|$tmp/runtime/secure-boot|" \
    "$data_files/duduclaw-data-open.sh" > "$tmp/runtime-open.sh"
mkdir "$tmp/runtime"
printf '\000\000\000\000\001' > "$tmp/runtime/secure-boot"
cat > "$tmp/runtime-fixture.sh" <<'MOCK'
source "$1/runtime-open.sh"
fixture="$(cd "$1/runtime" && pwd -P)"
scenario="$2"
STATUS_FILE="$fixture/status.json"
HANDOFF="$fixture/data-handoff"
DATA_DEV="$fixture/partition"
PUBLIC_KEY="$fixture/public"
SIGNATURE="$fixture/signature"
tpm_present=true
printf 'fixture' > "$PUBLIC_KEY"
printf 'fixture' > "$SIGNATURE"
touch "$DATA_DEV"
findmnt() { echo /dev/testroot; }
parent_disk() { echo /dev/testdisk; }
lsblk() { printf '%s 0fc63daf-8483-4772-8e79-3d69d8477de4\n' "$DATA_DEV"; }
tune2fs() { printf 'Filesystem state: clean\n'; }
udevadm() { :; }
systemd-creds() {
    case "$*" in
        *' encrypt /dev/null -')
            [[ "$1" == --with-key=tpm2-with-public-key ]] || return 97
            [[ "$*" == *--tpm2-pcrs=7* && "$*" == *--tpm2-public-key-pcrs=11* ]] || return 98
            printf 'probe' ;;
        *' decrypt - -')
            [[ "$1" == --name=duduclaw-probe && "$2" == "--tpm2-signature=$SIGNATURE" ]] || return 99
            [[ "$(cat)" == probe && "$scenario" != signature-failure ]] ;;
    esac
}
mount() {
    local target="${!#}"
    if [[ "$scenario" == recovery ]]; then
        mkdir "$target/system"
        touch "$target/system/.enroll-recovery" "$target/system/recovery-key.pending"
    fi
}
umount() {
    if [[ "$scenario" == first-unmount && ! -e "$fixture/unmount-attempt" ]]; then
        touch "$fixture/unmount-attempt"
        return 1
    fi
    if [[ "$scenario" == recovery ]]; then
        [[ -z "$(find "$1/system" -name '.recovery-key.*')" ]] || return 99
        rm -r -- "$1/system"
    fi
}
stage_installer_files() {
    echo secret > "$HANDOFF/payload/installer.json"
}
stat() { echo 0:0:700; }
systemd-repart() {
    touch "$fixture/repart-called"
    [[ "$scenario" != repart-failure ]]
}
blkid() {
    if [[ "$scenario" == recovery ]]; then
        echo TYPE=crypto_LUKS
    elif [[ "$scenario" != publish-failure ]]; then
        echo crypto_LUKS
    fi
}
systemd-cryptsetup() { echo "$1" >> "$fixture/mapper"; }
systemd-cryptenroll() {
    echo "$*" > "$fixture/recovery-attempt"
    return 1
}
if [[ "$scenario" == recovery ]]; then
    main
else
    convert_to_luks
fi
MOCK
for case_name in signature-failure first-unmount repart-failure publish-failure recovery; do
    if bash "$tmp/runtime-fixture.sh" "$tmp" "$case_name" >"$tmp/out" 2>&1; then
        fail "runtime failure accepted: $case_name"
    fi
    case "$case_name" in
        signature-failure) detail=signed-pcr-preflight-failed ;;
        first-unmount) detail=factory-data-unmount-failed ;;
        repart-failure) detail=repart-failed ;;
        publish-failure) detail=repart-did-not-publish-luks ;;
        recovery) detail=recovery-enrollment-failed ;;
    esac
    grep -q "\"detail\":\"$detail\"" "$tmp/runtime/status.json" ||
        fail "wrong boot failure for $case_name"
    [[ ! -e "$tmp/runtime/data-handoff" ]] || fail "installer handoff leaked: $case_name"
    [[ -z "$(find "$tmp/runtime" -name 'data-source.*' -o -name 'data-init.*')" ]] ||
        fail "temporary mount leaked: $case_name"
    if [[ "$case_name" == signature-failure || "$case_name" == first-unmount ]]; then
        [[ ! -e "$tmp/runtime/repart-called" ]] || fail "repart ran before successful preparation"
    fi
done
grep -qx detach "$tmp/runtime/mapper" || fail "failed recovery left mapper attached"
grep -q -- '--tpm2-signature=' "$tmp/runtime/recovery-attempt" || fail "empty recovery file skipped enrollment"
grep -q recovery-enrollment-failed "$tmp/runtime/status.json" || fail "recovery failure did not reach status"
bash "$tmp/runtime-fixture.sh" "$tmp" success || fail "retry could not acquire a clean handoff"
[[ ! -e "$tmp/runtime/data-handoff" ]] || fail "successful conversion left installer data in tmpfs"

# The keygen must retain the policy identity across reruns.
sed -n '/^generate_pcr_keypair() ($/,/^generate_pcr_keypair$/p' meta-duduclaw/scripts/sb-keygen.sh > "$tmp/pcr-keygen"
mkdir "$tmp/keygen"
(
    die() { echo "$*" >&2; exit 1; }
    OUT_DIR="$tmp/keygen"
    source "$tmp/pcr-keygen"
    cp "$OUT_DIR/pcr-public.pem" "$tmp/original-public.pem"
    source "$tmp/pcr-keygen"
    cmp "$OUT_DIR/pcr-public.pem" "$tmp/original-public.pem"
    [[ "$(find "$OUT_DIR/pcr-private.pem" -perm 0400 -print)" ]]
    [[ "$(find "$OUT_DIR/pcr-public.pem" -perm 0444 -print)" ]]
) 2>"$tmp/out" || { cat "$tmp/out" >&2; fail "PCR keygen did not retain a valid RSA-2048 pair"; }

# Run the actual preflight body against fixtures, with stat reporting the
# backing filesystem and leaving all enrollment files synthetic.
sed -n "/^set -euo pipefail$/,/^KEYCHECK$/p" scripts/release-os.sh |
    awk '/^dir="\$1"$/ {copy=1} /^KEYCHECK$/ {exit} copy {print}' > "$tmp/keycheck.sh"
cat > "$tmp/bin/stat" <<'MOCK'
#!/bin/sh
case "$*" in
    '-f -c %T -- '*) echo "${KEY_FS:-tmpfs}" ;;
    '-c %a -- '*/pcr-private.pem) echo "${PCR_PRIVATE_MODE:-400}" ;;
    '-c %a -- '*/pcr-public.pem) echo "${PCR_PUBLIC_MODE:-444}" ;;
    '-c %a -- '*/db.key) echo "${KEY_MODE:-600}" ;;
    '-c %a -- '*/db.crt|'-c %a -- '*.auth) echo "${PUBLIC_MODE:-644}" ;;
    '-c %a -- '*) echo "${DIR_MODE:-700}" ;;
    *) exit 1 ;;
esac
MOCK
chmod +x "$tmp/bin/stat"
keys="$tmp/keys"
mkdir "$keys"
for name in db.key db.crt PK.auth KEK.auth db.auth; do
    printf 'fixture\n' > "$keys/$name"
done
bash "$tmp/keycheck.sh" "$keys"
if KEY_FS=ext2 bash "$tmp/keycheck.sh" "$keys" 2>"$tmp/out"; then fail "persistent key storage accepted"; fi
grep -q tmpfs "$tmp/out" || fail "missing tmpfs diagnostic"
if KEY_MODE=644 bash "$tmp/keycheck.sh" "$keys" 2>"$tmp/out"; then fail "publicly readable key accepted"; fi
grep -q permissions "$tmp/out" || fail "missing permissions diagnostic"
if DIR_MODE=1777 bash "$tmp/keycheck.sh" "$keys" 2>"$tmp/out"; then fail "public tmpfs accepted"; fi
grep -q 'directory permissions' "$tmp/out" || fail "missing directory permissions diagnostic"
if PUBLIC_MODE=664 bash "$tmp/keycheck.sh" "$keys" 2>"$tmp/out"; then fail "group-writable enrollment accepted"; fi
grep -q 'writable by group' "$tmp/out" || fail "missing public file permissions diagnostic"
DIR_MODE=500 KEY_MODE=400 bash "$tmp/keycheck.sh" "$keys"
if bash "$tmp/keycheck.sh" "$keys" 1 2>"$tmp/out"; then fail "missing PCR keypair accepted"; fi
# Use a synthetic signing pair. OpenSSL handles the PEM and key comparison.
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$keys/pcr-private.pem" 2>"$tmp/out"
openssl pkey -in "$keys/pcr-private.pem" -pubout -out "$keys/pcr-public.pem"
bash "$tmp/keycheck.sh" "$keys" 1
if PCR_PRIVATE_MODE=600 bash "$tmp/keycheck.sh" "$keys" 1 2>"$tmp/out"; then
    fail "writable PCR private key accepted"
fi
if PCR_PUBLIC_MODE=644 bash "$tmp/keycheck.sh" "$keys" 1 2>"$tmp/out"; then
    fail "writable PCR public key accepted"
fi
cp "$keys/pcr-public.pem" "$tmp/fixture-pcr-public.pem"
tpm_class=meta-duduclaw/classes/duduclaw-tpm.bbclass
sed -n '/^do_duduclaw_pcr_keys() {$/,/^}$/p' "$tpm_class" > "$tmp/pcr-task"
run_pcr_task() (
    set -e
    bbfatal() { echo "$*" >&2; exit 1; }
    export DUDUCLAW_TPM_ENABLE=1 DUDUCLAW_SB_ENABLE=1 DUDUCLAW_VERITY_ENABLE=1
    export DUDUCLAW_PCR_PRIVATE_KEY="$keys/pcr-private.pem"
    export DUDUCLAW_PCR_PUBLIC_KEY="$keys/pcr-public.pem"
    export DEPLOY_DIR_IMAGE="$tmp/pcr-deploy"
    source "$tmp/pcr-task"
    # macOS install does not support -D. Translate only this packaging call.
    install() {
        if [[ "$1" == -Dm ]]; then
            command install -d "${4%/*}"
            command install -m "$2" "$3" "$4"
        else
            command install "$@"
        fi
    }
    do_duduclaw_pcr_keys
)
run_pcr_task
cmp "$keys/pcr-public.pem" "$tmp/pcr-deploy/duduclaw-sb-keys/pcr-public.pem"
[[ ! -e "$tmp/pcr-deploy/duduclaw-sb-keys/pcr-private.pem" ]]
if DIR_MODE=1777 run_pcr_task 2>"$tmp/out"; then fail "BitBake accepted a shared PCR key directory"; fi
grep -q 'requires mode' "$tmp/out"
printf 'mismatched public key\n' > "$keys/pcr-public.pem"
if bash "$tmp/keycheck.sh" "$keys" 1 2>"$tmp/out"; then fail "mismatched PCR keypair accepted"; fi
if run_pcr_task 2>"$tmp/out"; then fail "BitBake accepted a mismatched PCR keypair"; fi
grep -q 'does not match' "$tmp/out"
rm "$keys/pcr-private.pem" "$keys/pcr-public.pem"

: > "$keys/db.auth"
if bash "$tmp/keycheck.sh" "$keys" 2>"$tmp/out"; then fail "empty enrollment payload accepted"; fi
grep -q db.auth "$tmp/out" || fail "missing enrollment diagnostic"
printf 'fixture\n' > "$keys/db.auth"
: > "$keys/PK.key"
if bash "$tmp/keycheck.sh" "$keys" 2>"$tmp/out"; then fail "unexpected private key accepted"; fi
grep -q 'unexpected entry' "$tmp/out" || fail "missing unexpected-entry diagnostic"
rm "$keys/PK.key"
mv "$keys/KEK.auth" "$tmp/kek-fixture"
ln -s "$tmp/kek-fixture" "$keys/KEK.auth"
if bash "$tmp/keycheck.sh" "$keys" 2>"$tmp/out"; then fail "symlinked enrollment payload accepted"; fi
grep -q KEK.auth "$tmp/out" || fail "missing symlink diagnostic"

# Exercise the BitBake task body without BitBake or actual signing material.
class=meta-duduclaw/classes/duduclaw-secure-boot.bbclass
sed -n '/^do_deploy_duduclaw_sb_keys() {$/,/^}$/p' "$class" > "$tmp/bb-task.sh"
mkdir "$tmp/deploy" "$tmp/deploy/duduclaw-sb-keys" "$tmp/signing"
rm "$keys/KEK.auth"
mv "$tmp/kek-fixture" "$keys/KEK.auth"
mv "$keys/db.key" "$keys/db.crt" "$tmp/signing/"
deploy_task() (
    set -e
    unset DUDUCLAW_SB_ENROLL_KEYDIR UKI_SB_KEY UKI_SB_CERT DUDUCLAW_SB_ENABLE
    export DEPLOY_DIR_IMAGE="$tmp/deploy"
    export DUDUCLAW_SB_ENABLE=0 UKI_SB_KEY='' UKI_SB_CERT='' DUDUCLAW_SB_ENROLL_KEYDIR=''
    if (( $# > 0 )); then export "$@"; fi
    bbfatal() { echo "$*" >&2; exit 1; }
    source "$tmp/bb-task.sh"
    do_deploy_duduclaw_sb_keys
)
require_task_failure() {
    local diagnostic="$1"
    shift
    if deploy_task "$@" 2>"$tmp/out"; then fail "BitBake task accepted: $diagnostic"; fi
    grep -q "$diagnostic" "$tmp/out" || fail "missing BitBake diagnostic: $diagnostic"
}
enroll="DUDUCLAW_SB_ENROLL_KEYDIR=$keys"
key="UKI_SB_KEY=$tmp/signing/db.key"
cert="UKI_SB_CERT=$tmp/signing/db.crt"
deploy_task
require_task_failure 'UKI_SB_KEY' "$enroll"
require_task_failure 'UKI_SB_KEY' "$enroll" "$cert"
require_task_failure 'UKI_SB_CERT' "$enroll" "$key"
require_task_failure 'DUDUCLAW_SB_ENROLL_KEYDIR' DUDUCLAW_SB_ENABLE=1
[[ ! -e "$tmp/deploy/duduclaw-sb-keys/PK.auth" ]] || fail "incomplete task staged enrollment"
for name in PK.key KEK.key db-backup.key offline-backup; do
    ln -s "$tmp/absent" "$keys/$name"
    require_task_failure "$name" "$enroll" "$key" "$cert"
    rm "$keys/$name"
done
: > "$tmp/signing/PK.key"
require_task_failure 'PK.key' "$enroll" "$key" "$cert"
rm "$tmp/signing/PK.key"
KEY_MODE=640 require_task_failure 'permissions' "$enroll" "$key" "$cert"
ln -s "$tmp/signing/db.key" "$tmp/db.key"
require_task_failure 'invalid' "$enroll" "UKI_SB_KEY=$tmp/db.key" "$cert"
ln -s "$tmp/signing/db.crt" "$tmp/db.crt"
require_task_failure 'invalid' "$enroll" "$key" "UKI_SB_CERT=$tmp/db.crt"
require_task_failure 'invalid' "$enroll" "$key" "UKI_SB_CERT=$tmp/signing"
mv "$keys/PK.auth" "$tmp/pk-fixture"
ln -s "$tmp/pk-fixture" "$keys/PK.auth"
require_task_failure 'PK.auth' "$enroll" "$key" "$cert"
rm "$keys/PK.auth"
mv "$tmp/pk-fixture" "$keys/PK.auth"
KEY_MODE=400 deploy_task "$enroll" "$key" "$cert"
for name in PK.auth KEK.auth db.auth; do
    cmp "$keys/$name" "$tmp/deploy/duduclaw-sb-keys/$name"
done
cmp "$tmp/signing/db.crt" "$tmp/deploy/duduclaw-sb-keys/db.crt"
[[ ! -e "$tmp/deploy/duduclaw-sb-keys/db.key" ]] || fail "private key was deployed"

# Check effective release metadata, including explicit Secure Boot enablement.
sed -n '/^metadata_value() {$/,/^}$/p; /^require_option_a_config() {$/,/^}$/p' scripts/release-os.sh > "$tmp/config-check"
source "$tmp/config-check"
valid_config='DUDUCLAW_VERITY_ENABLE="1"
UKI_SB_KEY="/workspace/sb-keys/db.key"
UKI_SB_CERT="/workspace/sb-keys/db.crt"
DUDUCLAW_SB_ENROLL_KEYDIR="/workspace/sb-keys"'
require_option_a_config "$valid_config"$'\n''DUDUCLAW_SB_ENABLE="1"'
tpm_config="$valid_config"$'\n''DUDUCLAW_SB_ENABLE="1"'$'\n''DUDUCLAW_TPM_ENABLE="1"'
if require_option_a_config "$tpm_config" 2>"$tmp/out"; then
    fail "TPM Option A accepted missing PCR keys"
fi
require_option_a_config "$tpm_config"$'\n''DUDUCLAW_PCR_PRIVATE_KEY="/workspace/sb-keys/pcr-private.pem"'$'\n''DUDUCLAW_PCR_PUBLIC_KEY="/workspace/sb-keys/pcr-public.pem"'

if require_option_a_config "$valid_config"$'\n''DUDUCLAW_SB_ENABLE="0"' 2>"$tmp/out"; then
    fail "Option A accepted explicit Secure Boot disablement"
fi

# Verify the exact asset boundary without creating multi-GiB fixtures.
sed -n '/^check_asset_bytes() {$/,/^}$/p' scripts/release-os.sh > "$tmp/size-check"
source "$tmp/size-check"
GH_ASSET_MAX_BYTES=2147483648
DUDUCLAW_OS_ALLOW_OVERSIZE=0 check_asset_bytes synthetic.iso 2147483647
if DUDUCLAW_OS_ALLOW_OVERSIZE=0 check_asset_bytes synthetic.iso 2147483648 2>"$tmp/out"; then
    fail "asset equal to the size cap accepted"
fi
grep -q '2 GiB' "$tmp/out" || fail "missing asset size diagnostic"
DUDUCLAW_OS_ALLOW_OVERSIZE=1 check_asset_bytes synthetic.iso 2147483648 2>"$tmp/out"
grep -q 'Warning' "$tmp/out" || fail "missing override warning"

# Exercise the release pipeline with the memory suffix accepted by zstd 1.5.7.
sed -n '/^verify_iso_payload() {$/,/^}$/p' scripts/release-os.sh > "$tmp/iso-check"
source "$tmp/iso-check"
builder_exec() { "$@"; }
cat > "$tmp/bin/bsdtar" <<'MOCK'
#!/bin/sh
[ "$#" -eq 3 ] && [ "$1" = -xOf ] && [ "$3" = duduclaw-install.wic.zst ] || exit 1
cat "$2"
MOCK
cat > "$tmp/bin/zstd" <<'MOCK'
#!/bin/sh
[ "$#" -eq 2 ] && [ "$1" = -dc ] && [ "$2" = --memory=1024MiB ] || exit 1
cat
MOCK
chmod +x "$tmp/bin/bsdtar" "$tmp/bin/zstd"
printf 'embedded WIC bytes\n' > "$tmp/fixture.iso"
cp "$tmp/fixture.iso" "$tmp/expected.wic"
verify_iso_payload "$tmp/fixture.iso" "$tmp/expected.wic" || fail "ISO payload comparison"
printf 'different WIC bytes\n' > "$tmp/expected.wic"
if verify_iso_payload "$tmp/fixture.iso" "$tmp/expected.wic" >"$tmp/out" 2>&1; then
    fail "mismatched ISO payload accepted"
fi
grep -q 'does not embed the selected WIC' "$tmp/out" || fail "missing ISO mismatch diagnostic"

# Pass a complete synthetic release through the Python verifier. Mock the
# external disk/PE tools while exercising the real byte and layout checks.
python3 -B - "$tmp" <<'PYTEST'
import base64
import hashlib
import importlib.util
import json
import struct
import subprocess
import sys
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("verify", "scripts/verify-os-trust-chain.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
fixture = Path(sys.argv[1])
deploy = fixture / "synthetic-release"
keys = deploy / "duduclaw-sb-keys"
keys.mkdir(parents=True)
version = "1.0.0-test"
prefix = f"duduclaw-os_{version}"
cert = b"fixture db DER"
other_cert = b"previous db DER"
(keys / "db.crt").write_text("-----BEGIN CERTIFICATE-----\n" +
                             base64.b64encode(cert).decode() + "\n-----END CERTIFICATE-----\n")


def auth(entry, signer=b"fixture PKCS7"):
    signature = bytes(16) + entry
    auth_header = bytes(16) + struct.pack("<IHH16s", 24 + len(signer), 0x0200, 0x0EF1, module.PKCS7_GUID)
    esl = struct.pack("<16sIII", module.X509_GUID, 28 + len(signature), 0, len(signature))
    return auth_header + signer + esl + signature


for name in ("PK.auth", "KEK.auth", "db.auth"):
    (keys / name).write_bytes(auth(cert if name == "db.auth" else other_cert))

wic = fixture / "fixture.wic"
wic.write_bytes(bytes(512) + b"root-a".ljust(512, b"\0") + b"tree".ljust(512, b"\0"))
root = deploy / f"{prefix}.root-a-content.ext4"
root.write_bytes(b"root-a")
(deploy / f"{prefix}.verity-x86-64.raw").write_bytes(b"tree")
roothash = "a" * 64
(deploy / f"{prefix}.verity-x86-64.roothash").write_text(roothash)
part_types = [
    "c12a7328-f81f-11d2-ba4b-00a0c93ec93b",
    "4f68bce3-e8cd-4db1-96e7-fbcaf984b709",
    "2c7357ed-ebd2-46d9-aec1-23d437ec2bf5",
    "4f68bce3-e8cd-4db1-96e7-fbcaf984b709",
    "2c7357ed-ebd2-46d9-aec1-23d437ec2bf5",
    "0fc63daf-8483-4772-8e79-3d69d8477de4",
]
names = ["ESP", prefix, f"duduclaw-verity_{version}", "_empty", "_empty", "duduclaw-data"]
parts = [
    {"type": kind, "uuid": f"dedec1a0-0000-4000-8000-00000000000{suffix}",
     "name": name, "attrs": attrs, "start": index, "size": 1}
    for index, (kind, suffix, name, attrs) in
    enumerate(zip(part_types, "eacbdf", names, ["", "", "", "GUID:60,63", "GUID:60,63", "GUID:59"]))
]
superblock = bytearray(1024)
superblock[0x38:0x3A] = b"\x53\xef"
superblock[0x78:0x88] = b"duduclaw-new".ljust(16, b"\0")
with wic.open("r+b") as image:
    image.seek(parts[5]["start"] * 512 + 1024)
    image.write(superblock)
table = {"partitiontable": {"label": "gpt", "sectorsize": 512, "partitions": parts}}
extra_cmdline = b""
pcr_public = (fixture / "fixture-pcr-public.pem").read_bytes()
(keys / "pcr-public.pem").write_bytes(pcr_public)
real_check_output = subprocess.check_output
pcr_der = real_check_output(
    ("openssl", "rsa", "-pubin", "-RSAPublicKey_out", "-outform", "DER"),
    input=pcr_public, stderr=subprocess.DEVNULL,
)
fingerprint = hashlib.sha256(pcr_der).hexdigest()
pcr_signature = {"sha256": [{"pcrs": [11], "pkfp": fingerprint, "pol": "a" * 64, "sig": "QUJD"}]}
pcr_missing_from = None
rescue_leaked_section = None
pcr_seen = set()


def mock_run(*args):
    if args[0] == "mcopy":
        name = args[-1].name
        if name.endswith(".auth"):
            contents = (keys / name).read_bytes()
        elif name == "loader.conf":
            contents = b"secure-boot-enroll force\n"
        else:
            contents = b"fixture PE"
        args[-1].write_bytes(contents)
    elif args[0] == "objcopy":
        if args[2].startswith(".pcrpkey=") and len(args) > 5 and isinstance(args[4], str) and args[4].startswith(".pcrsig="):
            pcr_seen.add(args[-2].name)
            if args[-2].name != pcr_missing_from:
                Path(args[2].split("=", 1)[1]).write_bytes(pcr_public + b"\0")
                Path(args[4].split("=", 1)[1]).write_text(json.dumps(pcr_signature))
            return
        if args[2].startswith((".pcrsig=", ".pcrpkey=")):
            section, out_path = args[2].split("=", 1)
            if args[-2].name == "rescue.efi" and rescue_leaked_section == section:
                Path(out_path).write_bytes(b"leaked-pcr-section")
            return
        part = 3 if args[-2].name.endswith(".slot-b.efi") else 1
        root_uuid, hash_uuid = parts[part]["uuid"], parts[part + 1]["uuid"]
        line = f"root=PARTUUID={root_uuid} hashdev=PARTUUID={hash_uuid} roothash={roothash}"
        Path(args[2].split("=", 1)[1]).write_bytes(extra_cmdline + line.encode() + b"\0\0")
    else:
        assert args[0] in {"sfdisk", "sbverify"}, args


def mock_check_output(args, **kwargs):
    if args[0] == "sfdisk":
        return json.dumps(table)
    return real_check_output(args, **kwargs)


def verify(tpm=False):
    with patch.object(module, "run", side_effect=mock_run), \
         patch.object(module.subprocess, "check_output", side_effect=mock_check_output):
        module.verify(wic, deploy, version, tpm)


def expect_failure(message, tpm=False):
    try:
        verify(tpm)
    except ValueError as error:
        assert message in str(error), error
    else:
        raise AssertionError(f"verification accepted {message}")


verify()
verify(tpm=True)
assert pcr_seen == {"slot-a.efi", f"{prefix}.slot-b.efi"}
rescue_leaked_section = ".pcrsig"
expect_failure("rescue UKI must not embed .pcrsig", tpm=True)
rescue_leaked_section = None
pcr_missing_from = "slot-a.efi"
expect_failure("missing PCR sections", tpm=True)
pcr_missing_from = None
pcr_signature["sha256"][0]["pcrs"] = [7]
expect_failure("missing signed PCR 11 policy", tpm=True)
pcr_signature["sha256"][0]["pcrs"] = [11]
pcr_signature["sha256"][0]["pkfp"] = "0" * 64
expect_failure("public key fingerprint mismatch", tpm=True)
pcr_signature["sha256"][0]["pkfp"] = fingerprint
(keys / "pcr-public.pem").write_bytes(pcr_public.replace(b"PUBLIC KEY-----\n", b"PUBLIC KEY-----\nA", 1))
expect_failure("embedded PCR public key differs", tpm=True)
(keys / "pcr-public.pem").write_bytes(pcr_public)
db_auth = keys / "db.auth"
db_auth.write_bytes(auth(other_cert))
expect_failure("db.crt is absent")
db_auth.write_bytes(auth(other_cert, signer=cert))
expect_failure("db.crt is absent")
db_auth.write_bytes(auth(cert)[:-1])
expect_failure("invalid EFI signature list")
db_auth.write_bytes(auth(cert))
kek_auth = keys / "KEK.auth"
kek_auth.write_bytes(bytes(64))
expect_failure("invalid EFI authentication header")
kek_auth.write_bytes(auth(other_cert))
extra_cmdline = b"quiet\0"
expect_failure("embedded NUL")
extra_cmdline = b""
root.write_bytes(b"root-b")
expect_failure("root-a-content.ext4 differs")
root.write_bytes(b"root-a")
parts[3]["attrs"] = "RequiredPartition GUID:60,63"
verify()
parts[3]["attrs"] = "GUID:59"
expect_failure("partition 4 lacks required attributes GUID:60,63 (attrs='GUID:59')")
parts[3]["attrs"] = "RequiredPartition"
expect_failure("partition 4 lacks required attributes GUID:60,63 (attrs='RequiredPartition')")
del parts[3]["attrs"]
expect_failure("partition 4 lacks required attributes GUID:60,63 (attrs='')")
parts[3]["attrs"] = "GUID:60,63"
parts[4]["attrs"] = "GUID:60"
expect_failure("partition 5 lacks required attributes GUID:60,63 (attrs='GUID:60')")
parts[4]["attrs"] = "GUID:60,63"
parts[5]["attrs"] = "GUID:60"
expect_failure("partition 6 lacks required attributes GUID:59 (attrs='GUID:60')")
parts[5]["attrs"] = "GUID:59"
parts[2]["name"] = "unexpected"
expect_failure("unexpected GPT partition labels")
PYTEST

echo "trust-chain: overlays, disk lookup, key safety, enrollment, GPT, cmdline, TPM state, installer handoff, recovery failures, signed PCR 11, asset cap and ISO payload fixtures passed"
