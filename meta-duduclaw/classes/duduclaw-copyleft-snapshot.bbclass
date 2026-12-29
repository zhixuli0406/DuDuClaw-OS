# A Live ISO can rebuild its WIC dependency inside the same BitBake run.
# Capture the exact image from IMGDEPLOYDIR before sstate deploys it and before
# do_bootimg can consume it. do_rootfs already brings in do_deploy_archives
# and writes the license manifest for this IMAGE_NAME.
DUDUCLAW_COPYLEFT_SNAPSHOT_SCRIPT = "${@bb.utils.which(d.getVar('BBPATH'), 'libexec/duduclaw-copyleft-snapshot.py')}"
do_image_complete[file-checksums] += "${DUDUCLAW_COPYLEFT_SNAPSHOT_SCRIPT}:True"
IMAGE_POSTPROCESS_COMMAND:append = " duduclaw_capture_wic_snapshot"

python duduclaw_capture_wic_snapshot() {
    from pathlib import Path
    import subprocess
    import sys

    if "wic" not in d.getVar("IMAGE_FSTYPES").split():
        return

    stem = d.getVar("IMAGE_NAME")
    image = Path(d.getVar("IMGDEPLOYDIR")) / (stem + ".wic")
    if image.is_symlink() or not image.is_file():
        bb.fatal("Expected exact staged WIC for copyleft snapshot: %s" % image)

    manifest = Path(d.getVar("LICENSE_DIRECTORY")) / d.getVar("SSTATE_PKGARCH") / stem / "license.manifest"
    if not manifest.is_file() or manifest.resolve().parent.name != stem:
        bb.fatal("Expected same-batch license.manifest for copyleft snapshot: %s" % manifest)

    target_vendor = d.getVar("TARGET_VENDOR")
    target_os = d.getVar("TARGET_OS")
    arches = [d.getVar("TARGET_SYS"), "allarch", "allarch%s-linux" % target_vendor]
    for arch in (d.getVar("TUNE_PKGARCH"), d.getVar("MACHINE_ARCH")):
        if arch:
            arches.extend((arch, "%s%s-%s" % (arch, target_vendor, target_os)))
    if target_os:
        arches.extend(("%s%s-%s" % (arch, target_vendor, target_os) for arch in ("allarch", "all")))

    # Keep snapshots out of IMGDEPLOYDIR, where sstate would register them as
    # disposable image outputs and remove them on the next do_image_complete.
    deploy = Path(d.getVar("DEPLOY_DIR_IMAGE"))
    deploy.mkdir(parents=True, exist_ok=True)
    snapshot = deploy / (stem + ".copyleft-snapshot.json")
    args = [
        sys.executable, d.getVar("DUDUCLAW_COPYLEFT_SNAPSHOT_SCRIPT"),
        str(image), stem, str(manifest), d.getVar("DEPLOY_DIR_SRC"),
        d.getVar("PKGDATA_DIR"), ",".join(arches), str(snapshot),
    ]
    result = subprocess.run(args, capture_output=True, text=True)
    if result.returncode:
        bb.fatal("WIC copyleft snapshot failed for %s:\n%s" % (stem, result.stderr))
    bb.note(result.stdout.rstrip())
}
