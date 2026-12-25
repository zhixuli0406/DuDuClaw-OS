HOMEPAGE = "https://github.com/zhixuli0406/DuDuClaw-OS"
LICENSE = "Apache-2.0"
LIC_FILES_CHKSUM = "file://LICENSE;md5=661a8281a2824261a4f61e91bc3ebd35"

inherit cargo cargo-update-recipe-crates features_check systemd
REQUIRED_DISTRO_FEATURES = "systemd"

# Both workspaces resolve aws-lc-sys (spawnd uses the updater on Linux).
# Cargo exports the Yocto target compiler, archiver and flags to build scripts.
DEPENDS += "cmake-native ninja-native"
export AWS_LC_SYS_CMAKE_BUILDER = "1"
export CMAKE_GENERATOR = "Ninja"
# Share the Yocto job limit with Cargo and the nested CMake build. Respect
# explicit Cargo job flags within that limit without adding a duplicate flag.
def duduclaw_protected_build_jobs(d):
    import argparse
    import shlex
    from oe.utils import parallel_make_argument

    limit = max(1, int(parallel_make_argument(d, '%d', limit=4) or '1'))
    parser = argparse.ArgumentParser(add_help=False, allow_abbrev=False, exit_on_error=False)
    parser.add_argument('-j', '--jobs', type=int, action='append', default=[])
    flags = ' '.join(d.getVar(name) or '' for name in ('CARGO_BUILD_FLAGS', 'PACKAGECONFIG_CONFARGS'))
    try:
        args, _ = parser.parse_known_args(shlex.split(flags))
    except (argparse.ArgumentError, ValueError) as error:
        bb.fatal("Invalid Cargo build arguments: %s" % error)
    if len(args.jobs) > 1 or any(not 1 <= jobs <= limit for jobs in args.jobs):
        bb.fatal("Set at most one Cargo jobs flag with a value from 1 to %d (PARALLEL_MAKE limit)" % limit)
    return str(args.jobs[0] if args.jobs else limit)

export CARGO_BUILD_JOBS = "${@duduclaw_protected_build_jobs(d)}"
export CMAKE_BUILD_PARALLEL_LEVEL = "${CARGO_BUILD_JOBS}"
# Let Yocto split debug symbols and cover C sources unpacked outside S and B.
export CARGO_PROFILE_RELEASE_STRIP = "none"
CFLAGS:append = " -ffile-prefix-map=${WORKDIR}=${TARGET_DBGSRC_DIR}"
CXXFLAGS:append = " -ffile-prefix-map=${WORKDIR}=${TARGET_DBGSRC_DIR}"

SRC_URI = "file://${BPN}-src"
S = "${UNPACKDIR}/${BPN}-src"

SYSTEMD_AUTO_ENABLE:${PN} = "disable"
