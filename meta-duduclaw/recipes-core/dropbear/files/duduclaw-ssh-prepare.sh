#!/bin/sh
set -eu
export LC_ALL=C

reject() {
    printf '%s\n' "Maintenance SSH: $*" >&2
    exit 1
}

case $# in
    1|2) ;;
    *) reject "expected KEY_DIR [RUNTIME_DIR]" ;;
esac

# Check the spelling as well as the resolved path before looking up the
# parent. This rejects traversal, symlinks and trailing or repeated slashes.
canonical_dir() {
    case "$1" in
        /*/) return 1 ;;
        /*) [ -d "$1" ] && [ "$(readlink -f -- "$1")" = "$1" ] ;;
        *) return 1 ;;
    esac
}

root_controlled() {
    case "$(stat -c '%u:%a' -- "$1")" in
        0:[0-7][0145][0145]) return 0 ;;
        *) return 1 ;;
    esac
}

key_dir=$1
key_file=$key_dir/authorized_keys
host_key=$key_dir/dropbear_rsa_host_key
max_size=65536

canonical_dir "$key_dir" && root_controlled "${key_dir%/*}" \
    && [ "$(stat -c '%u:%g:%a' -- "$key_dir")" = 0:0:700 ] \
    || reject "key directory must be canonical, root-owned and mode 0700 under a root-controlled parent"

file_identity() {
    [ ! -L "$1" ] && [ -f "$1" ] \
        && [ "$(stat -c '%u:%g:%a:%h' -- "$1")" = 0:0:600:1 ] \
        && stat -c '%d:%i:%s:%Y:%Z' -- "$1"
}

identity=$(file_identity "$key_file") \
    || reject "authorized_keys must be a root-owned 0600 regular file with one link"
if [ -e "$host_key" ] || [ -L "$host_key" ]; then
    file_identity "$host_key" >/dev/null \
        || reject "host key must be a root-owned 0600 regular file with one link"
fi

umask 077
if [ "$#" -eq 2 ]; then
    runtime_dir=$2
    canonical_dir "$runtime_dir" && root_controlled "${runtime_dir%/*}" \
        && [ "$(stat -c '%u:%g:%a' -- "$runtime_dir")" = 0:0:755 ] \
        && [ "$runtime_dir" != "$key_dir" ] \
        || reject "runtime directory must be canonical, root-owned and mode 0755 under a root-controlled parent"
    case "$runtime_dir/" in
        "$key_dir/"*) reject "runtime directory must be outside the persistent key directory" ;;
    esac
    [ ! -e "$runtime_dir/keys" ] && [ ! -L "$runtime_dir/keys" ] \
        || reject "runtime keys already exist"
    staging=$(mktemp -d "$runtime_dir/.stage.XXXXXXXX")
else
    staging=$(mktemp -d)
fi
trap 'rm -rf -- "$staging"' EXIT
trap 'exit 1' HUP INT TERM

# Validate exactly the bytes we read, before exposing anything to the login
# UID. The source parent cannot be changed by unprivileged users.
head -c "$((max_size + 1))" -- "$key_file" > "$staging/source"
[ "$(file_identity "$key_file")" = "$identity" ] \
    || reject "authorized_keys changed while being read"
size=$(wc -c < "$staging/source")
[ "$size" -le "$max_size" ] \
    || reject "authorized_keys exceeds $max_size bytes"
# Some awk implementations truncate records at a NUL byte.
[ "$(tr -d '\000' < "$staging/source" | wc -c)" -eq "$size" ] \
    || reject "authorized_keys contains a NUL byte"

mkdir -m 0700 "$staging/keys"
keys=$staging/keys/authorized_keys
# Dropbear 2025.89 limits lines to 4200 bytes. Accept only bare supported keys,
# blank lines and comments. Strip comments from the runtime copy.
awk '
    length($0) > 4096 { invalid = 1; exit }
    { gsub(/\t/, " ") }
    /[[:cntrl:]]/ { invalid = 1; exit }
    /^[[:space:]]*(#|$)/ { next }
    $1 !~ /^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521))$/ ||
        $2 !~ /^[A-Za-z0-9+\/]+=?=?$/ || length($2) % 4 != 0 {
        invalid = 1
        exit
    }
    ++keys > 64 { invalid = 1; exit }
    { print $1, $2 }
    END { exit (invalid || !keys) }
' "$staging/source" > "$keys" \
    || reject "authorized_keys needs 1 to 64 supported public keys and only lines up to 4096 bytes"

# Use the packaged OpenSSH parser to validate each binary key blob against
# its declared type. A mixed file must not pass because one key is valid.
while IFS= read -r key; do
    printf '%s\n' "$key" | ssh-keygen -l -f - >/dev/null 2>&1 \
        || reject "authorized_keys contains an invalid public key"
done < "$keys"

if [ "$#" -eq 2 ]; then
    # Dropbear reads the file as the authenticated UID. Keep the chowned
    # contents under our private staging parent until the atomic rename.
    account=duduclaw-maintenance
    chown "$account:$account" "$keys" "$staging/keys"
    mv -- "$staging/keys" "$runtime_dir/keys"
fi
