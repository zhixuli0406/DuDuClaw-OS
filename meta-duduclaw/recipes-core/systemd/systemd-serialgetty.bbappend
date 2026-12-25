# OE-core's systemd-serialgetty.bb is a GPL-2.0-or-later recipe with an empty
# SRC_URI (its do_install() creates systemd getty unit symlinks directly from
# the recipe). Because archiver.bbclass's create_tarball() returns early when
# SRC_URI == "", BitBake's do_ar_patched produces no archive or output
# directory. Archive the recipe file and this bbappend directly as
# ${PF}-patched.tar.${compression} so deploy/sources carries a real, verifiable
# corresponding source tarball without adding a release-script exemption.

# Resolve this bbappend path immediately at parse time via := so ${THISDIR}
# points to meta-duduclaw/recipes-core/systemd (not the base recipe directory)
# and participates directly in do_ar_patched's file-checksums task signature.
DUDUCLAW_SERIALGETTY_BBAPPEND := "${THISDIR}/systemd-serialgetty.bbappend"
do_ar_patched[file-checksums] += "${FILE}:True ${DUDUCLAW_SERIALGETTY_BBAPPEND}:True"

python do_ar_patched:prepend() {
    d.setVar("_DUDUCLAW_AR_OUTDIR", d.getVar("ARCHIVER_OUTDIR"))
}

python do_ar_patched:append() {
    import os
    import tarfile

    if d.getVarFlag("ARCHIVER_MODE", "src") != "patched":
        return
    if (d.getVar("SRC_URI") or "").strip():
        return

    ar_outdir = d.getVar("_DUDUCLAW_AR_OUTDIR")
    if not ar_outdir:
        bb.fatal("systemd-serialgetty: _DUDUCLAW_AR_OUTDIR was not captured before do_ar_patched")

    pf = d.getVar("PF")
    compression = d.getVarFlag("ARCHIVER_MODE", "compression") or "xz"
    if compression not in ("xz", "gz", "bz2"):
        bb.fatal("systemd-serialgetty: unsupported ARCHIVER_MODE[compression]: %s" % compression)

    bbfile = d.getVar("FILE")
    if not bbfile or not os.path.isfile(bbfile):
        bb.fatal("systemd-serialgetty: recipe FILE missing: %r" % (bbfile,))

    bbappend_path = d.getVar("DUDUCLAW_SERIALGETTY_BBAPPEND")
    if not bbappend_path or not os.path.isfile(bbappend_path):
        bb.fatal("systemd-serialgetty: bbappend file missing: %r" % (bbappend_path,))

    bb.utils.mkdirhier(ar_outdir)
    tarname = os.path.join(ar_outdir, "%s-patched.tar.%s" % (pf, compression))
    tmp_tarname = os.path.join(
        ar_outdir,
        ".%s-patched.tar.%s.tmp.%d" % (pf, compression, os.getpid()),
    )

    def _normalize(ti):
        ti.uid = 0
        ti.gid = 0
        ti.uname = "root"
        ti.gname = "root"
        return ti

    try:
        with tarfile.open(tmp_tarname, "w:%s" % compression) as tf:
            tf.add(bbfile, arcname="%s/%s" % (pf, os.path.basename(bbfile)), filter=_normalize)
            tf.add(
                bbappend_path,
                arcname="%s/bbappends/%s" % (pf, os.path.basename(bbappend_path)),
                filter=_normalize,
            )
        os.replace(tmp_tarname, tarname)
    except Exception:
        if os.path.exists(tmp_tarname):
            os.unlink(tmp_tarname)
        raise
}
