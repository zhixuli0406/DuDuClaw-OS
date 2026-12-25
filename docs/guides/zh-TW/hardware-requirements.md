# 硬體需求與韌體指南（DuDuClaw OS）

> **現況：** 目前公開下載之最新發布版為 **`v0.6.0`**（pre-GA，內嵌平台 `v1.88.0`，QEMU OVMF 驗證）；原始碼分支追蹤 **`v1.0.0` GA 候選版**（內嵌平台 `v1.89.0`，`DISTRO_VERSION = 1.89.0`，已完成隔離 `swtpm` 驗收，正進行發版前法務與資安收斂）。以下規格為 `duduclaw-genericx86-64` 的建置目標與規劃門檻，尚非真機相容認證；**Intel N305 與 AMD Ryzen 7 8845HS 實機開機與安裝、dTPM／fTPM 註冊及 iGPU Vulkan 實際卸載與效能仍列於待實體機覆核清單**。

## 硬性條件

| 項目 | 規格 | 說明 |
|---|---|---|
| **CPU 架構** | 支援 **AVX2（`x86-64-v3`）** 的 x86-64 | Intel Haswell（2013）以後、Intel N100／N200／N305、AMD Excavator（2015）以後與 Zen 全系。**不支援 arm64（Apple Silicon、樹莓派、ARM 迷你主機）。** |
| **韌體模式** | 純 **UEFI** | 不支援純 Legacy BIOS／CSM 機器。若 Fast Boot／Ultra Fast Boot 跳過 USB 開機選單，建議先關閉。 |
| **儲存裝置** | **SSD／NVMe**（最低 64 GB，建議 128 GB 以上） | 六分割區 A/B＋dm-verity 佈局同時存放兩槽根檔案系統、verity 雜湊樹與 `/data`；不建議使用機械硬碟。 |
| **記憶體** | 最低 4 GB、建議 8 GB、本機 LLM／Windows VM 建議 16 GB 以上 | 本機推論（`llama.cpp`）與 KVM 虛擬化需要額外記憶體餘裕。 |

## UEFI、Secure Boot 與 TPM2-LUKS 界線（Live ISO 與安裝後目標碟 WIC）

**v1.0.0 GA** 明確區分臨時安裝媒體與安裝後目標磁碟的信任鏈邊界：

1. **Live 安裝器 ISO（`.live-desktop.iso`／`.live.iso`）**：臨時 USB／光碟安裝環境本身以 `loader/entries/boot.conf` 載入**未簽章的 `bzImage`**，**不含 Secure Boot 自動註冊**。使用 USB 開機跑安裝精靈前，請先於韌體**關閉 Secure Boot**。
2. **安裝後目標磁碟（安裝器寫入的內嵌 WIC 或獨立 `.wic.zst`）**：包含 **UEFI Secure Boot PE 簽章的 Slot A／Slot B／救援 UKI**、**SHA-256 dm-verity**（`root-a-verity`／`root-b-verity`）、ESP 內的 **`PK`/`KEK`/`db`** 註冊檔（`secure-boot-enroll force`），以及符合工廠預備條件之 `/data` 的 **TPM2-LUKS** 磁碟加密（LUKS2 解鎖綁定 **PCR 7 + Signed PCR 11**，A/B UKI 共用 PCR 政策公鑰且各槽簽署自身 PCR 11 量測；既有 ext4 `/data` 升級維持原資料格式）。安裝完成切回目標 SSD 首開時，韌體切至 **Setup Mode** 即可自動註冊自簽金鑰；若不註冊自簽金鑰，亦可維持關閉 Secure Boot。
3. **維護模式 SSH（`duduclaw-maint`）**：**僅限桌面版** `duduclaw-image-appliance` 內建（預設關閉，由管理後台為每次維護時段匯入暫存公鑰進入受限選單）；精簡基礎版 `duduclaw-image-ab` 不含該套件。

## 建議規格分級

| 配置 | CPU | 記憶體 | 硬碟 |
|---|---|---|---|
| **最低** | 支援 AVX2 的 x86-64 | 4 GB | 64 GB SSD |
| **建議** | Intel N100／N305 或 AMD Ryzen 5 | 8 GB | 128 GB SSD |
| **舒適（本機 LLM／KVM）** | AMD Ryzen 7 8845HS | 16 GB 以上 | 256 GB 以上 SSD |

## GPU、音訊、網路與實機覆核範圍

- **本機模型推論（`llama.cpp`）**：啟用 **Vulkan（`GGML_VULKAN=ON`）** 支援 Intel ANV 與 AMD RADV，無可用硬體 GPU 時自動退回 x86-64-v3 CPU 後端（已於無 GPU 的 QEMU 環境驗證；實機 iGPU Vulkan 實際卸載與效能列於待實體機覆核清單）。
- **`genericx86-64` 硬體配置**：保留 systemd 網路介面命名（`pni-names`／`99-default.link`）、將 `console=tty0` 置於 `console=ttyS0,115200` 前，並包含 Intel N305 與 AMD Ryzen 7 8845HS 的 HDMI／DP 音訊以及 Intel BE200 Wi-Fi 7 核心模組。
- **待實體機覆核清單**：Intel N305 與 AMD Ryzen 7 8845HS 實機 UEFI／NVMe 安裝與開機、實機 Secure Boot 註冊與 dTPM／fTPM TPM2-LUKS（PCR 7 + Signed PCR 11）解鎖、iGPU Vulkan 卸載與效能、HDMI／DP 音訊、Wi-Fi 7、無螢幕開機、KVM／Windows 虛擬機、雙螢幕 DRM、桌面版維護 SSH（`duduclaw-maint`）及多輪重啟網卡命名穩定性。
