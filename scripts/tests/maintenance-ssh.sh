#!/usr/bin/env bash
# Exercise key staging on a Linux filesystem as root, without changing accounts.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
dropbear="$root/meta-duduclaw/recipes-core/dropbear"
prepare="$dropbear/files/duduclaw-ssh-prepare.sh"
fixture="$(mktemp -d)"
fixture="$(cd "$fixture" && pwd -P)"
trap 'rm -rf -- "$fixture"' EXIT
key_dir="$fixture/maintenance-ssh"
key_file="$key_dir/authorized_keys"

expected() {
    grep -Fx -- "$1" "$2" >/dev/null || {
        printf 'FAIL: expected %s in %s\n' "$1" "$2" >&2
        exit 1
    }
}

rejected=0
reject() {
    local label="$1"
    shift
    if sh "$prepare" "$@" >"$fixture/result" 2>&1; then
        printf 'FAIL: accepted %s\n' "$label" >&2
        exit 1
    fi
    grep -F 'Maintenance SSH:' "$fixture/result" >/dev/null || {
        cat "$fixture/result" >&2
        printf 'FAIL: %s did not produce a validation error\n' "$label" >&2
        exit 1
    }
    rejected=$((rejected + 1))
}

reject "missing arguments"
reject "extra arguments" "$key_dir" "$fixture/connection" extra
reject "missing key directory" "$key_dir"
mkdir -m 0700 "$key_dir"
reject "missing key file" "$key_dir"
install -m 0600 /dev/null "$key_file"
reject "empty key file" "$key_dir"

ssh-keygen -q -N '' -t ed25519 -f "$fixture/ed25519"
ssh-keygen -q -N '' -t rsa -b 2048 -f "$fixture/rsa"
ssh-keygen -q -N '' -t ecdsa -b 256 -f "$fixture/ecdsa"
awk '{ print $1, $2 }' "$fixture/ed25519.pub" "$fixture/rsa.pub" "$fixture/ecdsa.pub" > "$fixture/normalized"
{
    printf '# administrator keys\n\n'
    cat "$fixture/ed25519.pub" "$fixture/rsa.pub" "$fixture/ecdsa.pub"
} > "$fixture/valid"
cat "$fixture/valid" > "$key_file"

chmod 0644 "$key_file"
reject "key file readable by other users" "$key_dir"
chmod 0600 "$key_file"
chmod 0750 "$key_dir"
reject "key directory accessible to the group" "$key_dir"
chmod 0700 "$key_dir"
chown 65534:65534 "$key_file"
reject "key file owned by another user" "$key_dir"
chown 0:0 "$key_file"
chmod 0770 "$fixture"
reject "group-writable parent" "$key_dir"
reject "trailing slash under a group-writable parent" "$key_dir/"
chmod 0700 "$fixture"
reject "trailing slash" "$key_dir/"
reject "path traversal" "$fixture/./maintenance-ssh"
reject "relative key path" maintenance-ssh

ln "$key_file" "$fixture/hard-keys"
reject "hard-linked key file" "$key_dir"
rm "$fixture/hard-keys"
mv "$key_file" "$fixture/real-keys"
ln -s "$fixture/real-keys" "$key_file"
reject "symlinked key file" "$key_dir"
rm "$key_file"
mv "$fixture/real-keys" "$key_file"
mv "$key_dir" "$fixture/real-key-dir"
ln -s "$fixture/real-key-dir" "$key_dir"
reject "symlinked key directory" "$key_dir"
rm "$key_dir"
mv "$fixture/real-key-dir" "$key_dir"

host_key="$key_dir/dropbear_rsa_host_key"
ln -s "$fixture/rsa" "$host_key"
reject "symlinked host key" "$key_dir"
rm "$host_key"
install -m 0644 "$fixture/rsa" "$host_key"
reject "host key with open permissions" "$key_dir"
chmod 0600 "$host_key"

printf '# no keys\n\n' > "$key_file"
reject "comment-only key file" "$key_dir"
printf 'ssh-dss AAAA\n' > "$key_file"
reject "unsupported algorithm" "$key_dir"
printf 'ssh-ed25519 ???=\n' > "$key_file"
reject "invalid base64 characters" "$key_dir"
printf 'ssh-ed25519 AAAA\n' > "$key_file"
reject "invalid binary key blob" "$key_dir"
sed 's/^ssh-ed25519 /ssh-rsa /' "$fixture/ed25519.pub" > "$key_file"
reject "declared type and binary type mismatch" "$key_dir"
cat "$fixture/valid" > "$key_file"
printf 'ssh-ed25519 AAAA\n' >> "$key_file"
reject "mixed valid and invalid keys" "$key_dir"
printf 'restrict %s\n' "$(cat "$fixture/ed25519.pub")" > "$key_file"
reject "authorized_keys options" "$key_dir"
cat "$fixture/valid" > "$key_file"
printf '# control\001character\n' >> "$key_file"
reject "control character in a comment" "$key_dir"
cat "$fixture/valid" > "$key_file"
printf '# control\000character\n' >> "$key_file"
reject "NUL byte in a comment" "$key_dir"
cat "$fixture/valid" > "$key_file"
awk 'BEGIN { printf "#%4096s\n", "" }' >> "$key_file"
reject "oversized line" "$key_dir"
cat "$fixture/valid" > "$key_file"
awk 'BEGIN { for (i = 0; i < 200; i++) printf "#%400s\n", "" }' >> "$key_file"
reject "oversized file with short lines" "$key_dir"
awk 'NR == 1 { for (i = 0; i < 65; i++) print }' "$fixture/normalized" > "$key_file"
reject "too many keys" "$key_dir"
cat "$fixture/valid" > "$key_file"

sh "$prepare" "$key_dir"
mkdir -m 0755 "$fixture/bin" "$fixture/connection"
reject "empty runtime path" "$key_dir" ""
reject "nonexistent runtime path" "$key_dir" "$fixture/missing"
reject "relative runtime path" "$key_dir" connection
reject "runtime path with trailing slash" "$key_dir" "$fixture/connection/"
ln -s "$fixture/connection" "$fixture/link"
reject "symlinked runtime directory" "$key_dir" "$fixture/link"
chmod 0775 "$fixture/connection"
reject "writable runtime directory" "$key_dir" "$fixture/connection"
chmod 0755 "$fixture/connection"
mkdir -m 0755 "$key_dir/runtime"
reject "runtime directory inside the credential store" "$key_dir" "$key_dir/runtime"
ln -s "$fixture" "$fixture/connection/keys"
reject "pre-existing symlink at the staging destination" "$key_dir" "$fixture/connection"
rm "$fixture/connection/keys"
# Map the image username to a numeric fixture user on the host.
export MAINTENANCE_TEST_CHOWN
MAINTENANCE_TEST_CHOWN="$(command -v chown)"
cat > "$fixture/bin/chown" <<'SH'
#!/bin/sh
set -eu
[ "$1" = duduclaw-maintenance:duduclaw-maintenance ]
shift
exec "$MAINTENANCE_TEST_CHOWN" 65534:65534 "$@"
SH
chmod +x "$fixture/bin/chown"
PATH="$fixture/bin:$PATH" sh "$prepare" "$key_dir" "$fixture/connection"
runtime_keys="$fixture/connection/keys"
[[ "$(stat -c '%u:%g:%a' "$runtime_keys")" == 65534:65534:700 ]]
[[ "$(stat -c '%u:%g:%a' "$runtime_keys/authorized_keys")" == 65534:65534:600 ]]
[[ "$(stat -c '%u:%g:%a' "$key_file")" == 0:0:600 ]]
cmp "$fixture/normalized" "$runtime_keys/authorized_keys"
cmp "$fixture/valid" "$key_file"
reject "pre-existing runtime snapshot" "$key_dir" "$fixture/connection"
if compgen -G "$fixture/connection/.stage.*" >/dev/null; then
    printf 'FAIL: staging directory was left behind\n' >&2
    exit 1
fi

session="$dropbear/files/duduclaw-maintenance-session.conf"
socket="$dropbear/files/duduclaw-maintenance-socket.conf"
expected 'SYSTEMD_AUTO_ENABLE:${PN} = "disable"' "$dropbear/dropbear_%.bbappend"
expected 'GROUPADD_PARAM:${PN} = "--system duduclaw-maintenance"' "$dropbear/dropbear_%.bbappend"
recipe="$dropbear/dropbear_%.bbappend"
hostkey="$dropbear/files/duduclaw-maintenance-hostkey.conf"
grep -F -- "--password '*'" "$recipe" >/dev/null
expected 'RDEPENDS:${PN} += "openssh-keygen"' "$recipe"
expected 'AssertPathIsMountPoint=/data' "$socket"
expected 'AssertPathIsMountPoint=/data' "$session"
expected 'AssertPathIsMountPoint=/data' "$hostkey"
expected 'Requires=dropbearkey.service' "$socket"
expected 'RuntimeDirectory=duduclaw-maintenance-ssh' "$socket"
expected 'RuntimeDirectoryMode=0755' "$socket"
expected 'MaxConnections=8' "$socket"
expected 'MaxConnectionsPerSource=3' "$socket"
expected 'ExecStartPre=@LIBEXECDIR@/duduclaw-ssh-prepare /data/maintenance-ssh %t/duduclaw-maintenance-ssh' "$socket"
expected 'BindReadOnlyPaths=%t/duduclaw-maintenance-ssh' "$session"
expected 'NoNewPrivileges=yes' "$session"
expected 'StandardError=journal' "$session"
expected 'PrivateTmp=yes' "$session"
expected 'ExecStart=' "$session"
expected 'ExecStart=@SBINDIR@/dropbear -i -r /data/maintenance-ssh/dropbear_rsa_host_key -w -s -j -k -G duduclaw-maintenance -D %t/duduclaw-maintenance-ssh/keys' "$session"
expected 'ConditionPathExists=' "$hostkey"
expected 'ConditionPathExists=!/data/maintenance-ssh/dropbear_rsa_host_key' "$hostkey"
expected 'UMask=0077' "$hostkey"
expected 'ExecStart=' "$hostkey"
expected 'ExecStart=@SBINDIR@/dropbearkey -t rsa -f /data/maintenance-ssh/dropbear_rsa_host_key' "$hostkey"
expected 'KillMode=control-group' "$dropbear/files/duduclaw-session-killmode.conf"
expected 'remove_tree /data/maintenance-ssh || failed=1' \
    "$root/meta-duduclaw/recipes-duduclaw/duduclaw-firstboot/files/duduclaw-factory-reset.sh"
printf 'maintenance-ssh: %s rejection cases, key staging and service policy passed\n' "$rejected"
