# DuDuClaw OS

<div align="center">

**繁體中文** · [English](README.md)

</div>

DuDuClaw OS 是**嘟嘟數位科技有限公司（Dudu Technology Ltd.）AI Systems & Security 產品線**下，專為 [DuDuClaw](https://github.com/zhixuli0406/DuDuClaw) 打造的 Linux 專用值班機與核心隔離基座。它以 Yocto 建置，把一台 x86-64 主機變成 AI agent 原生常駐的值班機，具備自家 Wayland compositor 與桌面殼、鎖定畫面、首次設定精靈、隨時交辦的 Cmd+K，讓人和 AI 共用同一台機器而不互相干擾：agent 的 GUI 工作預設在影子工作區跑，你一動鍵盤滑鼠，正在你桌面上操作的 agent 立刻讓位。管理後台由 gateway 提供，接不接螢幕都能從區網的瀏覽器操作。

![DuDuClaw OS 桌面：首頁交辦列與 Dock](website/assets/screens/home-dark.png)

<sub>桌面版首頁（v0.2.0 畫面，尚未針對 v1.0.0 GA 重拍，預計以 C1 GA 映像重拍）。</sub>

這個 repo 是 **base-OS 線**：`meta-duduclaw/` Yocto layer（distro 政策、機器定義、`duduclaw-*` binary 的 recipe）加上 `scripts/release-os.sh` 建置／簽章／發布產線。DuDuClaw 平台的 Rust workspace 在另一個 repo，這裡以剪枝過的快照 vendor 進來。

[![Version](https://img.shields.io/badge/latest%20release-0.6.0-blue)](https://github.com/zhixuli0406/DuDuClaw-OS/releases)
[![GA Candidate](https://img.shields.io/badge/v1.0.0%20GA%20candidate-platform%201.89.0-amber)](https://github.com/zhixuli0406/DuDuClaw-OS/releases)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)

> **狀態：目前最新公開下載版為 `v0.6.0`（pre-GA，2026-12-23，內嵌平台 `v1.88.0`）；本原始碼分支追蹤 `v1.0.0` GA 候選版（`VERSION = 1.0.0`，內嵌平台 `v1.89.0`，`DISTRO_VERSION = 1.89.0`）。**
> - **現行公開版 `v0.6.0`（可立即下載，QEMU OVMF 驗證）**：WIC 映像出貨 **UEFI Secure Boot PE 簽章 UKI**、**SHA-256 dm-verity**（六分割區 GPT，唯讀 `dm-0`）、**A/B 原子更新與回滾**、**rootless gateway 與 rootless Podman**、**桌面版專屬維護模式 SSH（`duduclaw-maint`）**，以及**支援 Vulkan 與 CPU 備援的 `llama.cpp`**（`v0.6.0` 尚未啟用 TPM2-LUKS，亦尚未隨附 SPDX SBOM／`WRITTEN-OFFER.txt`）。
> - **`v1.0.0` GA 候選版（已完成隔離 `swtpm` 驗收，正進行發版前法務與資安收斂）**：新增 **TPM2-LUKS `/data` 磁碟加密（PCR 7 + Signed PCR 11）**、**Node Mesh OS 原語**（`duduclaw-spawnd.socket`、受限 gateway cgroup 委派、`0700` `/run/duduclaw/work` tmpfs、Outbound WSS）、GA 版本線 `1.89.0`，並規劃於正式發版隨附映像內 `/usr/share/licenses`、SPDX SBOM 與 `WRITTEN-OFFER.txt`；待正式公開發布後切換下載。
> - **待實體機覆核清單**：**Intel N305／AMD Ryzen 7 8845HS** 實機 UEFI／NVMe 開機與安裝、實體 dTPM／fTPM 註冊與解鎖及 **iGPU Vulkan 卸載與效能**皆尚未於實體硬體驗證。

**`v1.0.0` GA 候選版變更重點（正進行發版前法務與資安收斂）**：內嵌平台同步至 **v1.89.0**（`00aff05cda9a`）並進入 GA 版本線（`VERSION = 1.0.0`、`DISTRO_VERSION = 1.89.0` 移除 `-y1-bringup` 尾碼，保留回滾下限 `1.73.4-y1-bringup`）；**TPM2-LUKS** 對符合工廠預備條件的 `/data` 使用 LUKS2 加密並綁定 **PCR 7 + Signed PCR 11**（已完成隔離 `swtpm` 驗收；A/B UKI 共用 PCR 政策公鑰、各槽簽署自身 PCR 11 量測，既有 ext4 升級維持原資料格式）；**Node Mesh OS 原語**在桌面 appliance 啟用 `duduclaw-spawnd.socket` 與持久化狀態、提供 gateway 受限 cgroup 委派、`0700` `/run/duduclaw/work` tmpfs、Outbound WSS 規則，以及 `duduclaw-sysd` gateway cgroup 精確白名單與 T6 救援 UKI 回滾修正；**v1.0.0 法務合規收斂**將 `duduclaw-shell`／`duduclaw-native-gui` 組合二進位宣告為 `GPL-3.0-or-later`，將映像預打包 AI 工具包精簡為**五套開源 CLI**（`20261225` 工具包並完整收集傳遞相依授權，商業 CLI 改走 Dashboard／CLI 線上安裝），並移除 3.5 GB 離線 Flatpak 倉庫全面改走線上 Flathub；官網與三語文件站對齊方案 B 品牌架構並改採本機自託管 Uncut Sans（OFL-1.1，零 Google Fonts CDN 外連）。已於現行公開版 **v0.6.0** 出貨（QEMU OVMF 驗證）：**維護模式 SSH**（`duduclaw-maint`，UID/GID 4800）**僅限桌面版** `duduclaw-image-appliance`（精簡基礎版 `duduclaw-image-ab` 不含該套件）；**UEFI Secure Boot＋dm-verity** 啟用於目標碟 WIC 映像（Live 安裝器 ISO 本身仍為 `boot.conf` 載入未簽 `bzImage`、不含自動註冊的安裝環境）；**`llama.cpp`** 啟用 Vulkan（Intel ANV／AMD RADV）並於 QEMU 驗證 CPU 備援；generic x86-64 保留 `pni-names`、`console=tty0` 順序，含 N305／8845HS HDMI／DP 音訊與 Intel BE200 Wi-Fi 7 模組。自 v0.4.0 起升級為**單向**（不可退回 `1.73.4-y1-bringup` 以下）；四分割區舊機（v0.4.0／v0.5.0）須重裝進入六分割區 verity 佈局，六分割區 v0.6.0 為後續 v1.0.0 GA 的 A/B 升級基線。完整清單見 [CHANGELOG](CHANGELOG.md)。

維護模式 SSH 設定細節請見[公鑰登錄與登入說明](SECURITY.md#maintenance-ssh)。

## 目錄

- [為什麼需要 DuDuClaw OS？](#why)
- [映像裡有什麼](#whats-inside)
- [桌面環境](#desktop)
- [信任鏈](#trust)
- [快速開始：下載、驗簽、燒錄](#quickstart)
- [從原始碼建置](#build)
- [Repo 結構](#layout)
- [文件](#docs)
- [授權](#license)

<a id="why"></a>

## 為什麼需要 DuDuClaw OS？

自己裝一套 Linux 再裝 `duduclaw` 當然可以。但要放在櫃台後面當值班機、或交給沒有工程師的客戶，更新、回滾、防竄改、首次設定就全得自己處理。DuDuClaw OS 把這些做進映像：

| 需求 | 自己裝 Linux + duduclaw | DuDuClaw OS |
|---|---|---|
| 首次設定 | SSH 進去手動改設定 | 首次開機自動 provision，後台直接出現在區網 |
| 系統更新 | 套件管理器，失敗要自己救 | A/B 雙槽原子更新，開機失敗自動回滾 |
| 防竄改 | 自行設定 | 唯讀 root＋dm-verity SHA-256 逐塊驗證（WIC 映像已啟用，QEMU OVMF 驗證以唯讀 `dm-0` 掛載） |
| 開機信任 | 多半直接關掉 Secure Boot | 自簽 UEFI Secure Boot（`PK`/`KEK`/`db`）、每槽 PE 簽章 UKI、WIC 首次開機自動 enroll（Live 安裝器 ISO 本身仍為未簽 `bzImage`、無自動註冊） |
| 磁碟金鑰 | 手動 LUKS | TPM2-LUKS `/data` 磁碟加密，解鎖綁定 PCR 7 + Signed PCR 11（`v1.0.0` GA 候選已完成隔離 `swtpm` 驗收；現行公開版 `v0.6.0` 尚未啟用；既有 ext4 升級保留原格式；實機 dTPM／fTPM 待覆核） |
| 桌面與應用 | 逐一安裝 | 自家 compositor/shell、線上 Flathub 整合（`v1.0.0` GA 透過 Launcher 依需求安裝 Chromium／LibreOffice／Steam）、注音輸入法 |
| 人與 AI 共用一台機器 | 各開各的視窗，互不知情 | 桌面殼內建交辦列（Cmd+K）；agent 的 GUI 工作預設在影子工作區跑，不碰你的視窗與游標；你一動鍵盤滑鼠，正在你桌面上操作的 agent 立刻凍結 |
| AI 工具鏈 | 一家一家 `npm install -g`，換機重來 | `v1.0.0` GA 預打包五套開源 CLI（`codex`／`qwen`／`kimi`／`opencode`／`vibe`），商業 CLI（`claude`／`copilot`／`grok`／`cursor`／`kiro-cli`）透過 Dashboard／CLI 線上安裝，憑證存在 `/data`，更新不會被洗掉 |
| 離線推理 | 自己編 llama.cpp、自己寫 service | 內建啟用 Vulkan（Intel ANV／AMD RADV）並具 x86-64-v3 CPU 備援的 llama.cpp `llama-server`；模型從後台一鍵下載到 `/data/duduclaw/models`，斷網也能交辦 |

<a id="whats-inside"></a>

## 映像裡有什麼

- **Yocto Project 6.0 "wrynose"**（LTS），預設 kernel Linux 6.18。
- 兩種 machine：`duduclaw-qemux86-64`（QEMU 測試目標）與 `duduclaw-genericx86-64`（真實 x86-64 硬體，x86-64-v3 tune）。
- 三組出貨產物（目前 GitHub Releases 最新公開下載為 **v0.6.0**；每份出貨檔均低於 2 GiB，映像與 OTA 檔案附獨立 `.sha256` 與 `.minisig`，`.manifest.json` 附 `.minisig` 且其雜湊收錄於已簽章之總表 `SHA256SUMS`／`SHA256SUMS.minisig`）：

| 產物 | 內容 | 用途 |
|---|---|---|
| `duduclaw-os-<machine>-v<ver>.wic.zst` | **桌面版** `duduclaw-image-appliance`：現行公開版 **v0.6.0** 具備六分割區 A/B＋UEFI Secure Boot PE 簽章 UKI＋dm-verity＋桌面殼＋注音 IME＋app 相容層＋Vulkan `llama.cpp`＋唯讀 root＋防火牆＋桌面版專屬維護 SSH（`duduclaw-maint`）；**v1.0.0 GA** 新增 **TPM2-LUKS（PCR 7 + Signed PCR 11）**、**Node Mesh OS 原語**、五套開源 AI CLI（商業 CLI 改走線上安裝）與線上 Flathub 安裝 | 整碟燒錄（`qemux86-64` 與 `genericx86-64`） |
| `duduclaw-os-<machine>-v<ver>.live-desktop.iso` | `duduclaw-image-live-desktop`：未簽 squashfs Live 安裝環境（`boot.conf` 載入未簽 `bzImage`，不含自動註冊），將已簽章之**桌面版**內嵌 WIC（`duduclaw-image-appliance`）寫入目標 SSD | 燒成 USB 開機安裝（`qemux86-64` 與 `genericx86-64`） |
| `duduclaw-os-duduclaw-genericx86-64-v<ver>.live.iso` 與 `.live.wic.zst` | **基礎版（精簡 Live）** `duduclaw-image-live`／`duduclaw-image-ab`：現行公開版 **v0.6.0** 寫入目標碟的 WIC 具備六分割區 A/B＋UEFI Secure Boot PE 簽章 UKI＋dm-verity（**TPM2-LUKS PCR 7 + Signed PCR 11** 已合入 `main` 並通過隔離 `swtpm` 驗收，將於 **v1.0.0 GA** 正式發版提供），含桌面殼、gateway 與預設拒絕防火牆（SSH 預設關閉），不含應用層、app 相容層、AI CLI、`llama.cpp` 與桌面版專屬 `duduclaw-maint` | USB 安裝器 ISO（未簽 Live 環境）或整碟 WIC（`genericx86-64`） |

<a id="desktop"></a>

## 桌面環境

每一種 DuDuClaw OS 映像開機都直接進自家桌面，全部用鍵盤就能操作（桌面版多了應用層與出貨硬化，見上表）：

- **自家 compositor 與殼**：`duduclaw-comp`（Wayland compositor）＋`duduclaw-shell`（桌面殼），有首頁、視窗切換、鎖定畫面與控制中心；Cmd+K 在任何 app 上叫出交辦列，把工作直接丟給 AI 員工。快捷鍵總表見文件站的 [OS 快捷鍵](https://os.duduclaw.dudustudio.monster/docs/features/51-os-keyboard-shortcuts/)。
- **首次設定精靈**：語言、帳號、主題、Wi-Fi 在第一次開機的圖形精靈裡完成；安裝器 ISO 同樣是圖形精靈（選碟、確認、寫入進度、重開）。
- **輸入與音訊**：fcitx5 注音輸入法、PipeWire／WirePlumber 音訊、XWayland 跑 X11 程式。
- **人機共用，不影響日常使用**：agent 有自己的輸入 seat；GUI 任務預設在 headless 影子工作區執行（可開子母畫面旁觀），不碰你的視窗、焦點與游標；人輸入永遠優先，compositor 層強制凍結正在你桌面上操作的 agent（QEMU 實測 3–4 ms）；Super+Enter 交還、Super+Esc 急停；共駕能力預設關閉、後果性動作先審批、登入與付款一律交人。完整說明見文件站的 [桌面版](https://os.duduclaw.dudustudio.monster/docs/features/52-desktop-edition/)。
- **AI 工具鏈內建**（桌面版，`v1.0.0` GA）：五套開源 coding CLI 打包在 `/opt/duduclaw/runtimes`（工具包標記 `20261225`，完整上游與傳遞相依授權存於 `/opt/duduclaw/runtimes/LICENSES/`），`/usr/bin` 提供五個 symlink（`codex`、`qwen`、`kimi`、`opencode`、`vibe`）；商業專有 CLI（`claude`、`copilot`、`grok`、`cursor-agent`、`kiro-cli`）不隨映像預打包亦不留 `/usr/bin` stub，改由使用者依各廠商條款透過 Dashboard／CLI 線上安裝至 `/data/duduclaw`；憑證統一寫在 `/data/duduclaw`（0700），系統更新不會清掉。本機推理由啟用 Vulkan（Intel ANV／AMD RADV，並具已驗證之 x86-64-v3 CPU 備援）的 llama.cpp `llama-server` 負責，權重不進映像、由後台下載到 `/data/duduclaw/models`。完整清單與重新產生方式見 [AI runtimes 指南](docs/guides/ai-runtimes.md)。
- **應用程式**（桌面版，`v1.0.0` GA）：映像預先配置 `/data/flatpak` 與線上 Flathub 遠端（`flathub`），Chromium、LibreOffice、Steam 等應用程式由 Launcher 依需求線上安裝（不預打包離線 Flatpak 倉庫）。app 相容層以 `compat.d` 宣告：Bottles 跑 Windows 桌面程式、KVM 虛擬機＋RDP 跑完整 Windows、Waydroid 跑 Android（不含 GApps，需自行設定）；macOS 程式不做本機執行。範圍與明確不承諾的項目見 [app 相容層指南](docs/guides/app-compat.md)（文件站：<https://os.duduclaw.dudustudio.monster/docs/os/guides/app-compat/>）。

安裝器 ISO（`installer` 變體）寫進磁碟的基礎版 `duduclaw-image-ab` 有同一個桌面殼與 gateway，只是沒有應用層；管理後台由 gateway 提供，有沒有接螢幕都能從區網瀏覽器操作。沒接螢幕時桌面本身的行為（會不會自動退回純無頭）還沒在真機上定義，屬 bring-up 待辦。

<a id="trust"></a>

## 信任鏈

現行公開版 **v0.6.0** 映像以 `kas/release-linux-builder.yml:kas/sb-signing.yml` 建置（UEFI Secure Boot＋dm-verity）；`main` 分支的 **v1.0.0 GA** 候選版進一步疊加 `kas/tpm-luks.yml`（TPM2-LUKS `/data` 加密，已通過隔離 `swtpm` 驗收，將於 v1.0.0 GA 正式發版提供）：

- **UEFI Secure Boot＋dm-verity**（`kas/sb-signing.yml`，**現行公開版 v0.6.0 WIC 映像已啟用**）：ESP 內附自簽 `PK`/`KEK`/`db` 註冊檔、每槽 PE 簽章 UKI 與已簽救援 UKI，以及含 SHA-256 dm-verity（`root-a-verity`／`root-b-verity`）的六分割區 GPT。*（邊界說明：Live 安裝器 ISO 本身以 `boot.conf` 載入未簽 `bzImage`、不含自動註冊；簽章與 verity 信任鏈套用於安裝後寫入目標碟的內嵌 WIC 及獨立 `.wic.zst` 映像。）*
- **TPM2-LUKS `/data` 磁碟加密**（`kas/tpm-luks.yml`，**已合入 `main` 並通過隔離 `swtpm` 驗收，將於 v1.0.0 GA 正式發版提供**）：符合工廠預備條件的 `/data` 使用 LUKS2，解鎖綁定 **PCR 7 + Signed PCR 11**；A/B UKI 共用 PCR 政策公鑰，各槽簽署自己的 PCR 11 量測，既有 ext4 `/data` 升級維持原資料格式。現行公開版 `v0.6.0` 尚未啟用；Intel N305／AMD Ryzen 7 8845HS 實機 dTPM／fTPM 驗收列於待實體機覆核清單。
- **A/B 原子更新＋rootless 權限模型＋桌面版專屬維護 SSH（＋v1.0.0 GA 納入 Node Mesh OS 原語）**：六分割區 A/B 更新由 `duduclaw-sysd` 驗證簽章，回滾下限 `1.73.4-y1-bringup`（v0.4.0 起單向升級），gateway 以非特權 `duduclaw`（uid 1000）搭配 rootless Podman 執行；兩版皆具備預設拒絕防火牆且 SSH 預設關閉；桌面版（`duduclaw-image-appliance`）專屬維護模式受限 SSH（`duduclaw-maint`，精簡基礎版 `duduclaw-image-ab` 不含該套件）。Node Mesh OS 原語（桌面版 `duduclaw-spawnd.socket`、受限 gateway cgroup 委派、`0700` `/run/duduclaw/work` tmpfs、Outbound WSS 規則，以及 `duduclaw-sysd` gateway cgroup 精確白名單與 T6 救援 UKI 回滾修正）已合入 `main` 並通過隔離 `swtpm` 驗收，將於 **v1.0.0 GA** 正式發版提供。
- **發布產物簽章**（**已啟用**）：每份映像與 OTA 檔案皆附獨立 `.sha256` 與 minisign `.minisig`，`.manifest.json` 附 `.minisig` 且其雜湊統一收錄於已簽章之 `SHA256SUMS`（`SHA256SUMS.minisig`）；公鑰釘在 `scripts/release-os.sh`，上傳前 fail-closed 重驗。漏洞回報方式見 [SECURITY.md](SECURITY.md)。

- **預設外連端點揭露**：DuDuClaw OS 預設外連端點包含 **GitHub Releases**（映像與 A/B 更新）、**Flathub 線上安裝**（依需求安裝 Flatpak 應用程式），以及**商業授權模式下之控制平面**；**開源模式不強制外連**（斷網與本機 `llama.cpp` 推論均可獨立運作；雲端 AI CLI 僅於使用者自行設定並呼叫時連線至對應廠商 API）。

`scripts/release-os.sh` 支援以 `DUDUCLAW_OS_KAS_OVERLAY` 依序冒號串接多個 overlay（例如 `meta-duduclaw/kas/release-linux-builder.yml:meta-duduclaw/kas/sb-signing.yml:meta-duduclaw/kas/tpm-luks.yml`）；記憶體受限的本機建置仍預設 `kas/serial1.yml`。

<a id="quickstart"></a>

## 快速開始：下載、驗簽、燒錄

從 [GitHub Releases](https://github.com/zhixuli0406/DuDuClaw-OS/releases) 下載想要的產物與同名 `.sha256`、`.minisig`（或 `SHA256SUMS`＋`SHA256SUMS.minisig`），先驗簽再燒：

```bash
minisign -V -P RWQyI00ugZ/+WVisQ2ZnKeTqFs8Ze8h2X11FO9Z8le0YubFMXYTwQD7n -m SHA256SUMS
shasum -a 256 -c SHA256SUMS
# 或驗證單一檔案：
minisign -V -P RWQyI00ugZ/+WVisQ2ZnKeTqFs8Ze8h2X11FO9Z8le0YubFMXYTwQD7n -m <檔案>
shasum -a 256 -c <檔案>.sha256
```

**安裝器 ISO：`.live-desktop.iso`＝桌面版；`.live.iso`＝基礎版（桌面殼＋gateway，無應用層）**

```bash
dd if=<iso> of=/dev/<usb> bs=4M conv=fsync    # 或用 balenaEtcher
```

目標機用 UEFI 開機。**請區分 Live 安裝器 ISO 與寫入目標碟後的 WIC 系統**：Live 安裝器 ISO 本身以 `loader/entries/boot.conf` 載入未簽 `bzImage`、不含 Secure Boot 自動註冊，從 USB 開機執行安裝精靈時請先於韌體關閉 Secure Boot。**現行公開版 `v0.6.0`** 由安裝器寫入目標 SSD 的**內嵌 WIC**（與獨立 `.wic.zst` 逐位元組相同）具備 **UEFI Secure Boot PE 簽章 UKI**、**SHA-256 dm-verity** 與 ESP `PK`/`KEK`/`db` 註冊檔（`secure-boot-enroll force`），安裝完成切回目標 SSD 首開時，韌體切至 **Setup Mode** 即可自動註冊金鑰（若不註冊自簽金鑰，亦可維持關閉 Secure Boot）。**TPM2-LUKS（PCR 7 + Signed PCR 11）** 與 **Node Mesh OS 原語**已合入 `main` 並通過隔離 `swtpm` 驗收，將於 **v1.0.0 GA** 正式發版提供。從 USB 開機進圖形安裝精靈，選目標 SSD 安裝；重開機後現行 `v0.6.0` 即為六分割區 A/B UKI + dm-verity + systemd-boot 系統（待 v1.0.0 GA 發版後可經 A/B 升級），用同一區網的瀏覽器開後台。

**整碟映像（`.wic.zst`＝桌面版；`.live.wic.zst`＝基礎版）**

```bash
zstd -d --long=27 <wic.zst>
dd if=<wic> of=/dev/<目標磁碟> bs=4M conv=fsync    # 或 bmaptool copy
```

> **驗證範圍與待實體機覆核清單。**
> - **現行公開版 `v0.6.0`（QEMU OVMF 驗證）**：`duduclaw-qemux86-64` 已於 QEMU OVMF 啟用 Secure Boot＋dm-verity 開機至登入提示（根檔案系統唯讀 `dm-0`）、無 GPU 下驗證 `llama-server` CPU 推論，三組產物通過靜態信任鏈及 Live ISO 內嵌 WIC 逐位元組核對。
> - **`v1.0.0` GA 候選版（隔離 `swtpm` 驗證，正進行法務與資安收斂）**：TPM2-LUKS `/data` 加密（PCR 7 + Signed PCR 11）與 Node Mesh OS 原語已完成隔離 `swtpm` 驗收；待法務與資安收斂（含隨附 `/usr/share/licenses`、SPDX SBOM 與 `WRITTEN-OFFER.txt`）並正式發版後切換下載。
> - **待實體機覆核清單**：**Intel N305** 與 **AMD Ryzen 7 8845HS** 實機 UEFI／NVMe 開機與安裝、實機 dTPM／fTPM TPM2-LUKS 註冊與解鎖（PCR 7 + Signed PCR 11）、**iGPU Vulkan 卸載與效能**（Intel ANV／AMD RADV）、HDMI／DP 音訊、Intel BE200 Wi-Fi 7、無螢幕開機、KVM／Windows 虛擬機、雙螢幕 DRM 及多輪重啟網卡命名穩定性。
>
> **升級界線。** 自 v0.4.0 起升級為**單向**（裝置不可退回 `1.73.4-y1-bringup` 以下 gateway 以 root 執行的映像）。此外 v0.6.0 起採用含 verity 的**六分割區 GPT 佈局**，四分割區舊機（v0.4.0／v0.5.0）須以安裝器重新安裝；六分割區 v0.6.0 為 v1.0.0 GA 的 A/B 升級基線，既有 ext4 `/data` 升級維持原資料格式。

<a id="build"></a>

## 從原始碼建置

前置需求：

- Docker。Yocto 建置在 `duduclaw-yocto-builder` 容器裡跑（macOS 沒有原生 bitbake）。
- 平台 repo 的 sibling checkout。只有要重整 vendored 快照時才需要（整套對齊用 `scripts/sync-platform.sh <平台版本>`，見 `docs/guides/platform-sync.md`；單一 recipe 用 `meta-duduclaw/recipes-duduclaw/duduclaw-cli/refresh-src.sh`，路徑可用 `DUDUCLAW_CLI_SRC_ROOT` 覆寫）。`duduclaw-comp`／`duduclaw-shell` 的快照來源是本 repo 的 `crates/`，不需要平台 checkout。
- `minisign` 與 `gh`，簽章與發布用。

```bash
./scripts/release-os.sh audit      # 顯示 OS 版本與內嵌平台版本
./scripts/release-os.sh build      # 在已啟動的 builder 容器內 kas build
./scripts/release-os.sh smoke      # 無頭 QEMU 開機到 login prompt
./scripts/release-os.sh package    # smoke 閘門 + 壓縮 + sha256 + minisign
./scripts/release-os.sh sign       # 簽 builder 上以 package --no-sign 產出、複製回來的檔案
./scripts/release-os.sh publish    # 上傳到 GitHub Release
```

遠端 builder（例如 GCP）不放簽章金鑰：在 builder 上跑 `package --no-sign`，把 `artifacts/os/v<版本>/<機型>/` 複製回持有金鑰的機器，再跑 `sign` 與 `publish`。大記憶體的 Linux builder 可以用 `DUDUCLAW_OS_KAS_OVERLAY=meta-duduclaw/kas/release-linux-builder.yml` 取代預設的 `serial1.yml`（同樣關掉 SPDX，但不做 `-j1`），`build`／`smoke`／`package` 要帶同一個值。

smoke 判斷「到了登入畫面」與「QEMU／kas 已經放棄」用的 log 樣式有自己的測試：`scripts/tests/smoke-patterns.sh`（不需要 Docker 或 QEMU，對 `scripts/tests/fixtures/smoke/` 的範例逐行比對）。

每個子命令的 `v<version>` 都可省略，預設讀 `VERSION` 檔（OS 自己的版號，與內嵌平台版號無關）。不帶參數執行可看完整說明。builder 容器怎麼起、磁碟與快取怎麼掛、各 image 的用途，見 [`meta-duduclaw/README.md`](meta-duduclaw/README.md)。

<a id="layout"></a>

## Repo 結構

| 路徑 | 內容 |
|---|---|
| `meta-duduclaw/` | Yocto layer（distro、machine、image、`duduclaw-*` recipe、kas 設定） |
| `crates/` | OS 自有的 Rust crate：`duduclaw-comp`（smithay compositor）、`duduclaw-shell`（gpui 殼）、`duduclaw-native-gui`（shell 的 path 依賴）。2026-09-29 自平台 repo 搬入（它們本來就是平台 workspace `exclude` 的獨立 crate），各自 detached `Cargo.lock`，recipe 以 `refresh-src.sh` 從這裡快照 |
| `scripts/release-os.sh` | `build → smoke → package → publish` 產線 |
| `VERSION` | OS 的獨立 release 版號 |
| `docs/` | 公開文件，依類型分子目錄，索引在 `docs/README.md` |
| `wiki/` | 內部 bring-up 筆記、驗收清單、證據 log |
| `appliance/` | 早期 Debian/mkosi 值班機線，**已凍結**，只作參考與過渡產物；產品不從這裡建 |

<a id="docs"></a>

## 文件

- 官網與文件站：<https://os.duduclaw.dudustudio.monster>（首頁與下載頁；文件站在同網域的 `/docs/`，彙整本 repo 與平台 repo 的公開文件，zh-TW／en／ja 三語系，站內不連 GitHub）。GitHub 上只留 repo、Releases、Issues 與 LICENSE。
- [`docs/README.md`](docs/README.md)：本 repo 的文件索引（公開文件、元件參考、內部筆記、分級規則）。
- [`meta-duduclaw/README.md`](meta-duduclaw/README.md)：layer 參考，含 layout、各 image 用途、builder 容器與 `kas build`。
- [`CHANGELOG.md`](CHANGELOG.md)：版本紀錄，依 Keep a Changelog。
- [`CONTRIBUTING.md`](CONTRIBUTING.md)、[`SECURITY.md`](SECURITY.md)：貢獻方式與漏洞回報。
- 本 repo 的 OS 指南：[硬體需求與相容性](docs/guides/zh-TW/hardware-requirements.md)、[AI runtimes 指南](docs/guides/ai-runtimes.md)、[app 相容層指南](docs/guides/zh-TW/app-compat.md)、[平台版本同步](docs/guides/platform-sync.md)、[官網與文件站功能地圖](docs/feature-map.md)。平台 repo 撰寫並發佈在文件站的功能頁：[OS 快捷鍵](https://os.duduclaw.dudustudio.monster/docs/features/51-os-keyboard-shortcuts/)、[本機模型](https://os.duduclaw.dudustudio.monster/docs/features/53-local-models/)。

<a id="license"></a>

## 授權

**DuDuClaw-OS 建置層（`meta-duduclaw`）與自研元件**採 **Apache License 2.0** 授權（見 [LICENSE](LICENSE)），與 DuDuClaw 平台相同。

編譯後之 **`duduclaw-shell`／`duduclaw-native-gui` 桌面殼二進位**因透過 `gpui` 靜態連結 GPL-3.0-or-later crates（`ztracing`、`zlog`、`ztracing_macro`），故依 **GNU General Public License v3.0 or later（`GPL-3.0-or-later`）** 散布（詳見 [NOTICE](NOTICE) 與 [WRITTEN-OFFER.txt](WRITTEN-OFFER.txt)）。

**完整可開機映像**內含 **Linux 核心、systemd、BusyBox** 等第三方開源套件，分別適用各自之 **GPL／LGPL／MIT／BSD／OFL** 授權。現行公開版 `v0.6.0` 尚未隨附合規套件，規劃於 **v1.0.0 GA 正式發版**時隨附映像內 `/usr/share/licenses`、**SPDX SBOM**、**`NOTICE`** 與 **`WRITTEN-OFFER.txt`**。（官網與文件站之 Uncut Sans 字型採本機自託管 SIL OFL-1.1，附獨立 `UncutSans-LICENSE.txt` 且零 Google Fonts CDN 外連。）
