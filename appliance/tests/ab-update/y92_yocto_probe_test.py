"""Host-side tests for the Yocto T6 rollback evidence check."""

import unittest

from y92_yocto_probe import newly_exhausted_ukis


class NewlyExhaustedUkiTests(unittest.TestCase):
    def test_accepts_distro_version_suffix(self):
        before = "-rw-r--r-- 1 root root 42 Dec 22 09:00 duduclaw-os_1.88.0-y1-bringup.efi"
        name = "duduclaw-os_1.88.0-y1-bringup+0-3.efi"
        after = f"-rw-r--r-- 1 root root 42 Dec 22 09:01 {name}\n"
        self.assertEqual(newly_exhausted_ukis(before, after), {name})

    def test_accepts_legacy_version(self):
        name = "duduclaw-os_1.62.1+0-1.efi"
        self.assertEqual(newly_exhausted_ukis("", name), {name})

    def test_accepts_ga_without_suffix(self):
        before = "duduclaw-os_1.88.0-y1-bringup.efi"
        name = "duduclaw-os_1.89.0+0-3.efi"
        self.assertEqual(newly_exhausted_ukis(before, f"{before}\n{name}"), {name})

    def test_ignores_existing_exhausted_entry(self):
        listing = "duduclaw-os_1.88.0-y1-bringup+0-3.efi"
        self.assertEqual(newly_exhausted_ukis(listing, listing), set())

    def test_rejects_other_entries(self):
        listing = "\n".join((
            "duduclaw-os_1.88.0-y1-bringup+1-2.efi",
            "duduclaw-os_1.88.0-y1-bringup+0-3.efi.bak",
            "other-duduclaw-os_1.88.0-y1-bringup+0-3.efi",
            "duduclaw-os_1.88.0-y1-bringup+0-x.efi",
        ))
        self.assertEqual(newly_exhausted_ukis("", listing), set())


if __name__ == "__main__":
    unittest.main()
