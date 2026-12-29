#!/usr/bin/env python3
"""Bind an exact built image to its archived copyleft sources."""

import datetime, hashlib, json, os, pathlib, re, sys, tempfile

image_path = pathlib.Path(sys.argv[1])
image_stem = sys.argv[2]
lic_path = pathlib.Path(sys.argv[3])
src_dir = pathlib.Path(sys.argv[4])
pkgdata_dir = pathlib.Path(sys.argv[5]) if sys.argv[5].strip() else None
allowed_arches = {a.strip() for a in sys.argv[6].split(",") if a.strip()}
snapshot_path = pathlib.Path(sys.argv[7])

def sha256_and_size(path):
    h = hashlib.sha256()
    size = 0
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
            size += len(chunk)
    return h.hexdigest(), size

if not image_path.is_file():
    sys.exit(f"Error: built image not found for snapshot capture: {image_path}")
if not lic_path.is_file():
    sys.exit(f"Error: license manifest not found for snapshot capture: {lic_path}")
if not src_dir.is_dir():
    sys.exit(f"Error: Yocto archiver deploy/sources directory missing at {src_dir}")
if not allowed_arches:
    sys.exit("Error: target architecture list for deploy/sources lookup is empty.")

image_sha256, image_size = sha256_and_size(image_path)
lic_sha256, lic_size = sha256_and_size(lic_path)
if image_size == 0 or lic_size == 0:
    sys.exit("Error: empty image or license.manifest during snapshot capture.")

# Preserve true immutability if an existing snapshot for this exact timestamped
# image_stem already matches the built image, license.manifest, and all
# recorded archives; fail closed if an existing snapshot disagrees.
if snapshot_path.is_symlink():
    sys.exit(f"Error: symlink forbidden for copyleft snapshot: {snapshot_path}")
if snapshot_path.exists():
    try:
        existing = json.loads(snapshot_path.read_text(encoding="utf-8"))
    except Exception as exc:
        sys.exit(f"Error: existing copyleft snapshot is unreadable ({snapshot_path}): {exc}")
    if (existing.get("schema") != 1
            or existing.get("image_file") != image_path.name
            or existing.get("image_stem") != image_stem
            or existing.get("image_size") != image_size
            or existing.get("image_sha256") != image_sha256
            or existing.get("license_manifest_size") != lic_size
            or existing.get("license_manifest_sha256") != lic_sha256):
        sys.exit(
            f"Error: immutable snapshot conflict at {snapshot_path} — existing snapshot "
            f"binds a different image or license.manifest digest for {image_stem}"
        )
    entries = existing.get("recipes")
    if not isinstance(entries, list) or not entries:
        sys.exit(f"Error: existing copyleft snapshot has empty recipes list: {snapshot_path}")
    copyleft_re_existing = re.compile(r"(?:^|[\s&|()])(?:A?L?GPL|MPL)(?:-[0-9]|[\s&|()]|$)")
    manifest_recipes_existing = set()
    blk = {}
    for raw in lic_path.read_text(encoding="utf-8", errors="replace").splitlines() + [""]:
        ln = raw.strip()
        if not ln:
            if blk:
                if blk.get("PACKAGE NAME") and blk.get("RECIPE NAME") and blk.get("PACKAGE VERSION") and copyleft_re_existing.search(blk.get("LICENSE", "")):
                    manifest_recipes_existing.add((blk["RECIPE NAME"], blk["PACKAGE VERSION"]))
                blk = {}
            continue
        if ": " in ln:
            k, v = ln.split(": ", 1)
            blk[k.strip()] = v.strip()
    if not manifest_recipes_existing:
        sys.exit(f"Error: same-batch license.manifest contains no GPL/LGPL/MPL recipes: {lic_path}")

    complete_required_existing = {"duduclaw-shell", "duduclaw-ai-runtimes"}
    corresponding_only_existing = {"duduclaw-ai-runtimes"}
    gcc_shared_existing = {
        "libgcc", "libgcc-initial", "gcc-runtime", "libgfortran",
        "libgomp", "gcc-sanitizers", "libitm", "gcc",
    }
    glibc_shared_existing = {"glibc-locale", "glibc-mtrace", "glibc-scripts"}
    pr_token_re_existing = re.compile(r"^r[0-9]+(?:\.[0-9]+)?$")
    sha256_re_existing = re.compile(r"^[0-9a-f]{64}$")
    patched_re_existing = re.compile(r"^.+-patched\.tar\.(?:xz|gz|bz2|zst)$")
    corresponding_re_existing = re.compile(r"^.+-corresponding-source\.tar\.(?:xz|gz|bz2|zst)$")
    original_re_existing = re.compile(r"-original\.tar\.")
    src_root = src_dir.resolve()
    if src_dir.is_symlink():
        sys.exit(f"Error: symlink forbidden for deploy/sources root: {src_dir}")
    seen_existing_recipes = set()
    existing_recipe_files = {}
    existing_glibc_entries = {}
    existing_glibc_shared_entries = []
    for entry in entries:
        if not isinstance(entry, dict):
            sys.exit(f"Error: malformed entry in existing copyleft snapshot {snapshot_path}")
        rname_e = entry.get("recipe_name")
        ver_e = entry.get("package_version")
        pr_e = entry.get("pr")
        mode_e = entry.get("mode")
        sdir_e = entry.get("source_dir")
        rel = entry.get("rel_path", "")
        expected_sz_e = entry.get("size")
        expected_sha_e = entry.get("sha256")
        if (not isinstance(rname_e, str) or not rname_e
                or not isinstance(ver_e, str) or not ver_e
                or not isinstance(pr_e, str) or not pr_token_re_existing.fullmatch(pr_e)
                or mode_e not in {"patched", "patched-with-corresponding-source", "corresponding-source", "gcc-shared-patched", "gcc-source-shared-unpatched-exception", "glibc-shared-patched"}
                or not isinstance(sdir_e, str) or not sdir_e
                or not isinstance(rel, str) or not rel or rel.startswith("/")
                or not isinstance(expected_sz_e, int) or expected_sz_e <= 0
                or not isinstance(expected_sha_e, str) or not sha256_re_existing.fullmatch(expected_sha_e)):
            sys.exit(f"Error: invalid entry in existing copyleft snapshot {snapshot_path}: {entry}")
        rel_parts = pathlib.PurePosixPath(rel).parts
        if len(rel_parts) != 3 or any(p in {"", ".", ".."} for p in rel_parts):
            sys.exit(f"Error: invalid rel_path structure in existing snapshot {snapshot_path}: {rel}")
        arch_e, pf_dir_e, fname_e = rel_parts
        if arch_e not in allowed_arches:
            sys.exit(f"Error: disallowed arch '{arch_e}' in existing snapshot {snapshot_path}: {rel}")
        if sdir_e != f"{arch_e}/{pf_dir_e}":
            sys.exit(f"Error: existing snapshot source_dir mismatch for {rname_e}: {sdir_e!r} != '{arch_e}/{pf_dir_e}'")
        if original_re_existing.search(fname_e):
            sys.exit(f"Error: forbidden -original source archive in existing snapshot {snapshot_path}: {rel}")
        epoch_m_e = re.match(r"^([0-9]+):(.*)$", ver_e)
        ver_no_epoch_e = epoch_m_e.group(2) if epoch_m_e else ver_e
        if epoch_m_e:
            expected_pf_pat_e = rf"^{re.escape(rname_e)}-{re.escape(epoch_m_e.group(1))}_{re.escape(ver_no_epoch_e)}-{re.escape(pr_e)}$"
        else:
            expected_pf_pat_e = rf"^{re.escape(rname_e)}-(?:[0-9]+_)?{re.escape(ver_e)}-{re.escape(pr_e)}$"
        if mode_e == "patched":
            if (not re.fullmatch(expected_pf_pat_e, pf_dir_e)
                    or not re.fullmatch(rf"^{re.escape(pf_dir_e)}-patched\.tar\.(?:xz|gz|bz2|zst)$", fname_e)):
                sys.exit(f"Error: invalid patched entry PF/filename in existing snapshot {snapshot_path}: {rname_e}@{ver_e}-{pr_e} -> {rel}")
        elif mode_e == "corresponding-source":
            if (not re.fullmatch(expected_pf_pat_e, pf_dir_e)
                    or not re.fullmatch(rf"^{re.escape(pf_dir_e)}-corresponding-source\.tar\.(?:xz|gz|bz2|zst)$", fname_e)):
                sys.exit(f"Error: invalid corresponding-source entry PF/filename in existing snapshot {snapshot_path}: {rname_e}@{ver_e}-{pr_e} -> {rel}")
        elif mode_e == "patched-with-corresponding-source":
            if (not re.fullmatch(expected_pf_pat_e, pf_dir_e)
                    or not re.fullmatch(rf"^{re.escape(pf_dir_e)}-(?:patched|corresponding-source)\.tar\.(?:xz|gz|bz2|zst)$", fname_e)):
                sys.exit(f"Error: invalid complete-source entry PF/filename in existing snapshot {snapshot_path}: {rname_e}@{ver_e}-{pr_e} -> {rel}")
        elif mode_e == "gcc-shared-patched":
            s_recipe = entry.get("source_recipe")
            s_pv = entry.get("source_pv")
            s_pr = entry.get("source_pr")
            s_pf = entry.get("source_pf")
            if (rname_e not in gcc_shared_existing
                    or s_recipe != f"gcc-source-{ver_no_epoch_e}"
                    or not isinstance(s_pv, str) or not s_pv or s_pv != ver_no_epoch_e
                    or not isinstance(s_pr, str) or not pr_token_re_existing.fullmatch(s_pr) or s_pr != pr_e
                    or not isinstance(s_pf, str) or s_pf != pf_dir_e
                    or not re.fullmatch(rf"^gcc-source-{re.escape(s_pv)}(?:-{re.escape(s_pv)})?-{re.escape(s_pr)}$", s_pf)
                    or not re.fullmatch(rf"^{re.escape(s_pf)}-patched\.tar\.(?:xz|gz|bz2|zst)$", fname_e)):
                sys.exit(f"Error: invalid gcc-shared-patched entry in existing snapshot {snapshot_path}: {rname_e} -> {rel}")
        elif mode_e == "gcc-source-shared-unpatched-exception":
            if (rname_e not in gcc_shared_existing
                    or not re.fullmatch(rf"^gcc-source-{re.escape(ver_no_epoch_e)}(?:-{re.escape(ver_no_epoch_e)})?-{re.escape(pr_e)}$", pf_dir_e)
                    or not re.fullmatch(rf"^{re.escape(pf_dir_e)}\.tar\.(?:xz|gz|bz2|zst)$", fname_e)):
                sys.exit(f"Error: invalid gcc-source exception entry in existing snapshot {snapshot_path}: {rname_e} -> {rel}")
        elif mode_e == "glibc-shared-patched":
            s_recipe = entry.get("source_recipe")
            s_pv = entry.get("source_pv")
            s_pr = entry.get("source_pr")
            s_pf = entry.get("source_pf")
            if (rname_e not in glibc_shared_existing
                    or s_recipe != "glibc"
                    or not isinstance(s_pv, str) or not s_pv or s_pv != ver_no_epoch_e
                    or not isinstance(s_pr, str) or not pr_token_re_existing.fullmatch(s_pr) or s_pr != pr_e
                    or not isinstance(s_pf, str) or s_pf != pf_dir_e
                    or not re.fullmatch(rf"^glibc-(?:[0-9]+_)?{re.escape(s_pv)}-{re.escape(s_pr)}$", s_pf)
                    or not re.fullmatch(rf"^{re.escape(s_pf)}-patched\.tar\.(?:xz|gz|bz2|zst)$", fname_e)):
                sys.exit(f"Error: invalid glibc-shared-patched entry in existing snapshot {snapshot_path}: {rname_e} -> {rel}")
            existing_glibc_shared_entries.append((rname_e, ver_e, s_pr, rel))
        cur_e = src_dir
        for part_e in rel_parts:
            cur_e = cur_e / part_e
            if cur_e.is_symlink():
                sys.exit(f"Error: symlink forbidden in existing snapshot rel_path {snapshot_path}: {rel}")
        fpath = cur_e.resolve()
        try:
            fpath.relative_to(src_root)
        except ValueError:
            sys.exit(f"Error: existing snapshot contains out-of-tree rel_path: {rel}")
        if not fpath.is_file():
            sys.exit(f"Error: existing snapshot archive missing: {fpath}")
        f_sha, f_sz = sha256_and_size(fpath)
        if f_sz != expected_sz_e or f_sha != expected_sha_e:
            sys.exit(f"Error: existing snapshot archive digest mismatch for {rel}")
        if rname_e == "glibc":
            existing_glibc_entries[ver_e] = (pr_e, rel)
        seen_existing_recipes.add((rname_e, ver_e))
        existing_recipe_files.setdefault(rname_e, set()).add(fname_e)
    for rname_e, ver_e, s_pr, rel in existing_glibc_shared_entries:
        if ver_e in existing_glibc_entries and existing_glibc_entries[ver_e] != (s_pr, rel):
            sys.exit(
                f"Error: existing snapshot glibc-shared-patched entry for {rname_e} ({ver_e}) "
                f"disagrees with same-batch glibc entry: {existing_glibc_entries[ver_e]} vs {(s_pr, rel)}"
            )
    missing_existing = manifest_recipes_existing - seen_existing_recipes
    if missing_existing:
        sys.exit(
            f"Error: existing copyleft snapshot {snapshot_path} is missing {len(missing_existing)} GPL/LGPL/MPL "
            f"recipe(s) required by license.manifest: {sorted(missing_existing)[:5]}"
        )
    for req_recipe in sorted(complete_required_existing):
        if any(r == req_recipe for r, _ in manifest_recipes_existing):
            fnames = existing_recipe_files.get(req_recipe, set())
            if req_recipe in corresponding_only_existing:
                if not fnames or not all(corresponding_re_existing.fullmatch(f) for f in fnames):
                    sys.exit(
                        f"Error: existing copyleft snapshot {snapshot_path} for '{req_recipe}' must contain "
                        f"only *-corresponding-source.tar.* (never prebuilt binary *-patched.tar.*)"
                    )
            elif not (any(patched_re_existing.fullmatch(f) for f in fnames)
                      and any(corresponding_re_existing.fullmatch(f) for f in fnames)):
                sys.exit(
                    f"Error: existing copyleft snapshot {snapshot_path} for '{req_recipe}' must include "
                    f"both *-patched.tar.* and *-corresponding-source.tar.*"
                )
    print(f"SNAPSHOT={snapshot_path}")
    print(f"IMAGE_SHA256={image_sha256}")
    print(f"RECIPE_COUNT={existing.get('recipe_count', 0)}")
    print(f"FILE_COUNT={existing.get('file_count', 0)}")
    sys.exit(0)

if pkgdata_dir is None or not (pkgdata_dir / "runtime").is_dir():
    sys.exit(f"Error: BitBake pkgdata runtime directory missing at {pkgdata_dir}/runtime (required for exact PN-PV-PR binding).")

copyleft_re = re.compile(r"(?:^|[\s&|()])(?:A?L?GPL|MPL)(?:-[0-9]|[\s&|()]|$)")
recipes = {}
block = {}
for raw in lic_path.read_text(encoding="utf-8", errors="replace").splitlines() + [""]:
    line = raw.strip()
    if not line:
        if block:
            lic = block.get("LICENSE", "")
            pkg = block.get("PACKAGE NAME", "")
            rname = block.get("RECIPE NAME", "")
            ver = block.get("PACKAGE VERSION", "")
            if pkg and rname and ver and copyleft_re.search(lic):
                recipes.setdefault((rname, ver), set()).add(pkg)
            block = {}
        continue
    if ": " in line:
        k, v = line.split(": ", 1)
        block[k.strip()] = v.strip()

if not recipes:
    sys.exit(f"Error: no GPL/LGPL/MPL target recipes parsed from same-batch license.manifest: {lic_path}")

def read_kv_file(path):
    data = {}
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if ": " in line:
            k, v = line.split(": ", 1)
            data[k.strip()] = v.strip()
    return data

runtime_dir = pkgdata_dir / "runtime"
reverse_dir = pkgdata_dir / "runtime-reverse"
pr_token_re = re.compile(r"^(r[0-9]+(?:\.[0-9]+)?)$")

def resolve_pkg_pr(pkg_name, expected_pn, expected_ver):
    pkg_file = runtime_dir / pkg_name
    if not pkg_file.is_file() and reverse_dir.is_dir():
        rev = reverse_dir / pkg_name
        if rev.exists():
            target = rev.resolve()
            if target.is_file():
                pkg_file = target
    if not pkg_file.is_file():
        return None, f"missing pkgdata entry for package '{pkg_name}' ({expected_pn} {expected_ver}) in {runtime_dir}"
    kv = read_kv_file(pkg_file)
    pn = kv.get("PN", "")
    pv = kv.get("PV", "")
    pe = kv.get("PE", "") or kv.get("PKGE", "")
    raw_pr = kv.get("PR", "") or kv.get("PKGR", "")
    if pn != expected_pn:
        return None, f"pkgdata PN mismatch for '{pkg_name}': got '{pn}', expected '{expected_pn}'"
    expected_no_epoch = re.sub(r"^[0-9]+:", "", expected_ver)
    pv_no_epoch = re.sub(r"^[0-9]+:", "", pv)
    pkgv_no_epoch = re.sub(r"^[0-9]+:", "", kv.get("PKGV", ""))
    if expected_no_epoch not in {pv_no_epoch, pkgv_no_epoch}:
        return None, f"pkgdata PV mismatch for '{pkg_name}': got PV='{pv}' PKGV='{kv.get('PKGV', '')}', expected '{expected_ver}'"
    pr_val = raw_pr.split(".", 1)[0] if raw_pr and not pr_token_re.fullmatch(raw_pr) else raw_pr
    if not pr_val or not pr_token_re.fullmatch(pr_val):
        return None, f"missing or invalid PR/PKGR in pkgdata for '{pkg_name}' (got '{raw_pr}')"
    return (pe, pv_no_epoch or expected_no_epoch, pr_val), None

src_root = src_dir.resolve()
if src_dir.is_symlink():
    sys.exit(f"Error: symlink forbidden for deploy/sources root: {src_dir}")

arch_pf_dirs = {}
symlink_pf_dirs = {}
for arch_dir in sorted(src_dir.iterdir()):
    if arch_dir.name not in allowed_arches:
        continue
    if arch_dir.is_symlink():
        sys.exit(f"Error: symlink forbidden in deploy/sources arch directory: {arch_dir}")
    if not arch_dir.is_dir():
        continue
    try:
        arch_dir.resolve().relative_to(src_root)
    except ValueError:
        sys.exit(f"Error: deploy/sources arch directory escapes root: {arch_dir}")
    for pf_dir in sorted(arch_dir.iterdir()):
        if pf_dir.is_symlink():
            symlink_pf_dirs.setdefault(pf_dir.name, []).append(pf_dir)
            continue
        if not pf_dir.is_dir():
            continue
        try:
            pf_dir.resolve().relative_to(src_root)
        except ValueError:
            sys.exit(f"Error: deploy/sources recipe directory escapes root: {pf_dir}")
        arch_pf_dirs.setdefault(pf_dir.name, []).append(pf_dir)

if not arch_pf_dirs:
    sys.exit(f"Error: no target-arch directories found in {src_dir} matching {sorted(allowed_arches)}.")

GCC_SHARED_RECIPES = {
    "libgcc", "libgcc-initial", "gcc-runtime", "libgfortran",
    "libgomp", "gcc-sanitizers", "libitm", "gcc",
}
# OE-core's archiver.bbclass explicitly skips glibc-locale (and glibc-collateral
# recipes delete do_fetch/do_unpack/do_patch, packaging files stashed by glibc).
# Map these exact collateral recipes strictly to glibc's verified -patched archive
# using glibc's own pkgdata (PE, PV, PR).
GLIBC_SHARED_RECIPES = {
    "glibc-locale", "glibc-mtrace", "glibc-scripts",
}
COMPLETE_SOURCE_REQUIRED_RECIPES = {
    "duduclaw-shell",
    "duduclaw-ai-runtimes",
}
CORRESPONDING_SOURCE_ONLY_RECIPES = {
    "duduclaw-ai-runtimes",
}

def resolve_shared_recipe_tuple(shared_pn, expected_ver):
    shared_pkgs = recipes.get((shared_pn, expected_ver), set())
    if shared_pkgs:
        tups = set()
        for spkg in sorted(shared_pkgs):
            stup, serr = resolve_pkg_pr(spkg, shared_pn, expected_ver)
            if serr:
                return None, serr
            tups.add(stup)
        if len(tups) != 1:
            return None, f"conflicting pkgdata (PE,PV,PR) across packages of {shared_pn} ({expected_ver}): {sorted(tups)}"
        return next(iter(tups)), None
    expected_no_epoch = re.sub(r"^[0-9]+:", "", expected_ver)
    tups = set()
    for pfile in sorted(runtime_dir.iterdir()):
        if not pfile.is_file():
            continue
        kv = read_kv_file(pfile)
        if kv.get("PN") != shared_pn:
            continue
        pv = kv.get("PV", "")
        pv_no_epoch = re.sub(r"^[0-9]+:", "", pv)
        pkgv_no_epoch = re.sub(r"^[0-9]+:", "", kv.get("PKGV", ""))
        if expected_no_epoch not in {pv_no_epoch, pkgv_no_epoch}:
            continue
        raw_pr = kv.get("PR", "") or kv.get("PKGR", "")
        pr_val = raw_pr.split(".", 1)[0] if raw_pr and not pr_token_re.fullmatch(raw_pr) else raw_pr
        if not pr_val or not pr_token_re.fullmatch(pr_val):
            return None, f"missing or invalid PR/PKGR in pkgdata for shared recipe '{shared_pn}' ({pfile.name}: '{raw_pr}')"
        pe_val = kv.get("PE", "") or kv.get("PKGE", "")
        tups.add((pe_val, pv_no_epoch or expected_no_epoch, pr_val))
    if not tups:
        return None, f"missing pkgdata entry for shared source recipe '{shared_pn}' ({expected_ver})"
    if len(tups) != 1:
        return None, f"conflicting pkgdata (PE,PV,PR) for shared source recipe '{shared_pn}' ({expected_ver}): {sorted(tups)}"
    return next(iter(tups)), None

def select_archiver_tarballs(pf_dir, recipe_name, allow_gcc_shared_exception=False):
    pf_name = pf_dir.name
    patched_re = re.compile(rf"^{re.escape(pf_name)}-patched\.tar\.(?:xz|gz|bz2|zst)$")
    corresponding_re = re.compile(rf"^{re.escape(pf_name)}-corresponding-source\.tar\.(?:xz|gz|bz2|zst)$")
    shared_re = re.compile(rf"^{re.escape(pf_name)}\.tar\.(?:xz|gz|bz2|zst)$")
    all_entries = sorted(pf_dir.iterdir())
    for cand in all_entries:
        if (patched_re.fullmatch(cand.name)
                or corresponding_re.fullmatch(cand.name)
                or (allow_gcc_shared_exception and pf_name.startswith("gcc-source-") and shared_re.fullmatch(cand.name))):
            if cand.is_symlink():
                sys.exit(f"Error: symlink forbidden for source archive: {cand}")
            try:
                cand.resolve().relative_to(src_root)
            except ValueError:
                sys.exit(f"Error: source archive escapes deploy/sources root: {cand}")
    top_files = [p for p in all_entries if not p.is_symlink() and p.is_file() and p.stat().st_size > 0]
    if recipe_name in CORRESPONDING_SOURCE_ONLY_RECIPES:
        corresponding = [p for p in top_files if corresponding_re.fullmatch(p.name)]
        if not corresponding:
            return [], "missing-corresponding-source"
        return corresponding, "corresponding-source"
    patched = [p for p in top_files if patched_re.fullmatch(p.name)]
    if patched:
        if recipe_name in COMPLETE_SOURCE_REQUIRED_RECIPES:
            corresponding = [p for p in top_files if corresponding_re.fullmatch(p.name)]
            if not corresponding:
                return [], "missing-corresponding-source"
            return patched + corresponding, "patched-with-corresponding-source"
        return patched, "patched"
    if allow_gcc_shared_exception and pf_name.startswith("gcc-source-"):
        shared = [p for p in top_files if shared_re.fullmatch(p.name)]
        if shared:
            return shared, "gcc-source-shared-unpatched-exception"
    return [], None

def resolve_recipe_source(recipe_name, pkg_version, pkg_names):
    resolved_tuples = set()
    for pkg in sorted(pkg_names):
        tup, err = resolve_pkg_pr(pkg, recipe_name, pkg_version)
        if err:
            return None, [], None, None, None, err
        resolved_tuples.add(tup)
    if len(resolved_tuples) != 1:
        return None, [], None, None, None, f"conflicting pkgdata (PE,PV,PR) across packages of {recipe_name} ({pkg_version}): {sorted(resolved_tuples)}"
    pe, pv_no_epoch, pr = next(iter(resolved_tuples))

    epoch_match = re.match(r"^([0-9]+):(.*)$", pkg_version)
    effective_pe = epoch_match.group(1) if epoch_match else pe
    pe_prefix = f"{effective_pe}_" if effective_pe and effective_pe != "0" else ""

    exact_pf = f"{recipe_name}-{pe_prefix}{pv_no_epoch}-{pr}"
    any_pr_pat = re.compile(rf"^{re.escape(recipe_name)}-{re.escape(pe_prefix)}{re.escape(pv_no_epoch)}(?:-r[0-9]+(?:\.[0-9]+)?)?$")

    bad_sym_dirs = sorted({
        d for pf_name, dirs in symlink_pf_dirs.items()
        if any_pr_pat.fullmatch(pf_name) for d in dirs
    })
    if bad_sym_dirs:
        return None, [], None, None, None, (
            f"symlink forbidden in deploy/sources recipe directory for {recipe_name} ({pkg_version}): {bad_sym_dirs[0]}"
        )

    same_pv_dirs = sorted({
        d for pf_name, dirs in arch_pf_dirs.items()
        if any_pr_pat.fullmatch(pf_name) for d in dirs
    })
    if same_pv_dirs:
        if len(same_pv_dirs) > 1:
            rels = ", ".join(d.relative_to(src_dir).as_posix() for d in same_pv_dirs)
            return None, [], None, None, None, (
                f"conflicting PR/arch directories for {recipe_name} ({pkg_version}, expected {exact_pf}): {rels} "
                f"(clean stale PR directories in deploy/sources before building)"
            )
        chosen_dir = same_pv_dirs[0]
        if chosen_dir.name != exact_pf:
            return None, [], None, None, None, (
                f"deploy/sources PR mismatch for {recipe_name} ({pkg_version}): "
                f"found '{chosen_dir.relative_to(src_dir).as_posix()}', expected '{exact_pf}'"
            )
        tarballs, mode = select_archiver_tarballs(chosen_dir, recipe_name, allow_gcc_shared_exception=False)
        if not tarballs:
            if mode == "missing-corresponding-source":
                return None, [], None, None, None, (
                    f"missing required -corresponding-source.tar.* archive in {chosen_dir.relative_to(src_dir).as_posix()} "
                    f"for multi-source GPL recipe '{recipe_name}' (must include sibling crates and Cargo/git vendor sources)"
                )
            return None, [], None, None, None, (
                f"missing required -patched.tar.* archive in {chosen_dir.relative_to(src_dir).as_posix()} "
                f"(ARCHIVER_MODE[src]='patched'; fallback to -original is forbidden)"
            )
        return chosen_dir, tarballs, mode, pr, None, None

    if recipe_name in GCC_SHARED_RECIPES:
        gcc_exact_pfs = {f"gcc-source-{pv_no_epoch}-{pv_no_epoch}-{pr}", f"gcc-source-{pv_no_epoch}-{pr}"}
        gcc_any_pr_pat = re.compile(rf"^gcc-source-{re.escape(pv_no_epoch)}(?:-{re.escape(pv_no_epoch)})?(?:-r[0-9]+(?:\.[0-9]+)?)?$")
        bad_gcc_syms = sorted({
            d for pf_name, dirs in symlink_pf_dirs.items()
            if gcc_any_pr_pat.fullmatch(pf_name) for d in dirs
        })
        if bad_gcc_syms:
            return None, [], None, None, None, (
                f"symlink forbidden in deploy/sources gcc-source directory for {recipe_name}: {bad_gcc_syms[0]}"
            )
        gcc_dirs = sorted({
            d for pf_name, dirs in arch_pf_dirs.items()
            if gcc_any_pr_pat.fullmatch(pf_name) for d in dirs
        })
        if len(gcc_dirs) > 1:
            rels = ", ".join(d.relative_to(src_dir).as_posix() for d in gcc_dirs)
            return None, [], None, None, None, (
                f"conflicting gcc-source PR directories for {recipe_name} ({pkg_version}, expected {pr}): {rels}"
            )
        if len(gcc_dirs) == 1:
            chosen_dir = gcc_dirs[0]
            if chosen_dir.name not in gcc_exact_pfs:
                return None, [], None, None, None, (
                    f"gcc-source PR mismatch for {recipe_name} ({pkg_version}): "
                    f"found '{chosen_dir.relative_to(src_dir).as_posix()}', expected PR '{pr}'"
                )
            tarballs, mode = select_archiver_tarballs(chosen_dir, recipe_name, allow_gcc_shared_exception=True)
            if not tarballs:
                return None, [], None, None, None, (
                    f"missing archiver source tarball in {chosen_dir.relative_to(src_dir).as_posix()}"
                )
            gcc_mode = "gcc-shared-patched" if mode == "patched" else mode
            gcc_shared_meta = {
                "source_recipe": f"gcc-source-{pv_no_epoch}",
                "source_pv": pv_no_epoch,
                "source_pr": pr,
                "source_pf": chosen_dir.name,
            }
            return chosen_dir, tarballs, gcc_mode, pr, gcc_shared_meta, None

    if recipe_name in GLIBC_SHARED_RECIPES:
        glibc_tup, glibc_err = resolve_shared_recipe_tuple("glibc", pkg_version)
        if glibc_err:
            return None, [], None, None, None, (
                f"failed to resolve shared glibc source for {recipe_name} ({pkg_version}): {glibc_err}"
            )
        glibc_pe, glibc_pv, glibc_pr = glibc_tup
        glibc_pe_prefix = f"{glibc_pe}_" if glibc_pe and glibc_pe != "0" else ""
        glibc_exact_pf = f"glibc-{glibc_pe_prefix}{glibc_pv}-{glibc_pr}"
        glibc_any_pr_pat = re.compile(
            rf"^glibc-{re.escape(glibc_pe_prefix)}{re.escape(glibc_pv)}(?:-r[0-9]+(?:\.[0-9]+)?)?$"
        )
        bad_glibc_syms = sorted({
            d for pf_name, dirs in symlink_pf_dirs.items()
            if glibc_any_pr_pat.fullmatch(pf_name) for d in dirs
        })
        if bad_glibc_syms:
            return None, [], None, None, None, (
                f"symlink forbidden in deploy/sources glibc directory for {recipe_name}: {bad_glibc_syms[0]}"
            )
        glibc_dirs = sorted({
            d for pf_name, dirs in arch_pf_dirs.items()
            if glibc_any_pr_pat.fullmatch(pf_name) for d in dirs
        })
        if len(glibc_dirs) > 1:
            rels = ", ".join(d.relative_to(src_dir).as_posix() for d in glibc_dirs)
            return None, [], None, None, None, (
                f"conflicting glibc PR directories for {recipe_name} ({pkg_version}, expected {glibc_exact_pf}): {rels}"
            )
        if len(glibc_dirs) == 1:
            chosen_dir = glibc_dirs[0]
            if chosen_dir.name != glibc_exact_pf:
                return None, [], None, None, None, (
                    f"glibc PR mismatch for {recipe_name} ({pkg_version}): "
                    f"found '{chosen_dir.relative_to(src_dir).as_posix()}', expected '{glibc_exact_pf}'"
                )
            tarballs, _ = select_archiver_tarballs(chosen_dir, "glibc", allow_gcc_shared_exception=False)
            if not tarballs:
                return None, [], None, None, None, (
                    f"missing required -patched.tar.* archive in {chosen_dir.relative_to(src_dir).as_posix()} "
                    f"for shared glibc recipe '{recipe_name}'"
                )
            shared_meta = {
                "source_recipe": "glibc",
                "source_pv": glibc_pv,
                "source_pr": glibc_pr,
                "source_pf": glibc_exact_pf,
            }
            return chosen_dir, tarballs, "glibc-shared-patched", glibc_pr, shared_meta, None
        return None, [], None, None, None, (
            f"no matching shared glibc deploy/sources directory '{glibc_exact_pf}' for {recipe_name} ({pkg_version})"
        )

    return None, [], None, None, None, f"no matching deploy/sources directory '{exact_pf}' for {recipe_name} ({pkg_version})"

selected = []
errors = []
for (rname, ver), pkg_names in sorted(recipes.items()):
    chosen_dir, tarballs, mode, pr, shared_meta, err = resolve_recipe_source(rname, ver, pkg_names)
    if err:
        errors.append(err)
    else:
        for fpath in tarballs:
            selected.append((rname, ver, pr, mode, shared_meta, chosen_dir.relative_to(src_dir).as_posix(), fpath))

if errors:
    sample = "; ".join(errors[:8])
    suffix = f" ... (+{len(errors) - 8} more)" if len(errors) > 8 else ""
    sys.exit(f"Error: build-time copyleft snapshot verification failed ({len(errors)} recipe(s)): {sample}{suffix}")

file_digests = {}
snapshot_entries = []
for rname, ver, pr, mode, shared_meta, source_dir_rel, fpath in selected:
    rel = fpath.relative_to(src_dir).as_posix()
    if rel not in file_digests:
        file_digests[rel] = sha256_and_size(fpath)
    digest, size = file_digests[rel]
    entry_doc = {
        "recipe_name": rname,
        "package_version": ver,
        "pr": pr,
        "mode": mode,
        "source_dir": source_dir_rel,
        "rel_path": rel,
        "size": size,
        "sha256": digest,
    }
    if shared_meta:
        entry_doc.update(shared_meta)
    snapshot_entries.append(entry_doc)

snapshot_doc = {
    "schema": 1,
    "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "image_file": image_path.name,
    "image_stem": image_stem,
    "image_size": image_size,
    "image_sha256": image_sha256,
    "license_manifest": str(lic_path),
    "license_manifest_size": lic_size,
    "license_manifest_sha256": lic_sha256,
    "deploy_dir_src": str(src_dir),
    "pkgdata_dir": str(pkgdata_dir),
    "allowed_arches": sorted(allowed_arches),
    "recipe_count": len(recipes),
    "file_count": len(file_digests),
    "recipes": snapshot_entries,
}

# Publish only a complete file, and never replace an existing snapshot,
# including one published between the initial existence check and this link.
fd, tmp_name = tempfile.mkstemp(prefix=f".{snapshot_path.name}.tmp.", dir=snapshot_path.parent)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as tmp_file:
        json.dump(snapshot_doc, tmp_file, indent=2)
        tmp_file.write("\n")
        tmp_file.flush()
        os.fchmod(tmp_file.fileno(), 0o444)
        os.fsync(tmp_file.fileno())
    try:
        os.link(tmp_name, snapshot_path)
    except FileExistsError:
        sys.exit(f"Error: copyleft snapshot already published at {snapshot_path}; refusing to replace it.")
finally:
    os.unlink(tmp_name)

print(f"SNAPSHOT={snapshot_path}")
print(f"IMAGE_SHA256={image_sha256}")
print(f"RECIPE_COUNT={len(recipes)}")
print(f"FILE_COUNT={len(file_digests)}")
