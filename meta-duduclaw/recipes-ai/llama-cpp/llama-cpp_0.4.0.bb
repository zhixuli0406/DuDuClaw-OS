SUMMARY = "llama.cpp -- llama-server / llama-cli, local GGUF inference for the appliance"
DESCRIPTION = "${SUMMARY}. WP-F of the platform repo's docs/todo/TODO-ai-runtimes-2026-09.md \
(section 1, decision 3A: bundle llama-server with Vulkan and download weights at runtime). \
The image ships the engine; GGUF weights are downloaded at runtime by the \
dashboard/OOBE into /data/duduclaw/models and served by \
duduclaw-llama-server.service (recipes-duduclaw/duduclaw-llama-server/). \
Only llama-server and llama-cli are installed -- see do_install:append for \
what upstream's own install step produces and why the rest is dropped. \
\
No existing recipe was reused because there is none: checked \
openembedded-core, meta-openembedded and meta-virtualization at this kas \
config's pinned revisions (find -iname '*llama*' across all three: zero \
hits) before writing one from scratch."
HOMEPAGE = "https://github.com/ggml-org/llama.cpp"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://LICENSE;md5=223b26b3c1143120c87e2b13111d3e99"

# v0.4.0 -- the newest SEMVER tag as of 2026-09-05, resolved through the
# GitHub API (repos/ggml-org/llama.cpp/releases + /tags), not guessed.
# Upstream publishes TWO kinds of tag: rolling per-CI build tags (b10819,
# b10818, ... several a day) and, newly, semver releases. v0.4.0's own tag
# commit is "llama.cpp : bump version to 0.4.0 (#28386)" (2026-09-04), and
# a versioned release is the right thing for a pinned appliance recipe --
# a b#### tag would encode "whichever CI build we happened to bake on".
SRCREV = "5266f24da75dc449bd56cbed7addb9c8e4a6a73e"
SRC_URI = "git://github.com/ggml-org/llama.cpp.git;protocol=https;nobranch=1"

# nobranch=1: release tags on this repo are not always reachable from the
# branch tip; same escape hatch, and same reason, as recipes-security/
# gitleaks' own SRC_URI comment. No `S = "${WORKDIR}/git"` assignment --
# wrynose's do_unpack hard-errors on that idiom (bitbake.conf sets the git
# default itself; live bake error 2026-09-01, recorded in gitleaks' header).

inherit cmake pkgconfig

# openssl: LLAMA_OPENSSL defaults ON at this tag (top-level CMakeLists) and
# llama-server's HTTPS/model-download path links it. Listed rather than
# switched off -- the server is reachable from the dashboard over
# 127.0.0.1 today, but the same binary is what a future TLS-terminated
# deployment would use, and openssl is already on this image.
DEPENDS = "openssl"

# Build the shader generator for the OE build host, separate from the
# target Vulkan backend. The generator invokes the native glslc.
PACKAGECONFIG ??= "vulkan"
PACKAGECONFIG[vulkan] = "-DGGML_VULKAN=ON -DVulkan_GLSLC_EXECUTABLE=${STAGING_BINDIR_NATIVE}/glslc -DGGML_VULKAN_SHADERS_GEN_TOOLCHAIN=${B}/host-toolchain.cmake,-DGGML_VULKAN=OFF,shaderc-native spirv-headers vulkan-headers vulkan-loader"

LLAMA_PRIVATE_LIBDIR = "${libdir}/duduclaw-llama"
OECMAKE_RPATH = "${LLAMA_PRIVATE_LIBDIR}"

EXTRA_OECMAKE = " \
    -DGGML_NATIVE=OFF \
    -DGGML_BACKEND_DL=OFF \
    -DBUILD_SHARED_LIBS=ON \
    -DCMAKE_INSTALL_LIBDIR:PATH=${LLAMA_PRIVATE_LIBDIR} \
    -DLLAMA_BUILD_SERVER=ON \
    -DLLAMA_BUILD_TOOLS=ON \
    -DLLAMA_BUILD_EXAMPLES=OFF \
    -DLLAMA_BUILD_TESTS=OFF \
    -DLLAMA_BUILD_APP=OFF \
    -DLLAMA_ALL_WARNINGS=OFF \
"

# -DGGML_NATIVE=OFF is mandatory, not tidiness: ggml's default ON runs
# -march=native probes against the BUILD machine (aarch64 here), which
# either fails outright or -- worse on an x86-64 builder -- bakes in
# instructions the target may not have. With it off, ggml takes its ISA
# level from the compiler flags OE already passes, i.e. this distro's own
# x86-64-v3 tune. Nothing extra needs to be appended for AVX2/FMA/BMI2:
# that IS x86-64-v3 (conf/machine/duduclaw-genericx86-64.conf sets
# DEFAULTTUNE = "x86-64-v3" and documents why, and duduclaw-qemux86-64
# already used that tune).
#
# Both executables use private shared libraries, so the embedded SPIR-V
# shaders are shipped once. Link the backends directly (GGML_BACKEND_DL=OFF)
# and keep the CPU backend available in the same installation.
do_configure:prepend() {
    if ${@bb.utils.contains('PACKAGECONFIG', 'vulkan', 'true', 'false', d)}; then
        # OE separates ccache from the compiler. Preserve any trailing
        # arguments from the original build compiler commands.
        set -- ${BUILD_CC}
        if [ -n "${OECMAKE_NATIVE_C_COMPILER_LAUNCHER}" ]; then
            shift
        fi
        shift
        host_cc_args="$*"
        set -- ${BUILD_CXX}
        if [ -n "${OECMAKE_NATIVE_CXX_COMPILER_LAUNCHER}" ]; then
            shift
        fi
        shift
        host_cxx_args="$*"

        # Leave CMAKE_SYSTEM_NAME unset so this subproject is native.
        # Clear inherited target flags before CMake probes the toolchain.
        cat > "${B}/host-toolchain.cmake" <<EOF
unset(ENV{CFLAGS})
unset(ENV{CXXFLAGS})
unset(ENV{CPPFLAGS})
unset(ENV{LDFLAGS})
unset(ENV{PKG_CONFIG_PATH})
unset(ENV{PKG_CONFIG_LIBDIR})
unset(ENV{PKG_CONFIG_SYSROOT_DIR})
set(CMAKE_C_COMPILER "${OECMAKE_NATIVE_C_COMPILER}")
set(CMAKE_CXX_COMPILER "${OECMAKE_NATIVE_CXX_COMPILER}")
set(CMAKE_C_COMPILER_LAUNCHER "${OECMAKE_NATIVE_C_COMPILER_LAUNCHER}")
set(CMAKE_CXX_COMPILER_LAUNCHER "${OECMAKE_NATIVE_CXX_COMPILER_LAUNCHER}")
set(CMAKE_AR "${OECMAKE_NATIVE_AR}" CACHE FILEPATH "")
set(CMAKE_RANLIB "${OECMAKE_NATIVE_RANLIB}" CACHE FILEPATH "")
set(CMAKE_NM "${OECMAKE_NATIVE_NM}" CACHE FILEPATH "")
set(CMAKE_C_FLAGS "$host_cc_args ${BUILD_CFLAGS} -ffile-prefix-map=${WORKDIR}=${TARGET_DBGSRC_DIR}" CACHE STRING "")
set(CMAKE_CXX_FLAGS "$host_cxx_args ${BUILD_CXXFLAGS} -ffile-prefix-map=${WORKDIR}=${TARGET_DBGSRC_DIR}" CACHE STRING "")
set(CMAKE_EXE_LINKER_FLAGS "${BUILD_LDFLAGS}" CACHE STRING "")
set(CMAKE_SHARED_LINKER_FLAGS "${BUILD_LDFLAGS}" CACHE STRING "")
set(CMAKE_MODULE_LINKER_FLAGS "${BUILD_LDFLAGS}" CACHE STRING "")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE NEVER)
EOF
    fi
}

do_install:append() {
    # Upstream's install step lays down every tool it built
    # (llama-quantize, llama-perplexity, llama-imatrix, llama-tokenize,
    # llama-gguf-split, ...). This image needs exactly two: llama-server
    # (what duduclaw-llama-server.service runs) and llama-cli (the manual
    # smoke test a human uses over serial to prove a model loads at all).
    # Drop the remaining tools at install time to keep the root slot small.
    for f in "${D}${bindir}"/*; do
        case "$(basename "$f")" in
            llama-server|llama-cli) ;;
            *) rm -rf "$f" ;;
        esac
    done
    # Keep the two runtime implementations and versioned SONAME links.
    # Drop libraries for the discarded tools and development-only files.
    rm -rf "${D}${includedir}" "${D}${LLAMA_PRIVATE_LIBDIR}/cmake" "${D}${LLAMA_PRIVATE_LIBDIR}/pkgconfig"
    for f in "${D}${LLAMA_PRIVATE_LIBDIR}"/*.so; do
        case "$(basename "$f")" in
            libllama-cli-impl.so|libllama-server-impl.so) ;;
            libllama-*-impl.so) rm "$f" ;;
            *)
                if [ -L "$f" ]; then
                    rm "$f"
                fi
                ;;
        esac
    done
}

FILES:${PN} = "${bindir}/llama-server ${bindir}/llama-cli ${LLAMA_PRIVATE_LIBDIR}/*.so*"
PRIVATE_LIBS:${PN} = "libggml*.so* libllama*.so* libmtmd.so*"

# Only meaningful on the x86-64 machines this layer defines -- the tune
# argument above is x86-specific and the binaries are large. ANCHORED
# (COMPATIBLE_MACHINE is matched with re.match(), and this layer's MACHINE
# values carry the "duduclaw-" prefix; an unanchored alternation silently
# matches nothing -- the failure duduclaw-flatpak-offline-repo.bb's own
# header records).
COMPATIBLE_MACHINE = "^duduclaw-qemux86-64$|^duduclaw-genericx86-64$"
