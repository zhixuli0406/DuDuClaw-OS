# DuDuClaw OS -- AI runtime payload.
#
# Shared IMAGE_INSTALL data file (same shape as duduclaw-image-desktop.inc /
# -flatpak.inc / -compat.inc): pure IMAGE_INSTALL, no `inherit`, no `require`,
# no WKS_FILE opinion. Required only by duduclaw-image-appliance.bb so the
# live-installer ISO stays lean.
#
# Open-source policy (H-02 Option A): only the five open-source AI coding CLIs
# (codex, qwen, kimi, opencode, vibe) are pre-bundled under
# /opt/duduclaw/runtimes/. Commercial/proprietary CLIs are installed online
# into /data/duduclaw by the user through Dashboard or CLI using the
# preinstalled nodejs-npm / curl toolchain.

# nodejs + nodejs-npm: Node 22 executes the three bundled open-source npm CLIs
# (codex, qwen, kimi), and npm enables on-demand online installation of user-
# chosen CLIs and MCP servers into /data/duduclaw.
IMAGE_INSTALL:append = " nodejs nodejs-npm"

# --- Open-source AI CLI bundle -------------------------------------------
# Five /usr/bin symlinks (codex, qwen, kimi, opencode, vibe) pointing to
# /usr/libexec/duduclaw/duduclaw-runtime-exec. No stubs are created for
# non-bundled CLIs so duduclaw's file-existence detection stays accurate.
IMAGE_INSTALL:append = " duduclaw-ai-runtimes"

# --- Local inference (TODO §1 決策 3A) -----------------------------------
# llama-cpp ships llama-server + llama-cli; duduclaw-llama-server ships the
# systemd unit that runs the former against /data/duduclaw/models. NO MODEL
# WEIGHTS ARE IN THIS IMAGE and that is the design: a curated GGUF is
# 1-5 GB, the root slot has none of that to spare, and weights belong on
# the durable partition that survives an OS update anyway. The unit
# condition-fails cleanly until the gateway's inference.local.download RPC
# puts a model there — an appliance that only uses cloud runtimes shows it
# as inactive (condition), never as a failed restart loop.
#
# The shipped llama-server is a CPU build, not the Vulkan build the design
# doc names. That gap is real, is this round's, and is written up in
# recipes-ai/llama-cpp/llama-cpp_0.4.0.bb's own PACKAGECONFIG comment plus
# docs/guides/ai-runtimes.md — not papered over here.
IMAGE_INSTALL:append = " llama-cpp duduclaw-llama-server"
