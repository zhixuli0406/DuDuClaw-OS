#!/usr/bin/env python3
"""Refresh the standalone Yocto maintenance recipe's source and workspace patch."""

import difflib
from pathlib import Path
import re
import shutil
import sys
import tomllib

NAME = "duduclaw-maint-tools"


def packages(lock, name):
    return [package for package in tomllib.loads(lock)["package"] if package["name"] == name]


def main(platform, cli, files, version):
    source = platform / "crates" / NAME
    destination = files / NAME
    upstream_lock = (platform / "Cargo.lock").read_text()
    slim_lock = (cli / "Cargo.lock").read_text()
    entries = packages(upstream_lock, NAME)
    if len(entries) != 1 or entries[0]["version"] != version:
        raise ValueError(f"expected one upstream {NAME} lock entry at {version}")
    if packages(slim_lock, NAME):
        raise ValueError(f"{NAME} is already in the CLI lock; review the separate recipe")
    for dependency in entries[0]["dependencies"]:
        name, *pin = dependency.split()
        candidates = packages(slim_lock, name)
        if len(candidates) != 1 or (pin and candidates[0]["version"] != pin[0]):
            raise ValueError(f"CLI lock cannot supply {NAME} dependency {dependency}")

    manifest = (cli / "Cargo.toml").read_text()
    members = 'members = [\n'
    if manifest.count(members) != 1 or f'"crates/{NAME}"' in manifest:
        raise ValueError("unexpected CLI workspace membership")
    # Use the upstream package stanza, with the narrowed CLI workspace's
    # existing dependency set. Both inputs are kept pristine.
    sections = upstream_lock.split("[[package]]\n")
    package = next(section for section in sections if section.startswith(f'name = "{NAME}"\n'))
    package = "[[package]]\n" + package.rstrip() + "\n\n"
    next_package = next(
        (match.start() for match in re.finditer(r'^\[\[package\]\]\nname = "([^"]+)"', slim_lock, re.M)
         if match[1] > NAME),
        len(slim_lock),
    )
    patched_lock = slim_lock[:next_package] + package + slim_lock[next_package:]
    patched_manifest = manifest.replace(members, members + f'    "crates/{NAME}",\n')
    patch = (
        "Subject: Include maintenance tools in the private recipe workspace\n\n"
        "Upstream-Status: Inappropriate [Yocto snapshot composition]\n\n"
    )
    for file, before, after in (
        ("Cargo.toml", manifest, patched_manifest), ("Cargo.lock", slim_lock, patched_lock)
    ):
        patch += "".join(difflib.unified_diff(
            before.splitlines(keepends=True), after.splitlines(keepends=True),
            fromfile=f"a/{file}", tofile=f"b/{file}", n=2,
        )).replace("\n \n", "\n\n")

    # Keep the OS regression test and carry the fix until the platform
    # source contains it. Stop if upstream changes this entry point shape.
    entry = (source / "src/bin/maint_shell.rs").read_text()
    original = (
        "        Some(cmd) => menu::run_command_mode(&cmd.to_string_lossy(), &mut exec),\n"
        "        None => {"
    )
    corrected = original.replace("Some(cmd) =>", "Some(cmd) if !cmd.is_empty() =>").replace("None =>", "_ =>")
    if corrected not in entry:
        if entry.count(original) != 1:
            raise ValueError("maintenance shell entry point changed; review the empty-command regression")
        entry = entry.replace(original, corrected)
        entry = entry.replace(
            "//! asked for in `SSH_ORIGINAL_COMMAND`. Its own arguments are ignored. No\n"
            "//! `SSH_ORIGINAL_COMMAND` → interactive menu; otherwise the command must be",
            "//! asked for in `SSH_ORIGINAL_COMMAND`. Its own arguments are ignored. An\n"
            "//! unset or empty `SSH_ORIGINAL_COMMAND` opens the menu; a non-empty command must be",
        )
    shutil.rmtree(destination / "src")
    shutil.copytree(source / "src", destination / "src")
    for file in ("Cargo.toml", "README.md"):
        shutil.copyfile(source / file, destination / file)
    (destination / "src/bin/maint_shell.rs").write_text(entry)
    (files / "maintenance-workspace.patch").write_text(patch)


if __name__ == "__main__":
    main(*(Path(arg) for arg in sys.argv[1:4]), sys.argv[4])
