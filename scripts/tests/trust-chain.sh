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

# Run the actual preflight body against fixtures, with stat reporting the
# backing filesystem and leaving all enrollment files synthetic.
sed -n "/^set -euo pipefail$/,/^KEYCHECK$/p" scripts/release-os.sh |
    awk '/^dir="\$1"$/ {copy=1} /^KEYCHECK$/ {exit} copy {print}' > "$tmp/keycheck.sh"
cat > "$tmp/bin/stat" <<'MOCK'
#!/bin/sh
case "$*" in
    '-f -c %T -- '*) echo "${KEY_FS:-tmpfs}" ;;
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
import importlib.util
import json
import struct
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
table = {"partitiontable": {"label": "gpt", "sectorsize": 512, "partitions": parts}}
extra_cmdline = b""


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
        part = 3 if args[-2].name.endswith(".slot-b.efi") else 1
        root_uuid, hash_uuid = parts[part]["uuid"], parts[part + 1]["uuid"]
        line = f"root=PARTUUID={root_uuid} hashdev=PARTUUID={hash_uuid} roothash={roothash}"
        Path(args[2].split("=", 1)[1]).write_bytes(extra_cmdline + line.encode() + b"\0\0")
    else:
        assert args[0] in {"sfdisk", "sbverify"}, args


def verify():
    with patch.object(module, "run", side_effect=mock_run), \
         patch.object(module.subprocess, "check_output", return_value=json.dumps(table)):
        module.verify(wic, deploy, version)


def expect_failure(message):
    try:
        verify()
    except ValueError as error:
        assert message in str(error), error
    else:
        raise AssertionError(f"verification accepted {message}")


verify()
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

echo "trust-chain: overlays, disk lookup, key safety, enrollment, GPT, cmdline, asset cap and ISO payload fixtures passed"
