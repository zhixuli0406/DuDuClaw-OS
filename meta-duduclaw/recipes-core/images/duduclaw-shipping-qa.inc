# Inspect the assembled rootfs before generating Wic, ext4 or OTA payloads.
duduclaw_check_shipping_rootfs () {
    root="${IMAGE_ROOTFS}"
    etc="$root${sysconfdir}"
    units="$root${systemd_system_unitdir}"

    awk '
        $1 !~ /^#/ && $2 == "/boot" { boot++; if ($1 != "PARTLABEL=ESP") bad = 1 }
        $1 !~ /^#/ && $2 == "/data" {
            data++
            if ($1 != "PARTLABEL=duduclaw-data") bad = 1
            opts = "," $4 ","
            if (opts !~ /,nosuid,/ || opts !~ /,nodev,/ || opts !~ /,x-systemd[.]growfs,/) bad = 1
        }
        END { exit (bad || boot != 1 || data != 1) }
    ' "$etc/fstab" || bbfatal "Expected one GPT PARTLABEL mount each for /boot and /data, with nosuid,nodev,x-systemd.growfs on /data"

    test -f "$units/duduclaw-gateway.service" &&
        grep -qxF 'Environment=DUDUCLAW_PORT=18789' \
            "$units/duduclaw-gateway.service.d/20-appliance-port.conf" ||
        bbfatal "duduclaw-gateway.service must set DUDUCLAW_PORT=18789"

    marker="$root${nonarch_libdir}/duduclaw/maint-ssh.ready"
    test -f "$marker" && test ! -L "$marker" &&
        test "$(stat -c '%u:%g:%a' "$marker")" = 0:0:644 &&
        printf '1\n' | cmp -s - "$marker" ||
        bbfatal "Missing or invalid maintenance SSH readiness marker"
    run_policy="$root${nonarch_libdir}/tmpfiles.d/duduclaw-maint-run.conf"
    test -f "$run_policy" && test ! -L "$run_policy" &&
        test "$(stat -c '%u:%g:%a' "$run_policy")" = 0:0:644 &&
        awk '
            NF && $1 !~ /^#/ {
                count++
                if (NF != 6 || $1 != "z" || $2 != "/run" || $3 != "0755" ||
                    $4 != "root" || $5 != "root" || $6 != "-") bad = 1
            }
            END { exit (bad || count != 1) }
        ' "$run_policy" ||
        bbfatal "Maintenance SSH requires a root-owned 0755 /run tmpfiles policy"

    maint_home="${datadir}/duduclaw-maint"
    maint_shell="${libexecdir}/duduclaw/maint-shell"
    awk -F: -v home="$maint_home" -v shell="$maint_shell" '
        $1 == "duduclaw-maint" {
            found++
            if ($3 != 4800 || $4 != 4800 || $6 != home || $7 != shell) bad = 1
        }
        $1 != "duduclaw-maint" && ($3 == 4800 || $4 == 4800) { bad = 1 }
        END { exit (bad || found != 1) }
    ' "$etc/passwd" &&
        awk -F: '
            $1 == "duduclaw-maint" { found++; if ($3 != 4800 || $4 != "") bad = 1 }
            $1 != "duduclaw-maint" && ($3 == 4800 || $4 ~ /(^|,)duduclaw-maint(,|$)/) { bad = 1 }
            END { exit (bad || found != 1) }
        ' "$etc/group" &&
        grep -Eq '^duduclaw-maint:\*:' "$etc/shadow" ||
        bbfatal "Invalid duduclaw-maint account, UID/GID collision or supplementary group"
    grep -qxF "$maint_shell" "$etc/shells" ||
        bbfatal "Maintenance SSH login shell is missing from /etc/shells"
    test -d "$root$maint_home" && test ! -L "$root$maint_home" &&
        test "$(stat -c '%u:%g:%a' "$root$maint_home")" = 0:0:555 &&
        home_entries="$(find "$root$maint_home" -mindepth 1 -maxdepth 1 -print)" &&
        test -z "$home_entries" ||
        bbfatal "Maintenance SSH home must be an empty root:root 0555 directory"
    keys="$(find "$root" -name authorized_keys -print)" && test -z "$keys" ||
        bbfatal "The shipping rootfs must contain no authorized_keys entries"

    helper=duduclaw-maint-helper.socket
    test -f "$units/$helper" && test -f "$units/duduclaw-maint-helper@.service" &&
        helper_link="$(readlink "$etc/systemd/system/sockets.target.wants/$helper")" ||
        bbfatal "Maintenance SSH helper.socket must be installed and enabled"
    case "$helper_link" in
        "${systemd_system_unitdir}/$helper"|"../../../../${systemd_system_unitdir#/}/$helper") ;;
        *) bbfatal "Maintenance SSH helper.socket enablement points to the wrong unit" ;;
    esac
    for unit in 'dropbear@.service' dropbear.socket; do
        grep -qxF 'BindsTo=duduclaw-sysd.service' "$units/$unit.d/60-duduclaw-maint.conf" ||
            bbfatal "Missing maintenance binding to sysd for $unit"
    done
    awk '
        $1 == "set" && $2 == "maintenance_src4" { src4 = 1 }
        $1 == "set" && $2 == "maintenance_src6" { src6 = 1 }
        $1 == "chain" { chain = $2; first = 1; next }
        $1 == "}" { chain = "" }
        chain == "input" && $1 == "ip" && $2 == "saddr" && $3 == "@maintenance_src4" &&
            $4 " " $5 " " $6 " " $7 == "tcp dport @maintenance_tcp_ports accept" { ipv4 = 1 }
        chain == "input" && $1 == "ip6" && $2 == "saddr" && $3 == "@maintenance_src6" &&
            $4 " " $5 " " $6 " " $7 == "tcp dport @maintenance_tcp_ports accept" { ipv6 = 1 }
        chain == "input" && $1 " " $2 " " $3 " " $4 == "tcp dport @maintenance_tcp_ports accept" { bad = 1 }
        chain == "input" && $1 " " $2 " " $3 " " $4 " " $5 " " $6 " " $7 == "tcp dport @maintenance_tcp_ports reject with tcp reset" { reset = 1 }
        chain == "duduclaw_maint_egress" && $1 == "meta" && $2 == "skuid" &&
            $3 == "4800" && $4 == "counter" && $5 == "reject" { egress = 1 }
        chain == "output" && first && NF && $1 !~ /^#/ && $1 != "type" {
            jump = ($1 " " $2 " " $3 " " $4 == "oif \"lo\" jump duduclaw_maint_egress")
            first = 0
        }
        END { exit (bad || !(src4 && src6 && ipv4 && ipv6 && reset && egress && jump)) }
    ' "$etc/nftables.conf" || bbfatal "Missing or invalid maintenance SSH nftables rules"

    if [ "${DUDUCLAW_IMAGE_TEST_LOGIN}" != 1 ]; then
        grep -Eq '^root:[!*][^:]*:' "$etc/shadow" ||
            bbfatal "The shipping root password must be locked"
    fi
    for entry in maint-shell:755 maint-helper:700 maint-ssh-close:700; do
        tool="$root${libexecdir}/duduclaw/${entry%:*}"
        test -f "$tool" && test ! -L "$tool" &&
            test "$(stat -c '%u:%g:%a' "$tool")" = "0:0:${entry#*:}" ||
            bbfatal "Missing or incorrectly installed maintenance SSH executable: $tool"
    done
}
ROOTFS_POSTPROCESS_COMMAND:append = " duduclaw_check_shipping_rootfs;"
