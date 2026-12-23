# Hardware Requirements and Firmware Guide (DuDuClaw OS v0.6.0)

> **Status: pre-GA preview (`v0.6.0`, embedding platform `v1.88.0`).** The specifications below describe the build targets and planned hardware floor for `duduclaw-genericx86-64`. Runtime boot verification so far covers `duduclaw-qemux86-64` under QEMU OVMF; real x86-64 hardware acceptance (Intel N305 and AMD Ryzen 7 8845HS) is tracked for **v1.0.0 GA**.

## Hard requirements

| Requirement | Specification | Notes |
|---|---|---|
| **CPU architecture** | x86-64 with **AVX2 (`x86-64-v3`)** | Intel Haswell (2013)+, Intel N100/N200/N305, AMD Excavator (2015)+ and all Zen generations. **arm64 (Apple Silicon, Raspberry Pi, ARM mini-PCs) is not supported.** |
| **Firmware** | Pure **UEFI** | Legacy BIOS / CSM-only machines are not supported. Disable Fast Boot / Ultra Fast Boot if it skips the USB boot menu. |
| **Storage** | **SSD / NVMe** (64 GB minimum, 128 GB+ recommended) | Six-partition A/B + dm-verity layout holds two OS root slots plus verity hash trees and `/data`. Mechanical HDDs are not recommended. |
| **Memory** | 4 GB minimum, 8 GB recommended, 16 GB+ for local LLMs / Windows VM | Local inference (`llama.cpp`) and KVM virtualization require additional RAM headroom. |

## UEFI and Secure Boot boundary (Live ISO vs installed WIC)

Starting in **v0.6.0**, the trust chain differs between the temporary installer medium and the installed target disk:

1. **Live installer ISO (`.live-desktop.iso` / `.live.iso`)**: the disposable USB/optical live environment boots an **unsigned `bzImage`** via `loader/entries/boot.conf` with no Secure Boot auto-enrollment. **Disable Secure Boot in firmware** before booting from the USB installer.
2. **Installed target disk (embedded WIC written by the installer, or standalone `.wic.zst`)**: carries **PE-signed slot A/B/rescue UKIs**, **SHA-256 dm-verity** (`root-a-verity` / `root-b-verity`), and ESP **`PK`/`KEK`/`db`** enrollment payloads (`secure-boot-enroll force`). On first boot from the target SSD, firmware placed in **Setup Mode** enrolls the self-signed DuDuClaw keys automatically; if you prefer not to enroll custom keys, keep Secure Boot disabled.
3. **TPM2 + LUKS disk encryption**: not yet enabled in v0.6.0; non-bricking TPM2-LUKS encryption and real-hardware dTPM/fTPM acceptance are targeted for **v1.0.0 GA**.

## Recommended tiers and target hardware

| Tier | CPU | RAM | SSD |
|---|---|---|---|
| **Minimum** | x86-64 with AVX2 | 4 GB | 64 GB SSD |
| **Recommended** | Intel N100 / N305 or AMD Ryzen 5 | 8 GB | 128 GB SSD |
| **Comfortable (local LLM / KVM)** | AMD Ryzen 7 8845HS | 16 GB+ | 256 GB+ SSD |

## GPU, audio, networking, and real-hardware acceptance scope

- **Local model inference (`llama.cpp`)**: v0.6.0 builds with **Vulkan (`GGML_VULKAN=ON`)** supporting Intel ANV and AMD RADV, with automatic fallback to the x86-64-v3 CPU backend when no hardware GPU is present (CPU fallback verified under QEMU).
- **Generic x86-64 hardware support in v0.6.0**: preserves systemd predictable network interface naming (`pni-names` / `99-default.link`), prioritizes `console=tty0` before `console=ttyS0,115200`, and adds HDMI/DP audio for Intel N305 and AMD Ryzen 7 8845HS plus Intel BE200 Wi-Fi 7 kernel modules.
- **Pending real-hardware acceptance (v1.0.0 GA)**: physical UEFI/NVMe install and boot on Intel N305 and AMD Ryzen 7 8845HS, hardware Secure Boot enrollment, Vulkan iGPU offload and performance, HDMI/DP audio, Wi-Fi 7, headless boot, KVM / Windows VM, desktop-only maintenance SSH (`duduclaw-maint`), and multi-reboot NIC stability.
