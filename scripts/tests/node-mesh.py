#!/usr/bin/env python3
"""Regression checks for the Yocto Appliance Node Mesh configuration."""

import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

LAYER = Path(__file__).resolve().parents[2] / "meta-duduclaw"
RECIPES = LAYER / "recipes-duduclaw"


def recipe_file(recipe, name):
    return (RECIPES / recipe / "files" / name).read_text()


class NodeMeshTests(unittest.TestCase):
    def recipe(self, name):
        recipes = sorted((RECIPES / name).glob(f"{name}_[0-9]*.bb"))
        self.assertEqual(len(recipes), 1, f"Expected one versioned recipe for {name}: {recipes}")
        return recipes[0].read_text()

    def test_mesh_rules_are_outbound_only(self):
        firewall = recipe_file("duduclaw-firewall", "nftables.conf")
        lines = [line.strip() for line in firewall.splitlines() if not line.lstrip().startswith("#")]
        config = "\n".join(lines)
        inbound = re.search(r"chain input \{(.*?)^\}", config, re.M | re.S)[1]
        output = re.search(r"chain output \{(.*?)^\}", config, re.M | re.S)[1]
        self.assertIn("policy drop;", inbound)
        self.assertIn("policy drop;", output)
        self.assertNotIn("policy accept;", output)
        self.assertNotRegex(output, r"@node_mesh_control_ports[^\n]*\bcounter\b")
        self.assertIn(
            'ip saddr @maintenance_src4 tcp dport $DASHBOARD_PORT accept comment "DuDuClaw dashboard (LAN IPv4)"',
            inbound,
        )
        self.assertIn(
            'ip6 saddr @admin_src6 tcp dport $DASHBOARD_PORT accept comment "DuDuClaw dashboard (LAN IPv6)"',
            inbound,
        )
        self.assertRegex(config, r"set admin_src6 \{[^}]+fc00::/7, fe80::/10")
        self.assertNotRegex(inbound, r"^tcp dport \$DASHBOARD_PORT\b", re.M)
        self.assertEqual(
            re.findall(r"\b(?:tcp|udp) dport .*", inbound),
            [
                'udp dport 5353 accept comment "mDNS — Avahi duduclaw.local discovery"',
                'tcp dport $DASHBOARD_PORT accept comment "DuDuClaw dashboard (LAN IPv4)"',
                'tcp dport $DASHBOARD_PORT accept comment "DuDuClaw dashboard (LAN IPv6)"',
                "tcp dport @maintenance_tcp_ports accept",
                "tcp dport @maintenance_tcp_ports accept",
                "tcp dport @maintenance_tcp_ports reject with tcp reset",
            ],
        )
        self.assertIn("elements = { 443 }", config)
        for family, addresses in {
            ("ip", 4): "100.64.0.0/10",
            ("ip6", 6): "fe80::/10, fd7a:115c:a1e0::/48",
        }.items():
            protocol, version = family
            self.assertRegex(config, rf"set node_mesh_peers{version} \{{[^}}]+{re.escape(addresses)}")
            self.assertIn(
                f"meta skuid 1000 {protocol} daddr @node_mesh_peers{version} "
                "tcp dport @node_mesh_control_ports accept",
                output,
            )
            self.assertIn(
                f"meta skuid 1000 {protocol} daddr @private_nets{version} reject",
                output,
            )
        peers4_block = re.search(r"set node_mesh_peers4 \{([^}]+)\}", config)[1]
        for forbidden in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16"):
            self.assertNotIn(forbidden, peers4_block)

    def test_probe_work_mount_and_delegation(self):
        gateway = recipe_file("duduclaw-cli", "duduclaw-gateway.service")
        self.assertIn("\nUser=duduclaw\nGroup=duduclaw\n", gateway)
        self.assertIn("\nCapabilityBoundingSet=\n", gateway)
        self.assertIn("\nDelegate=cpu memory pids\nDelegateSubgroup=gateway\n", gateway)
        self.assertIn("\nRequiresMountsFor=/run/duduclaw/work\n", gateway)
        read_only_paths = re.findall(r"^ReadOnlyPaths=(.*)$", gateway, re.M)
        self.assertTrue({
            "/proc/meminfo", "/proc/stat", "/proc/loadavg", "/sys/class", "/sys/devices",
            "-/etc/vulkan/icd.d", "-/usr/share/vulkan/icd.d",
        }.issubset(" ".join(read_only_paths).split()))
        self.assertIn("\nEnvironment=SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt\n", gateway)
        cli = self.recipe("duduclaw-cli")
        self.assertIn('RDEPENDS:${PN} += "duduclaw-shell ca-certificates"', cli)
        self.assertIn("${systemd_system_unitdir}/run-duduclaw-work.mount", cli)

        mount = recipe_file("duduclaw-cli", "run-duduclaw-work.mount")
        self.assertIn("\nWhere=/run/duduclaw/work\nType=tmpfs\n", mount)
        self.assertEqual(
            set(re.search(r"^Options=(.*)$", mount, re.M)[1].split(",")),
            {"uid=1000", "gid=1000", "mode=0700", "size=25%", "nodev", "nosuid", "noexec"},
        )
        self.assertIn("\nDirectoryMode=0711\n", mount)
        sysd = recipe_file("duduclaw-sysd", "duduclaw-sysd.service")
        self.assertNotIn("\nRuntimeDirectory=duduclaw\n", sysd)

    def test_gateway_subgroup_matches_sysd_cgroup_gate(self):
        gateway = recipe_file("duduclaw-cli", "duduclaw-gateway.service")
        subgroup = re.search(r"^DelegateSubgroup=(.+)$", gateway, re.M)[1]
        unit = "duduclaw-gateway.service"
        unit_path = f"/system.slice/{unit}"
        delegated = f"{unit_path}/{subgroup}"
        server = recipe_file("duduclaw-sysd", "duduclaw-sysd-src/src/server.rs")
        start = server.index("pub fn cgroup_is_unit(")
        end = server.index("\n/// Linux: authenticate", start)
        cases = [
            (f"0::{unit_path}", unit, True),
            (f"0::{delegated}", unit, True),
            (f"0::{delegated}/worker", unit, False),
            (f"0::{unit_path}/other", unit, False),
            (f"0::/other.slice/{unit}/{subgroup}", unit, False),
            (f"0::{delegated}", "another.service", False),
            (f"1:name=systemd:{delegated}", unit, False),
        ]
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "cgroup-check.rs"
            binary = Path(directory) / "cgroup-check"
            assertions = [
                f'assert_eq!(cgroup_is_unit("{line}\\n", "{service}"), {str(expected).lower()});'
                for line, service, expected in cases
            ]
            source.write_text(server[start:end] + "fn main() {\n" + "\n".join(assertions) + "\n}")
            subprocess.run([os.environ.get("RUSTC", "rustc"), "--edition=2021", source, "-o", binary],
                           check=True)
            subprocess.run([binary], check=True)

    def test_podman_cannot_access_launch_broker(self):
        podman = recipe_file("duduclaw-podman", "duduclaw-podman.service")
        paths = re.findall(r"^InaccessiblePaths=(.*)$", podman, re.M)
        self.assertIn("-/run/duduclaw-spawnd", " ".join(paths).split())
        ordering = re.findall(r"^After=(.*)$", podman, re.M)
        self.assertIn("duduclaw-spawnd.socket", " ".join(ordering).split())

    def test_appliance_socket_activation_and_persistent_state(self):
        image = (LAYER / "recipes-core/images/duduclaw-image-appliance.bb").read_text()
        self.assertIn('IMAGE_INSTALL:append = " duduclaw-spawnd"', image)
        installs = re.findall(r'^IMAGE_INSTALL[^\n=]*=\s*"([^"]*)"', image, re.M)
        self.assertNotIn("duduclaw-updated", " ".join(installs).split())
        defaults = (RECIPES / "duduclaw-protected-daemon.inc").read_text()
        updater = self.recipe("duduclaw-updated")
        self.assertIn('SYSTEMD_AUTO_ENABLE:${PN} = "disable"', defaults)
        self.assertIn("require recipes-duduclaw/duduclaw-protected-daemon.inc", updater)
        self.assertNotIn('SYSTEMD_AUTO_ENABLE:${PN} = "enable"', updater)
        spawnd = self.recipe("duduclaw-spawnd")
        self.assertIn('SYSTEMD_SERVICE:${PN} = "duduclaw-spawnd.socket"', spawnd)
        self.assertIn('SYSTEMD_AUTO_ENABLE:${PN} = "enable"', spawnd)
        socket = recipe_file("duduclaw-spawnd", "duduclaw-spawnd-src/scripts/linux-protected/"
                             "spawnd/duduclaw-spawnd.socket")
        self.assertIn("\nListenSequentialPacket=/run/duduclaw-spawnd/control.sock\n", socket)
        self.assertIn("\nSocketUser=root\nSocketGroup=duduclaw\nSocketMode=0660\n", socket)
        self.assertIn("\nWantedBy=sockets.target\n", socket)
        mount = recipe_file("duduclaw-spawnd", "spawnd-state.mount")
        self.assertIn("\nAfter=systemd-tmpfiles-setup.service duduclaw-factory-reset.service\nRequiresMountsFor=/data\n", mount)
        self.assertIn("\nWhat=/data/system/spawnd\nWhere=/var/lib/duduclaw-spawnd\n", mount)
        self.assertIn("\nOptions=bind,nosuid,nodev,noexec\n", mount)
        directories = recipe_file("duduclaw-spawnd", "duduclaw-spawnd-data.conf").splitlines()
        self.assertIn(["d", "/data/system/spawnd", "0700", "root", "root", "-"],
                      [line.split() for line in directories])
        self.assertIn(["d", "/run/duduclaw-spawnd", "0755", "root", "root", "-"],
                      [line.split() for line in directories])
        reset = recipe_file("duduclaw-firstboot", "duduclaw-factory-reset.sh")
        self.assertIn("\nwipe_contents /data/system/spawnd || failed=1\n", reset)
        service = recipe_file("duduclaw-spawnd", "appliance-state.conf")
        self.assertIn("\nRequiresMountsFor=/var/lib/duduclaw-spawnd /var/log\n", service)


if __name__ == "__main__":
    unittest.main()
