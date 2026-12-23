#!/usr/bin/env python3
"""Check GA update ordering against the three shipping comparators."""

import itertools
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest
from unittest.mock import patch

LAYER = Path(__file__).resolve().parents[2] / "meta-duduclaw"
RECIPES = LAYER / "recipes-duduclaw"
DISTRO = LAYER / "conf/distro"
FLOOR = "1.73.4-y1-bringup"
RUNNING = "1.88.0-y1-bringup"
GA = "1.89.0"


def assignment(path, name):
    match = re.search(rf'^{name}\s*(?:\?\??)?=\s*"([^"]+)"', path.read_text(), re.M)
    if match is None:
        raise ValueError(f"{name} is missing in {path}")
    return match[1]


def compare_systemd(left, right):
    # With no operator, systemd-analyze returns 12 for < and 11 for >.
    command = ["systemd-analyze", "compare-versions", left, right]
    try:
        result = subprocess.run(command, capture_output=True, text=True)
    except FileNotFoundError:
        raise RuntimeError(
            "systemd-analyze is required for UAPI.10 checks. Run on Linux with "
            "compare-versions support, or put a wrapper to a Linux installation on PATH."
        ) from None
    comparisons = {12: -1, 0: 0, 11: 1}
    if result.returncode not in comparisons:
        diagnostic = result.stderr.strip() or result.stdout.strip() or "no diagnostic output"
        raise RuntimeError(
            f"systemd-analyze compare-versions {left} {right} returned "
            f"{result.returncode}: {diagnostic}"
        )
    return comparisons[result.returncode]


def compare_prune(left, right):
    script = (RECIPES / "duduclaw-ab-update/files/duduclaw-rollback-prune.sh").read_text()
    # Execute the actual comparison functions without the privileged prune entry point.
    functions = script[script.index("\nver_key() {"):script.index("\n# entry_version")]
    result = subprocess.check_output(
        ["bash", "-ec", functions + '''
left=$(ver_key "$1")
right=$(ver_key "$2")
if key_lt "$left" "$right"; then
    echo -1
elif key_lt "$right" "$left"; then
    echo 1
else
    echo 0
fi
''', "prune-compare", left, right],
        text=True,
    )
    return int(result)


class SystemdDiagnosticTests(unittest.TestCase):
    def test_missing_systemd_explains_linux_requirement(self):
        with patch("subprocess.run", side_effect=FileNotFoundError):
            with self.assertRaisesRegex(RuntimeError, "systemd-analyze is required.*Linux"):
                compare_systemd(RUNNING, GA)

    def test_unexpected_status_includes_stderr(self):
        failure = subprocess.CompletedProcess([], 1, "", "Unknown command verb compare-versions")
        with patch("subprocess.run", return_value=failure):
            with self.assertRaisesRegex(RuntimeError, "returned 1: Unknown command verb"):
                compare_systemd(RUNNING, GA)


class VersionOrderTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if compare_systemd(RUNNING, RUNNING) != 0:
            raise RuntimeError("systemd-analyze did not consider identical versions equal")
        # Compile the production type and trait implementations in isolation.
        source = (RECIPES / "duduclaw-sysd/files/duduclaw-sysd-src/src/rollback_floor.rs").read_text()
        start = source.index("#[derive(Debug, Clone, PartialEq, Eq)]")
        end = source.index("/// The configured floor.", start)
        directory = Path(cls.enterClassContext(tempfile.TemporaryDirectory()))
        harness = directory / "compare.rs"
        cls.binary = directory / "compare-os-version"
        harness.write_text("use std::cmp::Ordering;\n" + source[start:end] + '''
fn main() {
    let mut arguments = std::env::args().skip(1);
    let left = OsVersion::parse(&arguments.next().unwrap()).unwrap();
    let right = OsVersion::parse(&arguments.next().unwrap()).unwrap();
    println!("{}", left.cmp(&right) as i8);
}
''')
        subprocess.run(
            [os.environ.get("RUSTC", "rustc"), "--edition=2021", str(harness), "-o", str(cls.binary)],
            check=True,
        )

    def compare(self, left, right):
        return {
            "UAPI.10/systemd": compare_systemd(left, right),
            "sysd OsVersion": int(subprocess.check_output([self.binary, left, right], text=True)),
            "rollback prune": compare_prune(left, right),
        }

    def test_upgrade_and_rollback_order(self):
        for left, right in itertools.combinations((FLOOR, RUNNING, GA), 2):
            with self.subTest(left=left, right=right):
                self.assertEqual(set(self.compare(left, right).values()), {-1})
                self.assertEqual(set(self.compare(right, left).values()), {1})

    def test_reject_unsafe_ga_candidates(self):
        # A safe upgrade has to be strictly newer for every consumer.
        self.assertEqual(self.compare("1.88.0", RUNNING), {
            "UAPI.10/systemd": -1,
            "sysd OsVersion": 1,
            "rollback prune": 1,
        })
        self.assertEqual(set(self.compare("1.0.0", RUNNING).values()), {-1})
        self.assertEqual(set(self.compare("1.0.0", FLOOR).values()), {-1})

    def test_distro_metadata(self):
        platform = assignment(DISTRO / "include/duduclaw-platform-version.inc", "DUDUCLAW_PLATFORM_VERSION")
        version = assignment(DISTRO / "duduclaw-os.conf", "DISTRO_VERSION").replace(
            "${DUDUCLAW_PLATFORM_VERSION}", platform
        )
        floor = assignment(DISTRO / "include/duduclaw-rollback-floor.inc", "DUDUCLAW_MIN_ROLLBACK_VERSION")
        self.assertEqual(floor, FLOOR)
        # Allow the existing release while waiting for the platform tag.
        if version != RUNNING:
            self.assertRegex(version, r"^[0-9]+\.[0-9]+\.[0-9]+$")
            self.assertEqual(set(self.compare(version, RUNNING).values()), {1})


if __name__ == "__main__":
    unittest.main()
