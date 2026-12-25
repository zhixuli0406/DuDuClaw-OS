# DuDuClaw OS Documentation

> Public documentation index for DuDuClaw OS (latest published release **v0.6.0**, embedding platform **v1.88.0**; source tree tracks **v1.0.0 GA candidate**, embedding platform **v1.89.0**, isolated `swtpm` verified, undergoing pre-release legal & security convergence). Every
> document in this repo is filed by the same TYPE × CONFIDENTIALITY rule as
> the DuDuClaw platform repo — see [`../CLAUDE.md`](../CLAUDE.md) →
> "Documentation Classification & Placement".

---

## Start here

| Document | Description |
|----------|-------------|
| <https://os.duduclaw.dudustudio.monster> | The live website and docs site (home + download pages, and this whole doc tree plus the platform repo's public docs at `/docs/`, zh-TW / en / ja) |
| [../README.md](../README.md) · [../README.zh-TW.md](../README.zh-TW.md) | What DuDuClaw OS is, v1.0.0 GA release artifacts and trust chain (Secure Boot + dm-verity + TPM2-LUKS), verify / flash quick start, build pipeline |
| [feature-map.md](feature-map.md) | Workflow Standard v2 feature map for `website/` and `docs-site/` (routes, trilingual locale matrix, Plan B brand checks, reusable verification commands, expected screenshots) |
| [../CHANGELOG.md](../CHANGELOG.md) | Release history (Keep a Changelog 1.1.0; the OS version line is independent of the platform) |
| [../CONTRIBUTING.md](../CONTRIBUTING.md) | Where changes go, definition of done, docs-in-the-same-commit rule |
| [../SECURITY.md](../SECURITY.md) | Vulnerability reporting, scope, release-artifact verification |

## Component references (L1, co-located)

| Document | Description | Status |
|----------|-------------|--------|
| [../meta-duduclaw/README.md](../meta-duduclaw/README.md) | The Yocto layer: target release, layout, image recipes and their roles, builder container, `kas build`, QEMU boot, machine-aliasing gotchas | Current |
| [../appliance/README.md](../appliance/README.md) | The earlier Debian/mkosi appliance line: layout, boot sequence, A/B wiring, Flatpak layer, open points | **Frozen** (reference only) |
| [../appliance/tests/README.md](../appliance/tests/README.md) | VM acceptance-test helper library (QMP screendump, serial expect-login, OCR screen assertions) | Frozen with the line |
| [../website/README.md](../website/README.md) | The zero-build marketing site (home + download pages): screenshot pipeline, interactive modules, what to update on a new release, Cloud Run deploy and custom-domain notes | Current |
| [../docs-site/README.md](../docs-site/README.md) | The documentation site (Astro + Starlight) that publishes this tree and the platform repo's public docs at `/docs/`: how to run it, the public whitelist, the three-locale layout, and the sync script | Current |
| `../deploy/cloudrun/` + `../scripts/deploy-cloudrun.sh` | Cloud Run container for the public site (nginx, CSP/cache headers, extra MIME types) and the build-and-deploy script; one-time domain mapping notes live in `../website/README.md` | Current |

Recipe-level behaviour is documented in each `.bb` / `.bbclass` header
comment; those comments are the reference for that recipe and are not
duplicated here.

## Public docs by type (`docs/<type>/`)

| Document | Description |
|----------|-------------|
| [guides/hardware-requirements.md](guides/hardware-requirements.md) · [zh-TW](guides/zh-TW/hardware-requirements.md) · [ja-JP](guides/ja-JP/hardware-requirements.md) | Hardware requirements and UEFI / Secure Boot / TPM2-LUKS boundary (v1.0.0 GA): x86-64-v3 (AVX2), Live ISO vs installed WIC trust chain, six-partition SSD layout, Vulkan iGPU + CPU fallback, and pending physical-hardware verification checklist |
| [guides/ai-runtimes.md](guides/ai-runtimes.md) | The bundled open-source AI coding CLIs (five open-source CLIs in v1.0.0 GA, with commercial CLIs installed online) and Vulkan `llama.cpp`: what is installed, what is deliberately not, transitive licence collection, where credentials live, how to run a local model, and how to regenerate the runtime bundle |
| [guides/app-compat.md](guides/app-compat.md) · [zh-TW](guides/zh-TW/app-compat.md) · [ja-JP](guides/ja-JP/app-compat.md) | The app compatibility layer: `compat.d` runners, Bottles, the Windows VM, Waydroid, and what is and is not promised (moved here from the platform repo on 2026-09-29) |
| [guides/platform-sync.md](guides/platform-sync.md) | Bringing the OS layer to one platform release with `scripts/sync-platform.sh`: the four snapshot refreshes, the embedded platform version bump + recipe renames, the fail-closed guards (stale detached lockfile, clobbered dependency version, stale dashboard dist), and what to bake and verify afterwards |

The remaining subdirectories are created when their first document lands:

| Subdir | Holds |
|--------|-------|
| `architecture/` | boot chain, partition layout, update chain, trust chain |
| `guides/` | how-tos: building, flashing, real-hardware install, key management |
| `features/` | feature deep-dives from the user's side |
| `spec/` | open formats: release manifest schema, update payload layout |
| `adr/` · `rfc/` · `todo/` | decisions, proposals, public tracking |

User-facing OS docs, authored in the platform repo and published on the docs site (not linked via GitHub; for current v1.0.0 GA OS hardware and trust-chain facts, prefer the OS-repo guides above):

| Document | Description |
|----------|-------------|
| [OS keyboard shortcuts](https://os.duduclaw.dudustudio.monster/docs/features/51-os-keyboard-shortcuts/) | Global compositor bindings, shell UI, first-run setup, lock screen |
| [Local models](https://os.duduclaw.dudustudio.monster/docs/features/53-local-models/) | Running a model on the box with the bundled `llama-server` |
| [DuDuClaw OS appliance](https://os.duduclaw.dudustudio.monster/docs/features/50-duduclaw-os-appliance/) | Platform-side feature overview (synced with an OS version notice when OS release facts advance ahead of the platform doc) |
| [Desktop edition](https://os.duduclaw.dudustudio.monster/docs/features/52-desktop-edition/) | Platform-side desktop & shadow workspace overview (synced with an OS version notice when OS release facts advance ahead of the platform doc) |
| [Building the mkosi appliance image](https://os.duduclaw.dudustudio.monster/docs/guides/appliance-build/) | Describes the `appliance/` line, which is now frozen here |

## Internal notes (L2, `wiki/`)

| Document | Description |
|----------|-------------|
| [../wiki/impl/meta-duduclaw-bring-up-notes-2026-08.md](../wiki/impl/meta-duduclaw-bring-up-notes-2026-08.md) | Archived layer README from the Y1–Y9 bring-up waves: why three repos / why kas, UKI chain verification, disk strategy, fcitx5 dependency closure, `/data` provisioning. Dated; superseded by the CHANGELOG and the current layer README |
| [../wiki/impl/gcp-builder-2026-10.md](../wiki/impl/gcp-builder-2026-10.md) | GCP Linux builder (n2-standard-16) setup, the v0.3.0 and v0.4.0 bakes on it (timelines, peaks, pitfalls), signing kept on the maintainer's Mac via `package --no-sign` / `sign`, cost estimate, teardown |
| [../wiki/eval/real-hw-acceptance-checklist-y6-3-2026-08-26.md](../wiki/eval/real-hw-acceptance-checklist-y6-3-2026-08-26.md) | Real-hardware acceptance checklist written for the Y6 burn package (N305 / 8845HS). Its premises predate v0.1.0 |
| [../wiki/reports/bring-up-evidence/](../wiki/reports/bring-up-evidence/README.md) | QEMU boot and bitbake transcripts behind the bring-up "verified" claims |
| [../wiki/reports/rootless-verification/2026-10-15.md](../wiki/reports/rootless-verification/2026-10-15.md) | First real bake + QEMU run of the rootless gateway (GCP builder, HEAD af2fc2d): V1–V25 and extra checks, the six release-blocking failures F1–F6 with their bisection, raw guest output, and the re-verify round on 5d332c8 (35 of 36 checks passed) that cleared v0.4.0 |
| [../wiki/eval/desktop-iso-qemu-walkthrough-2026-09-05.md](../wiki/eval/desktop-iso-qemu-walkthrough-2026-09-05.md) | Desktop-edition installer ISO walked end to end under QEMU on a Mac host (installer → first boot → lock screen); PASS table, defects found, demo video provenance |
| [../wiki/eval/ai-runtimes-qemu-walkthrough-2026-09-06.md](../wiki/eval/ai-runtimes-qemu-walkthrough-2026-09-06.md) | AI-runtime bundle / local model / fine-tuning round walked under QEMU: bundled CLI versions, OOBE provider list + risk notice + real `claude setup-token` URL, `runtime.detect`, GGUF download → llama-server, dry-run fine-tune job, defects found and fixed (/lib64 loader, `linux-container`, `openai_compat` wire name) |
| [../wiki/eval/rootless-verification-2026-10.md](../wiki/eval/rootless-verification-2026-10.md) | Checklist for the rootless gateway + rootless Podman change (run on 2026-10-15; results in the rootless-verification report above): the design's V1–V25 mapped to guest commands for the first GCP QEMU bake, preconditions (platform snapshot with P1–P12, sysd `--require-main-pid-of`), and extra checks the OS implementation added (kernel config, loopback guard, relocation, factory-reset fail-safe) |
| [../wiki/eval/fix14-launcher-footer-qemu-2026-09-08.md](../wiki/eval/fix14-launcher-footer-qemu-2026-09-08.md) | fix14 → v1.63.0 platform sync: shell snapshot (Launcher footer「⌘K 隨時喚起」), then all four platform snapshots + `duduclaw-platform-version.inc` moved to v1.63.0, baked and verified under QEMU (os-release, `duduclaw --version`, A/B UKI `duduclaw-os_1.63.0-y1-bringup.efi`); the bake log — stale detached Cargo.lock and a dependency-clobbering bump in the platform's release.sh, cargo ignoring PARALLEL_MAKE (OOM), 89 GB build-volume exhaustion — and what each taught |

---

## Directory structure

```
docs/                        # L1 PUBLIC — typed product & developer docs
├── README.md                # This index
├── feature-map.md           # Workflow Standard v2 feature map (website & docs-site)
├── architecture/            # (created with its first document)
├── guides/
├── features/
├── spec/
└── adr/  rfc/  todo/
wiki/                        # L2 INTERNAL — bring-up notes, checklists, evidence
├── impl/
├── eval/
└── reports/<kind>/
commercial/  research/       # L3 CONFIDENTIAL — reserved, gitignored, never committed
```

> **Confidentiality tiers** — `docs/` and the root docs are **Public**.
> `wiki/` is **Internal** (committed, unpolished). Design docs, roadmaps,
> commercial/competitive notes, research, and signing keys are
> **Confidential** and never enter this repo; the OS design docs live in the
> platform maintainers' private tree. Full rule: [`../CLAUDE.md`](../CLAUDE.md).
