#!/usr/bin/env bash
# Validate the v1.88 maintenance integration without starting host services.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

layer=meta-duduclaw
dropbear="$layer/recipes-core/dropbear"
maint="$layer/recipes-duduclaw/duduclaw-maint"
sysd="$layer/recipes-duduclaw/duduclaw-sysd/files/duduclaw-sysd-src"
awk '$1 == "part" && $2 == "/" {
    for (i = 3; i <= NF; i++) if ($i == "--no-fstab-update") found = 1
} END { exit !found }' "$layer/files/wic/duduclaw-ab-bootdisk.wks.in"

python3 scripts/tests/maint-ssh-close.py --platform-root "$sysd"

python3 - "$dropbear" "$maint" "$sysd" <<'PY'
from pathlib import Path
import re
import sys

dropbear, maint, sysd = map(Path, sys.argv[1:])
source = (sysd / "src/maint_ssh/verify.rs").read_text()
argv = re.search(r"pub const EXPECTED_DROPBEAR_ARGV:.*?= \[(.*?)\];", source, re.S)
assert argv is not None
expected = "ExecStart=-" + " ".join(re.findall(r'"([^"]+)"', argv[1]))
session = (dropbear / "files/60-duduclaw-maint-dropbear.conf").read_text().splitlines()
socket = (dropbear / "files/60-duduclaw-maint-socket.conf").read_text().splitlines()
assert [line for line in session if line.startswith("ExecStart=")] == ["ExecStart=", expected]
assert all("BindsTo=duduclaw-sysd.service" in unit for unit in (session, socket))
assert 'SYSTEMD_AUTO_ENABLE:${PN} = "disable"' in (dropbear / "dropbear_%.bbappend").read_text().splitlines()
assert (maint / "files/maint-ssh.ready").read_bytes() == b"1\n"
print("maintenance-ssh: Dropbear policy matches the v1.88.0 sysd contract")
PY

fixture="$(mktemp -d)"
trap 'rm -rf -- "$fixture"' EXIT
etc="$fixture/etc"
units="$fixture/usr/lib/systemd/system"
stage="$fixture/usr/libexec/duduclaw"
home="$fixture/usr/share/duduclaw-maint"
wants="$etc/systemd/system/sockets.target.wants"
helper=duduclaw-maint-helper.socket
mkdir -p "$etc" "$units/duduclaw-gateway.service.d" "$stage" "$fixture/usr/lib/duduclaw"
mkdir -m 0555 -p "$home"
run_policy="$fixture/usr/lib/tmpfiles.d/duduclaw-maint-run.conf"
mkdir -p "$(dirname "$run_policy")"
install -m 0644 "$dropbear/files/duduclaw-maint-run.conf" "$run_policy"
mkdir -p "$wants" "$units/dropbear@.service.d" "$units/dropbear.socket.d"
cp "$maint/files/$helper" "$maint/files/duduclaw-maint-helper@.service" "$units/"
ln -s "/usr/lib/systemd/system/$helper" "$wants/$helper"
cp "$dropbear/files/60-duduclaw-maint-dropbear.conf" "$units/dropbear@.service.d/60-duduclaw-maint.conf"
cp "$dropbear/files/60-duduclaw-maint-socket.conf" "$units/dropbear.socket.d/60-duduclaw-maint.conf"
cp "$layer/recipes-duduclaw/duduclaw-firewall/files/nftables.conf" "$etc/"
touch "$units/duduclaw-gateway.service"
cp "$layer/recipes-duduclaw/duduclaw-ab-update/files/20-appliance-port.conf" \
    "$units/duduclaw-gateway.service.d/"
install -m 0644 "$maint/files/maint-ssh.ready" "$fixture/usr/lib/duduclaw/maint-ssh.ready"
printf 'duduclaw-maint:x:4800:4800::/usr/share/duduclaw-maint:/usr/libexec/duduclaw/maint-shell\n' > "$etc/passwd"
printf 'duduclaw-maint:x:4800:\n' > "$etc/group"
printf 'root:!:::::::\nduduclaw-maint:*:::::::\n' > "$etc/shadow"
printf '/usr/libexec/duduclaw/maint-shell\n' > "$etc/shells"
for tool in maint-shell maint-helper maint-ssh-close; do
    install -m 0700 /dev/null "$stage/$tool"
done
chmod 0755 "$stage/maint-shell"

# Execute the recipe functions with the same variable expansion as BitBake.
export IMAGE_ROOTFS="$fixture" bindir=/usr/bin sysconfdir=/etc nonarch_libdir=/usr/lib datadir=/usr/share \
    systemd_system_unitdir=/usr/lib/systemd/system libexecdir=/usr/libexec DUDUCLAW_IMAGE_TEST_LOGIN=0
bbfatal() { printf '%s\n' "$*" >&2; exit 1; }
eval "$(sed -n '/^duduclaw_ab_static_fstab () {$/,/^}$/p' "$layer/classes/duduclaw-ab-partflags.bbclass")"
eval "$(sed -n '/^duduclaw_check_shipping_rootfs () {$/,/^}$/p' "$layer/recipes-core/images/duduclaw-shipping-qa.inc")"
duduclaw_ab_static_fstab
duduclaw_check_shipping_rootfs
reject() {
    local expected="$1"
    if (duduclaw_check_shipping_rootfs) >"$fixture/result" 2>&1; then
        printf 'FAIL: rootfs QA accepted %s\n' "$expected" >&2
        exit 1
    fi
    grep -F "$expected" "$fixture/result"
}
mv "$run_policy" "$fixture/run-policy"
reject '0755 /run tmpfiles policy'
for rule in 'z /run 1777 root root -' 'Z /run 0755 root root -'; do
    printf '%s\n' "$rule" > "$run_policy"
    chmod 0644 "$run_policy"
    reject '0755 /run tmpfiles policy'
done
mv "$fixture/run-policy" "$run_policy"
for mount in /boot /data; do
    cp "$etc/fstab" "$fixture/fstab"
    printf 'UUID=12345678 %s auto defaults 0 0\n' "$mount" >> "$etc/fstab"
    reject 'GPT PARTLABEL mount'
    mv "$fixture/fstab" "$etc/fstab"
done
mv "$units/duduclaw-gateway.service.d/20-appliance-port.conf" "$fixture/port"
reject 'DUDUCLAW_PORT=18789'
mv "$fixture/port" "$units/duduclaw-gateway.service.d/20-appliance-port.conf"
mv "$fixture/usr/lib/duduclaw/maint-ssh.ready" "$fixture/marker"
reject 'readiness marker'
mv "$fixture/marker" "$fixture/usr/lib/duduclaw/maint-ssh.ready"
cp "$etc/fstab" "$fixture/fstab"
for option in nosuid nodev x-systemd.growfs; do
    awk -v opt="$option" 'BEGIN { OFS = "\t" } $2 == "/data" {
        n = split($4, options, ","); $4 = ""; sep = ""
        for (i = 1; i <= n; i++) if (options[i] != opt) { $4 = $4 sep options[i]; sep = "," }
    } { print }' "$fixture/fstab" > "$etc/fstab"
    reject 'GPT PARTLABEL mount'
done
mv "$fixture/fstab" "$etc/fstab"
printf '1' > "$fixture/usr/lib/duduclaw/maint-ssh.ready"
reject 'readiness marker'
printf '1\n\n' > "$fixture/usr/lib/duduclaw/maint-ssh.ready"
reject 'readiness marker'
install -m 0644 "$maint/files/maint-ssh.ready" "$fixture/usr/lib/duduclaw/maint-ssh.ready"

for entry in 'wheel:x:10:root,duduclaw-maint' 'duplicate:x:4800:'; do
    cp "$etc/group" "$fixture/group"
    printf '%s\n' "$entry" >> "$etc/group"
    reject 'duduclaw-maint account'
    mv "$fixture/group" "$etc/group"
done
cp "$etc/passwd" "$fixture/passwd"
for entry in 'duplicate:x:4800:1000::/:/bin/sh' 'other:x:1000:4800::/:/bin/sh'; do
    cp "$fixture/passwd" "$etc/passwd"
    printf '%s\n' "$entry" >> "$etc/passwd"
    reject 'duduclaw-maint account'
done
: > "$etc/passwd"
reject 'duduclaw-maint account'
mv "$fixture/passwd" "$etc/passwd"

chmod 0755 "$home"
reject 'empty root:root 0555'
touch "$home/unexpected"
chmod 0555 "$home"
reject 'empty root:root 0555'
rm "$home/unexpected"
chown 4800:4800 "$home"
reject 'empty root:root 0555'
chown 0:0 "$home"
for kind in file directory symlink; do
    case "$kind" in
        file) touch "$fixture/authorized_keys" ;;
        directory) mkdir "$fixture/authorized_keys" ;;
        symlink) ln -s /nonexistent "$fixture/authorized_keys" ;;
    esac
    reject 'no authorized_keys entries'
    if [ "$kind" = directory ]; then
        rmdir "$fixture/authorized_keys"
    else
        rm "$fixture/authorized_keys"
    fi
done
rm "$wants/$helper"
reject 'helper.socket must be installed and enabled'
ln -s '/usr/lib/systemd/system/other.socket' "$wants/$helper"
reject 'helper.socket enablement points to the wrong unit'
ln -sfn "../../../../usr/lib/systemd/system/$helper" "$wants/$helper"
for unit in 'dropbear@.service' dropbear.socket; do
    dropin="$units/$unit.d/60-duduclaw-maint.conf"
    mv "$dropin" "$fixture/dropin"
    reject 'Missing maintenance binding'
    mv "$fixture/dropin" "$dropin"
done
mv "$etc/nftables.conf" "$fixture/nft"
sed '/meta skuid 4800 counter reject/d' "$fixture/nft" > "$etc/nftables.conf"
reject 'maintenance SSH nftables rules'
mv "$fixture/nft" "$etc/nftables.conf"
duduclaw_check_shipping_rootfs
printf 'maintenance-ssh: valid rootfs accepted and incomplete rootfs rejected\n'
