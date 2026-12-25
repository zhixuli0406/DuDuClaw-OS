# AI runtimes and local models on DuDuClaw OS

Starting in **v1.0.0 GA** (embedding platform **v1.89.0**), the DuDuClaw OS
desktop image pre-bundles **five open-source AI coding CLIs** under
`/opt/duduclaw/runtimes` (bundle stamp `20261225`,
`DUDUCLAW_AI_RUNTIMES_DATE = "20261225"`): `codex`, `qwen`, `kimi`,
`opencode`, and `vibe`. All five are on `PATH` at first boot, and
Vulkan-enabled `llama-server` (with x86-64-v3 CPU fallback) is ready for
local inference with no network at all.

**Proprietary / commercial AI CLIs** (`claude`, `copilot`, `grok`,
`cursor-agent` / `agent`, and `kiro-cli`) are intentionally **not** bundled
in shipping images and have **no `/usr/bin` stub symlinks** so DuDuClaw's
file-existence runtime detection remains accurate. Users install them on
demand into `/data/duduclaw` via the DuDuClaw Dashboard or CLI under each
vendor's own terms, using the preinstalled `nodejs-npm` and `curl`
toolchain. (Earlier pre-GA releases up to `v0.6.0` used bundle `20261222`
with nine CLIs; Gemini CLI was removed in `v0.5.0`.)

This guide covers what is bundled, how transitive open-source licences are
collected, how to install commercial CLIs online, where credentials are
stored, how to run local models, and how to regenerate the open-source
bundle. For the product-side view of multi-runtime task delegation, see
`docs/features/13-multi-runtime.md` in the platform repo.

## What is installed

| Command | Package | Pinned version (`20261225` bundle) | Source | Licence |
|---------|---------|---------|--------|---------|
| `codex` | `@openai/codex` | 0.153.4 | npm | Apache-2.0 |
| `qwen` | `@qwen-code/qwen-code` | 0.23.0 | npm | Apache-2.0 (by the `LICENSE` file in the package; upstream npm metadata omits the `license` field) |
| `kimi` | `@moonshot-ai/kimi-code` | 0.41.0 | npm | MIT |
| `opencode` | OpenCode | 1.18.29 | GitHub releases (`anomalyco/opencode`) | MIT |
| `vibe` | `mistral-vibe` | 2.25.0 | PyPI | Apache-2.0 |
| `llama-server`, `llama-cli` | llama.cpp | recipe `llama-cpp_0.4.0.bb` (`GGML_VULKAN=ON`) | GitHub, built from source | MIT |

Everything except `llama.cpp` lives under `/opt/duduclaw/runtimes/`, and
each of the five `/usr/bin` names (`codex`, `qwen`, `kimi`, `opencode`,
`vibe`) is a symlink to one dispatcher,
`/usr/libexec/duduclaw/duduclaw-runtime-exec`, which sets `NODE_PATH`,
`PATH`, and `PYTHONPATH` into that tree before exec'ing the real entry point.

`/opt/duduclaw/runtimes/MANIFEST.txt` on the running image is the
authoritative record: exact version, source URL, and SHA-256 digest for
every bundled component. `/opt/duduclaw/runtimes/LICENSES/` holds the five
top-level upstream licence/NOTICE files, embedded vendor tool licences
(such as `@qwen-code/qwen-code`'s `vendor/ripgrep/COPYING`), and all
collected transitive npm and PyPI dependency licence/NOTICE texts
(`npm-transitive/`, `python-transitive/`), indexed in
`/opt/duduclaw/runtimes/LICENSES/THIRD-PARTY-INDEX.txt`. Weak-copyleft
transitive dependencies — including `@img/sharp-libvips-linux-x64` 1.3.2
(`(MPL-1.1 OR LGPL-2.1-only)` & `LGPL-2.1-or-later` & `LGPL-3.0-or-later`,
pulled via `@qwen-code/qwen-code` → `sharp` 0.35.3, statically linking
`libvips` 8.18.3 + `libvips-cpp-soversion.patch`, `glib` 2.89.1 +
`glib-without-gregex.patch`, `libexif` 0.6.26, `libheif` 1.23.1, `cairo`
1.18.4 (`MPL-1.1 OR LGPL-2.1-only`), `fribidi` 1.0.16, `pango` 1.58.0, and
`librsvg` 2.62.90; full licence texts at
`/usr/share/common-licenses/generic_MPL-1.1`,
`/usr/share/common-licenses/generic_LGPL-2.1-only`,
`/usr/share/common-licenses/generic_LGPL-2.1-or-later`, and
`/usr/share/common-licenses/generic_LGPL-3.0-or-later`, covered by
`WRITTEN-OFFER.txt`) and `certifi` 2026.7.22 (`MPL-2.0`) — are additionally
enumerated in `/opt/duduclaw/runtimes/LICENSES/COPYLEFT-NOTICE.txt`
alongside `/opt/duduclaw/runtimes/LICENSES/LICENSE-MANIFEST`.

### Not bundled (installed online on demand)

None of the following CLIs ship in the v1.0.0 GA image, and there are
deliberately **no `/usr/bin` stub symlinks** for them: `duduclaw` decides
"installed" by whether the executable exists, so a stub would falsely show
an uninstalled runtime as ready in the Dashboard and OOBE.

- **Claude Code (`claude`, `@anthropic-ai/claude-code`)** — proprietary
  (Anthropic Commercial ToS). Install online with one click from the
  DuDuClaw Dashboard (`npm install -g @anthropic-ai/claude-code`) into
  `/data/duduclaw`.
- **GitHub Copilot CLI (`copilot`, `@github/copilot`)** — proprietary
  (GitHub Copilot terms). Install online from the DuDuClaw Dashboard
  (`npm install -g @github/copilot`) into `/data/duduclaw`.
- **Grok Build (`grok`)** — proprietary (xAI ToS). Install online using the
  vendor command shown in the Dashboard (installs under
  `$HOME/.grok/bin/grok`, auto-detected by the gateway).
- **Cursor agent (`agent` / `cursor-agent`)** — proprietary (Anysphere ToS).
  Install online using the vendor command shown in the Dashboard
  (`curl https://cursor.com/install -fsS | bash`, installs under
  `~/.local/bin/cursor-agent`, auto-detected by the gateway).
- **Kiro CLI (`kiro-cli`)** — proprietary and ~1 GiB unpacked. The
  Dashboard's runtime page shows the vendor install command
  (`curl -fsSL https://cli.kiro.dev/install | bash`), which installs under
  `/data/duduclaw/.local/bin` and is probed automatically by the gateway.
- **Gemini CLI (`gemini`)** — removed from the DuDuClaw platform in v1.75.0
  and dropped from the OS runtime bundle starting in v0.5.0. The Gemini API
  provider is unaffected.
- **Antigravity (`agy`)** — never bundled in any image, and removed from the
  platform in v1.77.1.
- **Model weights** — no GGUF ships in the image. A curated model is 1–5 GB
  and belongs on the durable `/data` partition, so the Dashboard downloads
  one into `/data/duduclaw/models` on request.

## Where credentials live

Every bundled or online-installed CLI resolves its credential directory from
`$HOME`:

```
~/.codex/auth.json            ~/.qwen/
~/.kimi/                      ~/.local/share/opencode/
~/.config/mistral/            ~/.claude/.credentials.json
~/.copilot/                   ~/.grok/auth.json
~/.local/share/cursor-agent/
```

On this image `$HOME` for the gateway is **`/data/duduclaw`**, set by
`/usr/lib/systemd/system/duduclaw-gateway.service.d/20-home.conf`. That
matters twice over: root is read-only on the shipping image, so a login
writing to `/root` would fail outright; and root is what an A/B update
overwrites wholesale, so anything that *did* land there would vanish on the
next update. `/data` survives both.

The directory is mode **0700, owner `duduclaw`** (uid 1000, the account the
gateway runs as since v0.4.0; before that it was owner root). Ownership is
set at boot by `systemd-tmpfiles` from `duduclaw-home.conf`
(`duduclaw-home-owner.service`), and `duduclaw-firstboot-provision.sh` uses
the same file. It holds live AI API tokens; `duduclaw-kiosk`, the only other
real local account, must not be able to read them.

The one file under that home another account used to read — the Windows
RemoteApp registry the kiosk shell turns into Launcher tiles — no longer
lives there: `duduclaw compat windows-vm app-add` writes it to
`/data/system/windows-vm/apps.toml` (owned by `duduclaw` since v0.4.0,
world-readable, created by the tmpfiles file in `duduclaw-cli`), because the
gateway unit and root's profile set
`DUDUCLAW_WINDOWS_VM_APPS_DIR=/data/system/windows-vm`. Migration
`1788717600` moves an existing registry on machines provisioned before this
change.

The dispatcher applies the same default for interactive use: a human
running `codex` in a root login shell gets `HOME=/data/duduclaw` too,
rather than scattering tokens into `/root`. Since v0.4.0 the dispatcher
then re-executes the CLI as `duduclaw` through `setpriv --no-new-privs`, so
hooks and MCP servers the CLI starts never run as root. (SSH is off by
default; since v0.5.0 maintenance-mode SSH logs in only as the restricted
`duduclaw-maint` account using a per-window public key.)

### Subscription logins vs API keys

API keys are the supported path and the default recommendation. Signing a
consumer subscription (Claude Pro/Max, ChatGPT, Google, Copilot, …) into a
third-party product is a vendor-terms question:
[Anthropic's policy](https://code.claude.com/docs/en/legal-and-compliance)
does not let third-party products route requests through Claude subscription
credentials and may be enforced without notice, and Google's
[Gemini CLI terms](https://geminicli.com/docs/resources/tos-privacy/) say
third-party software accessing the service through a subscription sign-in may
get the account suspended or terminated. OpenAI's and xAI's positions are
unclear; their terms still apply. The OOBE shows that risk and requires an
explicit acknowledgement before offering a subscription login.

## Local models

`llama-server` runs under `duduclaw-llama-server.service`, which is
**inert until a model exists**:

- `ConditionPathExists=/data/duduclaw/llama-server.env`
- `ConditionPathIsDirectory=/data/duduclaw/models`

A failed condition is not a failure — systemd marks the unit
condition-failed and moves on. An appliance that only ever uses cloud
runtimes never sees a restart loop. Configure it by writing the env file
and restarting:

```sh
install -d -m 0755 /data/duduclaw/models
cat >/data/duduclaw/llama-server.env <<'EOF'
LLAMA_MODEL=/data/duduclaw/models/Qwen3-4B-Q4_K_M.gguf
LLAMA_CTX=8192
LLAMA_PORT=8080
LLAMA_EXTRA_ARGS=
EOF
systemctl restart duduclaw-llama-server
curl -s http://127.0.0.1:8080/v1/models
```

The dashboard's local-models page drives exactly this through the gateway's
`inference.local.*` RPCs. The server binds `127.0.0.1` only: it is an
unauthenticated HTTP API, and the firewall is a second layer, not the
first.

Since v0.4.0 the service runs as `duduclaw`, the same account as the
gateway, and no longer loads `llama-server.env` as an `EnvironmentFile=`
(through v0.3.0 it ran as root and read that file, which the gateway's
account can write). `/usr/libexec/duduclaw/llama-server-run` reads the file
as uid 1000 and accepts only the four `LLAMA_*` keys shown above:
`LLAMA_MODEL` must be under `/data/duduclaw/models`, and `LLAMA_EXTRA_ARGS`
may not contain `--host` or `--port`.

### Vulkan acceleration and CPU fallback

The Vulkan recipe (introduced in v0.6.0 and carried into v1.0.0 GA) enables
Vulkan by default. On supported Intel and AMD integrated GPUs, `llama.cpp`
uses its default `-ngl auto` to choose how many model layers to offload
(physical-hardware Intel N305 / AMD Ryzen 7 8845HS iGPU Vulkan offload and
throughput remain on the pending physical-hardware verification checklist).
Existing `LLAMA_EXTRA_ARGS` settings can still override the layer count. The
service gets the supplementary `render` group and access to DRM devices
through systemd. Mesa stores its shader cache in the service-owned
`/run/duduclaw-llama-server` directory for the lifetime of the service.

With no usable hardware GPU, inference uses the x86-64-v3 CPU backend.
Automatic device selection skips Mesa's lavapipe software Vulkan device.
To force CPU inference when troubleshooting a driver or GPU memory issue,
run `systemctl edit duduclaw-llama-server` from a root shell and add the
following drop-in.

```ini
[Service]
Environment=GGML_VK_VISIBLE_DEVICES=
```

Restart the service after saving. The empty value gives `llama.cpp` an empty
Vulkan device list. Remove that line from the drop-in, reload systemd, and
restart the service to restore automatic GPU selection. This variable is
read from the service environment. The gateway's `llama-server.env`
continues to accept only the four documented `LLAMA_*` keys.

Use `llama-server --list-devices` in a shell with render node access to
list available hardware. After loading a model through the service, check
`journalctl -u duduclaw-llama-server -b` for the selected backend and the
number of layers offloaded. The `/v1/models` response confirms the server
is up. Use the service log to verify which device runs the model.

## Fine-tuning

There is no on-device training path, and the image does not pretend
otherwise. Every 2026-era post-training stack (LLaMA-Factory, Unsloth,
Axolotl) assumes CUDA or ROCm, and both reference machines — Intel N305 and
Ryzen 8845HS — have integrated graphics only.

What ships instead is a `compat.d` declaration,
`/usr/share/duduclaw/compat.d/llamafactory.toml`, that gives `duduclaw
compat list` a row explaining the requirement (discrete NVIDIA GPU +
NVIDIA Container Toolkit) and a one-command Docker entry point for anyone
who has one. Dataset export and remote/cloud training are the supported
path for everyone else, from the dashboard's fine-tuning page.

## Refreshing the bundle

The payload consists of two paired pre-generated tarballs (plus `.sha256`
sidecars) under `meta-duduclaw/recipes-duduclaw/duduclaw-ai-runtimes/files/`:
- `duduclaw-ai-runtimes-<YYYYMMDD>.tar.zst` (`.sha256`) — the five open-source
  CLIs and their recursive licence/NOTICE tree;
- `duduclaw-ai-runtimes-<YYYYMMDD>-copyleft-sources.tar.zst` (`.sha256`) —
  verified pinned corresponding source archives and external patches for all
  LGPL/MPL transitive dependencies (`sharp-libvips`, `glib` + patch,
  `libexif`, `libheif`, `cairo`, `fribidi`, `pango`, `librsvg`, `libvips` +
  patch, and `certifi`) indexed in `SOURCES-MANIFEST.json` and
  `SOURCES-MANIFEST.sha256`.

All four files are **gitignored** — reproducible from `gen-ai-runtimes-bundle.sh`
plus the versions pinned inside it, and multi-hundred-MB prebuilt dependency
trees do not belong in git history. Both `do_install()` and `do_ar_patched()`
verify the `.sha256` sidecars fail-closed before unpacking or archiving.

To regenerate, from the repo root:

```sh
docker run --rm --platform linux/amd64 \
  -e DATE_TAG=20261225 \
  -v "$PWD/meta-duduclaw/recipes-duduclaw/duduclaw-ai-runtimes:/gen" \
  -v "$PWD/meta-duduclaw/recipes-duduclaw/duduclaw-ai-runtimes/files:/out" \
  -w /gen node:22-bookworm \
  bash /gen/gen-ai-runtimes-bundle.sh 2>&1 | tee gen-ai-runtimes-bundle-$(date +%F).log
```

When changing the bundle stamp, set `DATE_TAG` and
`DUDUCLAW_AI_RUNTIMES_DATE` in `duduclaw-ai-runtimes.bb` to the same value.

`--platform linux/amd64` is not optional. Half the payload is prebuilt
native code — npm resolves `optionalDependencies` by `process.platform`,
OpenCode comes from its linux-x64 release archive, and the Python wheels
are pinned to `cp314` / `manylinux_2_28_x86_64` to match the image's own
Python 3.14. Generating on an arm64 host without that flag produces a tree
that installs cleanly and then fails at exec time on the appliance.

Version pins live at the top of the generator (`V_CODEX`, `V_QWEN`,
`V_KIMI`, `V_VIBE`, `V_OPENCODE`). Every refresh automatically walks
`node_modules/` and `python/*.dist-info` to collect all transitive
`LICENSE` / `NOTICE` texts into `LICENSES/` and generates
`LICENSES/THIRD-PARTY-INDEX.txt`. Both `duduclaw-ai-runtimes.bb` and
`duduclaw-shipping-qa.inc` fail closed if `THIRD-PARTY-INDEX.txt` is
missing or if any proprietary CLI artifact appears in the bundle.

## Root slot budget

`DUDUCLAW_AB_SLOT_SIZE_MB` in `duduclaw-image-appliance.bb` is **8192**.
That number is a ceiling, not a step on a ladder: it matches
`MAX_ROOT_BYTES` in the platform repo's
`crates/duduclaw-gateway/src/os_update.rs`, which the update transfer
enforces against the *full declared partition length*, not against real
content. Root-A and root-B must stay identical (the update writes a
slot-A-sized payload into slot B with no resize step), so one constant
governs both.

Dropping the four proprietary CLIs (`claude`, `copilot`, `grok`, `cursor`)
and removing the 3.5 GB offline Flatpak repository substantially increases
free headroom inside the root slot and shrinks the compressed release
assets well below the 2 GiB GitHub Releases limit.

The Vulkan recipe (since v0.6.0) installs private shared libraries under the
system library directory's `duduclaw-llama/` subdirectory. The server and
CLI use one copy of the compiled SPIR-V shaders. Measure the new package
and root filesystem after each Vulkan build and verify the compressed
release assets against the 2 GiB limit.
