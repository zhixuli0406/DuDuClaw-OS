# DuDuClaw OS 官網與文件站功能地圖（Workflow Standard v2）

> 對應狀態：現行公開下載版為 **v0.6.0**（pre-GA，內嵌平台 **v1.88.0**，QEMU OVMF 驗證）；原始碼分支追蹤 **v1.0.0 GA 候選版**（內嵌平台 **v1.89.0**、TPM2-LUKS PCR 7 + Signed PCR 11、Node Mesh，已完成隔離 `swtpm` 驗收、正進行發版前法務與資安收斂），基座為 Yocto Project 6.0 "wrynose" / Linux 6.18。
> 用途：集中記錄 `website/` 與 `docs-site/` 的核心頁面、路由、三語語系 fallback 規則、方案 B 品牌邊界、可重用本機驗證指令（含 fail-closed 檢查）與預期截圖清單，減少後續驗證反覆摸索 UI 與路由的成本。

---

## 1. 語言與網域結構

- **正式網域**：`https://os.duduclaw.dudustudio.monster`（Cloud Run `duduclaw-os-site` / nginx 靜態服務 `_site/`；GitHub Pages 為備援發布路徑）。
- **組裝結構**：`scripts/build-site.sh` 將 `website/` 複製至 `_site/`，將 `docs-site/dist/` 複製至 `_site/docs/`。
- **`website/` 語系**：繁體中文單語（`zh-Hant-TW`，`hreflang="zh-TW"` 與 `x-default`）。
- **`docs-site/` 語系（實際三語設定與 fallback 規則）**：
  - `zh-TW`（root 預設語系）：`/docs/`
  - `en`（English）：`/docs/en/`
  - `ja`（日本語）：`/docs/ja/`
  - **三語 fallback 規則（`docs-site/scripts/sync-docs.mjs` ＋ Starlight 內建機制）**：
    1. **`zh-TW`（root）**：優先讀取 `<dir>/zh-TW/<file>.md` 或 `README.zh-TW.md`；若該頁僅有英文原文而無 `zh-TW` 對應檔，`sync-docs.mjs` 會直接發佈英文原文於 `/docs/<slug>/`，並於頂部插入 `EN_ONLY_NOTICE`（「此頁尚無中文版，以下為英文原文。」）確保主側邊欄無缺頁。
    2. **`en`（`/docs/en/`）**：讀取英文原始檔（`README.md`、`<dir>/<file>.md`）；若 OS 文件僅有中文／單一 root 頁（如 `changelog`、`security`、`feature-map`、`platform-sync`、`ai-runtimes`），則由 Starlight 自動 fallback 至 root（`zh-TW`）內容並顯示未翻譯提示。
    3. **`ja`（`/docs/ja/`）**：讀取 `<dir>/ja-JP/<file>.md`（OS repo 涵蓋 `hardware-requirements`、`app-compat`，加上平台 repo 的 `ja-JP/` 文件）；其餘未翻譯頁面由 Starlight 自動 fallback 至 root（`zh-TW`）並顯示未翻譯提示。
  - **誠實註記**：目前 `docs-site/astro.config.mjs` 設定之三語為 `zh-TW` / `en` / `ja`，**尚未啟用 `zh-CN`（簡體中文）語系路由**。

---

## 2. `website/` 核心頁面與路由清單

| 頁面／資產 | 原始檔 | 路由 | 核心區塊／用途 |
|---|---|---|---|
| 官方首頁 | `website/index.html` | `/`（`/index.html`） | Hero、Release Band、`#status`（v1.0.0 GA 信任鏈與實機覆核範圍）、`#tools`（五套開源 AI CLI 與商業 CLI 線上安裝）、`#desktop`（六分頁截圖圖集）、`#shadow`（影子工作區示意）、`#layers`（六項核心能力含 Node Mesh）、`#editions`（桌面版／基礎版）、`#hardware`（AVX2／UEFI／SSD）、`#start`（四步驟）、`#trust`（出貨信任鏈＋待實體機覆核清單＋minisign 公鑰）、`#faq`（含原廠研發與經銷商邊界）、`#docs`、CTA、方案 B 頁尾 |
| 下載頁 | `website/download.html` | `/download.html` | Release Band、下載前須知（Live ISO 未簽 vs WIC 信任鏈、桌面版專屬 `duduclaw-maint`）、`#choose`、`#assets`（三維篩選器＋六個主要映像卡＋`.qr-card` QR 碼）、`#verify`（minisign 公鑰與 SHA-256 指令）、`#flash`（`dd`／`zstd -d --long=27`）、`#hardware`、`#rollback`（v0.6.0 舊版與單向升級界線）、方案 B 頁尾 |
| 互動腳本與 Release Metadata | `website/assets/js/site.js` | `/assets/js/site.js` | `RELEASE` 常數、深淺主題切換（`localStorage`）、手機導覽、圖集分頁鍵盤操作、複製按鈕、捲動進場、下載篩選器 |
| 全站樣式與自託管字型 | `website/assets/css/site.css`、`website/assets/fonts/` | `/assets/css/site.css`、`/assets/fonts/*.woff2` | Dudu C1 設計 Token（淺色 `#F5F4F0`／`#102B48`、深色 `#0B1E33`、琥珀 `#CC8B2D` 4px 色條）與本機自託管 Nunito Sans（SIL OFL-1.1，附 `OFL.txt`，零 Google Fonts CDN 外連） |
| Plausible 初始化 | `website/plausible-init.js` | `/plausible-init.js` | 同源無 Cookie 分析初始化（供 `website/` 與 `docs-site/` 共用） |
| 爬蟲與 GEO 檔案 | `website/robots.txt`、`sitemap.xml`、`llms.txt`、`llms-full.txt`、`site.webmanifest` | `/robots.txt`、`/sitemap.xml`、`/llms.txt`、`/llms-full.txt`、`/site.webmanifest` | AI 爬蟲白名單、雙 Sitemap 索引、LLM 精簡／完整摘要、PWA Manifest |

---

## 3. `docs-site/` 核心頁面與三語路由清單

`docs-site/` 以 Astro + Starlight 建置，`docs-site/scripts/sync-docs.mjs` 每次建置前重建 `src/content/docs/`。

### 3.1 入口與 OS 專案頁面（永遠產出，不依賴平台 repo）

| 頁面名稱 | 來源檔 | `zh-TW` 路由（root） | `en` 路由 | `ja` 路由 |
|---|---|---|---|---|
| 文件站首頁 | `docs-site/content-src/{,en/,ja/}index.mdx` | `/docs/` | `/docs/en/` | `/docs/ja/` |
| OS README | `README.zh-TW.md` / `README.md` | `/docs/os/readme/` | `/docs/en/os/readme/` | `/docs/ja/os/readme/`（Starlight fallback 至 root） |
| OS 文件索引 | `docs/README.md` | `/docs/os/` | `/docs/en/os/`（Starlight fallback 至 root） | `/docs/ja/os/`（Starlight fallback 至 root） |
| 功能地圖（本頁） | `docs/feature-map.md` | `/docs/os/feature-map/` | `/docs/en/os/feature-map/`（Starlight fallback 至 root） | `/docs/ja/os/feature-map/`（Starlight fallback 至 root） |
| CHANGELOG | `CHANGELOG.md` | `/docs/os/changelog/` | `/docs/en/os/changelog/`（Starlight fallback 至 root） | `/docs/ja/os/changelog/`（Starlight fallback 至 root） |
| SECURITY | `SECURITY.md` | `/docs/os/security/` | `/docs/en/os/security/`（Starlight fallback 至 root） | `/docs/ja/os/security/`（Starlight fallback 至 root） |
| 硬體需求與韌體指南 | `docs/guides/{zh-TW/, ,ja-JP/}hardware-requirements.md` | `/docs/os/guides/hardware-requirements/` | `/docs/en/os/guides/hardware-requirements/` | `/docs/ja/os/guides/hardware-requirements/` |
| app 相容層指南 | `docs/guides/{zh-TW/, ,ja-JP/}app-compat.md` | `/docs/os/guides/app-compat/` | `/docs/en/os/guides/app-compat/` | `/docs/ja/os/guides/app-compat/` |
| AI runtimes 指南 | `docs/guides/ai-runtimes.md` | `/docs/os/guides/ai-runtimes/`（附英文原文提示） | `/docs/en/os/guides/ai-runtimes/`（Starlight fallback 至 root） | `/docs/ja/os/guides/ai-runtimes/`（Starlight fallback 至 root） |
| 平台版本同步指南 | `docs/guides/platform-sync.md` | `/docs/os/guides/platform-sync/` | `/docs/en/os/guides/platform-sync/`（Starlight fallback 至 root） | `/docs/ja/os/guides/platform-sync/`（Starlight fallback 至 root） |

### 3.2 平台同步分區（需 `DUDUCLAW_PLATFORM_DOCS` 或同層 `../DuDuClaw/docs`）

`sync-docs.mjs` 僅讀取公開白名單五個目錄：`features`、`guides`（排除 `guides/white-label`）、`architecture`、`spec`、`api`。官網與文件站直接連結的重點頁面如下：

| 頁面名稱 | `zh-TW` 路由 | `en` 路由 | `ja` 路由 |
|---|---|---|---|
| OS 快捷鍵 | `/docs/features/51-os-keyboard-shortcuts/` | `/docs/en/features/51-os-keyboard-shortcuts/` | `/docs/ja/features/51-os-keyboard-shortcuts/` |
| 桌面版總覽 | `/docs/features/52-desktop-edition/` | `/docs/en/features/52-desktop-edition/` | `/docs/ja/features/52-desktop-edition/` |
| 本機模型 | `/docs/features/53-local-models/` | `/docs/en/features/53-local-models/` | `/docs/ja/features/53-local-models/` |
| DuDuClaw OS 值班機 | `/docs/features/50-duduclaw-os-appliance/` | `/docs/en/features/50-duduclaw-os-appliance/` | `/docs/ja/features/50-duduclaw-os-appliance/` |
| 部署指南 | `/docs/guides/deployment-guide/` | `/docs/en/guides/deployment-guide/` | `/docs/ja/guides/deployment-guide/` |
| 系統架構總覽 | `/docs/architecture/overview/` | `/docs/en/architecture/overview/` | `/docs/ja/architecture/overview/` |
| SOUL.md 規格 | `/docs/spec/soul-md-spec/` | `/docs/en/spec/soul-md-spec/` | `/docs/ja/spec/soul-md-spec/` |
| Gateway API | `/docs/api/` | `/docs/en/api/` | `/docs/ja/api/` |

---

## 4. 方案 B 品牌與誠實宣稱檢查點

- **品牌架構（方案 B）**：
  - 原廠研發：`Dudu Technology Ltd.` · `嘟嘟數位科技有限公司` · `統編 94139082`（AI Systems & Security 產品線）。
  - 頁首跨產品連結（`website/index.html`、`website/download.html`、`docs-site/src/components/SiteLink.astro`）：**僅連 DuDuClaw（`https://duduclaw.dudustudio.monster/`）與 Vettalon（`https://vettalon.dudustudio.monster/`）**，加上 OS GitHub 圖示按鈕與官網返回連結。
  - 頁尾（`website/*.html`、`docs-site/src/components/Footer.astro`）：完整顯示公司 mono mark、統編 `94139082`、AI Systems & Security 定位、精確授權邊界（`meta-duduclaw` 與自研元件 Apache-2.0；完整映像內含 Linux 核心、systemd、BusyBox 等第三方開源套件各自適用 GPL/LGPL/MIT/BSD/OFL；註明現行公開版 v0.6.0 尚待補齊合規產出，規劃於 v1.0.0 GA 正式發版隨附映像內 `/usr/share/licenses`、SPDX SBOM 與 `WRITTEN-OFFER.txt`）、OS 預設外連端點揭露（GitHub Releases、Flathub 線上安裝、商業授權模式下之控制平面，開源模式不強制外連）、Linux 商標、隱私權政策／服務條款／公司網站。
  - 零 Google Fonts CDN 外連與獨立 `OFL.txt` 再散布（M-04）：`website/`（`website/assets/fonts/`）與 `docs-site/`（`docs-site/src/assets/fonts/` ＋ `docs-site/public/fonts/OFL.txt`）均改採本機自託管 Nunito Sans（SIL OFL-1.1）；產出 `_site/assets/fonts/OFL.txt`、`_site/docs/fonts/OFL.txt` 與 `docs-site/dist/fonts/OFL.txt` 皆須存在且可存取，且 `_site/` 與 `docs-site/dist/` 嚴禁包含任何 Google Fonts CDN 網域外連。
  - 原廠研發與總經銷分離：`https://www.futurecorp.tw/` 僅出現於首頁 `#faq` 與 `website/llms-full.txt` 的權責界線段落，嚴禁出現在頁首、Hero、CTA 或產品卡。
- **誠實宣稱邊界**：
  - **Live 安裝器 ISO**（未簽章 `bzImage`、`boot.conf`、無自動註冊）與**安裝後目標碟 WIC**（UEFI Secure Boot PE 簽章 UKI ＋ SHA-256 dm-verity ＋ TPM2-LUKS PCR 7 + Signed PCR 11）明確分開說明。
  - 維護模式 SSH（`duduclaw-maint`）僅限桌面版 `duduclaw-image-appliance`，明確標註精簡基礎版 `duduclaw-image-ab` 不含此套件。
  - Intel N305 / AMD Ryzen 7 8845HS 實機開機與安裝、dTPM/fTPM 註冊、iGPU Vulkan 卸載與效能、HDMI/DP 音訊、Intel BE200 Wi-Fi 7、無螢幕開機、KVM/Windows VM、雙螢幕 DRM 與多輪重啟網卡穩定性皆誠實標註為**待實體機覆核清單**。

---

## 5. 可重用本機驗證指令

### 5.1 JSON-LD 語法與結構檢查

```bash
python3 scripts/tests/website-jsonld.py
```

預期輸出：`index.html: 1 JSON-LD block(s) passed` 與 `download.html: 1 JSON-LD block(s) passed`。

### 5.2 全站建置與 `_site/` 組裝（含三語文件站）

```bash
scripts/build-site.sh
```

可選：確認非根路徑（GitHub Project Pages）無寫死 `/docs/`：

```bash
DOCS_BASE=/DuDuClaw-OS/docs scripts/build-site.sh
grep -roh 'href="/docs/' docs-site/dist --include='*.html' | wc -l
```

本機預覽伺服器：

```bash
python3 -m http.server 8766 --directory _site
```

### 5.3 OS 版本與 Recipe 稽核、Git 格式檢查

```bash
./scripts/release-os.sh audit
git diff --check
```

### 5.4 版本殘留與品牌邊界快速稽核

```bash
# 檢查是否遺漏舊版號（預期僅保留於歷史說明、截圖標註與舊版回滾卡片）
grep -rnE "v0\.6\.0|1\.88\.0|pre-GA" website/ docs-site/ docs/ README.md README.zh-TW.md

# 確認 futurecorp.tw 未出現在頁首或文件站元件
grep -rn "futurecorp" website/ docs-site/

# M-04 Fail-Closed 合規檢查：先驗證目錄、HTML 與獨立 OFL.txt 皆存在，再以明確退出碼驗證零 Google Fonts CDN 命中
bash -euo pipefail -c '
  for d in _site docs-site/dist; do
    test -d "$d" || { echo "FAIL: missing directory $d" >&2; exit 1; }
    test "$(find "$d" -name "*.html" | wc -l | tr -d " ")" -gt 0 || { echo "FAIL: no HTML in $d" >&2; exit 1; }
  done
  for f in _site/assets/fonts/OFL.txt _site/docs/fonts/OFL.txt docs-site/dist/fonts/OFL.txt; do
    test -s "$f" || { echo "FAIL: missing standalone OFL license $f" >&2; exit 1; }
  done
  set +e
  grep -rnE "fonts[.]googleapis[.]com|fonts[.]gstatic[.]com" _site/ docs-site/dist/
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    echo "FAIL: Google Fonts CDN reference found" >&2
    exit 1
  elif [ "$rc" -eq 1 ]; then
    echo "PASS: 0 Google Fonts CDN hits and all standalone OFL.txt files verified"
  else
    echo "FAIL: grep exited with error code $rc" >&2
    exit "$rc"
  fi
'
```

### 5.5 下載頁 QR Code 產生與解碼驗證（區分發版前 v0.6.0 與發版後 v1.0.0）

QR Code 規格（`website/download.html` `.qr-svg`）：`segno 1.6.6`、Version 11、Error Correction `H`、自動選 mask、`.qr-dots` 跳過三個定位圖案、六個對齊圖案與中央 `[28,40]×[28,40]` Logo 區（含 4 格 quiet zone），路徑點為 `M<x> <y>h0` / `m<dx> <dy>h0`。

1. **發版前（v0.6.0 現況，目前線上有效連結）**：

```bash
python3 - <<'PY'
import segno
assert segno.__version__ == "1.6.6", f"expected segno 1.6.6, got {segno.__version__}"
url = "https://github.com/zhixuli0406/DuDuClaw-OS/releases/download/v0.6.0/duduclaw-os-duduclaw-genericx86-64-v0.6.0.live-desktop.iso"
qr = segno.make(url, version=11, error="h")
print("pre-release v0.6.0 -> version:", qr.version, "error:", qr.error, "mask:", qr.mask, "size:", qr.symbol_size(border=4))
PY
```

2. **發版後（v1.0.0 正式發版切換時使用）**：

```bash
python3 - <<'PY'
import segno
assert segno.__version__ == "1.6.6", f"expected segno 1.6.6, got {segno.__version__}"
url = "https://github.com/zhixuli0406/DuDuClaw-OS/releases/download/v1.0.0/duduclaw-os-duduclaw-genericx86-64-v1.0.0.live-desktop.iso"
qr = segno.make(url, version=11, error="h")
print("post-release v1.0.0 -> version:", qr.version, "error:", qr.error, "mask:", qr.mask, "size:", qr.symbol_size(border=4))
PY
```

3. **以 headless Chrome／Playwright 截 `.qr-frame` 並以 `jsQR` 解碼驗證**（涵蓋 1x／2x、淺色／深色四種組合，發版前解碼字串須完全等於 v0.6.0 Generic Desktop ISO 直連網址；發版切換後須完全等於 v1.0.0 Generic Desktop ISO 直連網址）：

```bash
# 啟動預覽站（python3 -m http.server 8766 --directory _site）後，
# 以 Playwright / headless Chrome 擷取 http://127.0.0.1:8766/download.html 的 .qr-frame
# 在 deviceScaleFactor=1 & 2、data-theme=light & dark 四種狀態下交由 jsQR 解碼核對。
```

---

## 6. 預期截圖與視覺驗收清單

### 6.1 內建產品截圖資產（`website/assets/screens/`，共 27 檔）

每張皆含 `.avif`、`.webp`、`.png` 三種格式；目前為 2026-10-07 以 **v0.2.0** 映像於 QEMU 拍攝，**待以 v1.0.0 GA C1 映像重拍**：

| 資產前綴 | 尺寸 | 使用位置 | 狀態 |
|---|---|---|---|
| `home-desktop` | 1280×800 | 首頁 `#desktop` 分頁 1（淺色首頁） | v0.2.0 實拍，待 GA 重拍 |
| `home-desktop-mobile` | 640×670 | 首頁 `#desktop` 分頁 1（`max-width: 600px`） | v0.2.0 裁切，待 GA 重拍 |
| `home-dark` | 1280×800 | 首頁 `#desktop` 分頁 2（深色首頁）、`README*.md` | v0.2.0 實拍，待 GA 重拍 |
| `home-dark-mobile` | 640×670 | 首頁 `#desktop` 分頁 2（`max-width: 600px`） | v0.2.0 裁切，待 GA 重拍 |
| `launcher` | 1280×800 | 首頁 `#desktop` 分頁 3（Launcher） | v0.2.0 實拍，待 GA 重拍 |
| `launcher-mobile` | 640×670 | 首頁 Hero 右側視覺 | v0.2.0 裁切，待 GA 重拍 |
| `lock-screen` | 1280×800 | 首頁 `#desktop` 分頁 4（鎖定畫面） | v0.2.0 實拍，待 GA 重拍 |
| `oobe-ai-runtimes` | 1280×800 | 首頁 `#desktop` 分頁 5（OOBE 授權頁） | v0.2.0 實拍（含舊 Gemini CLI 列），待 GA 重拍 |
| `installer-language` | 1280×800 | 首頁 `#desktop` 分頁 6（安裝精靈語言頁） | v0.2.0 實拍，待 GA 重拍 |

### 6.2 網頁視覺 QA 預期截圖清單（桌機 1440px / 手機 390px × 淺色 / 深色）

| 編號 | 路由 | 視窗／主題 | 檢查重點 |
|---|---|---|---|
| S1 | `/` | 1440×900（淺／深） | 頁首僅連 DuDuClaw 與 Vettalon、Release Band 顯示現行公開版 `v0.6.0`（`2026-12-23`、內嵌平台 `1.88.0`，並標註 `v1.0.0 GA` 候選收斂中）、Hero 4px 琥珀色條、`#status` 誠實邊界 |
| S2 | `/` | 390×844（淺／深） | 手機導覽收合展開、無水平捲動、`#desktop` 手機裁切圖、`#trust` 清單與方案 B 頁尾 |
| S3 | `/download.html` | 1440×900（淺／深） | 篩選器互動、六張 `v0.6.0` 資產卡 URL／精確位元組、`.qr-frame`（1x/2x 供 `jsQR` 解碼）、`#verify` 與 `#flash` 指令塊 |
| S4 | `/download.html` | 390×844（淺） | 關 JS 時六張資產卡全展開、表格卡片折疊無溢位 |
| S5 | `/docs/` | 1440×900 & 390×844 | 繁中文件站首頁、頁首「回到官網／DuDuClaw 平台／Vettalon／GitHub」、C1 頁尾（統編 `94139082` 與 `/docs/fonts/OFL.txt` 連結） |
| S6 | `/docs/en/` | 1440×900 | 英文文件站首頁、頁首「Main site / DuDuClaw / Vettalon」、英文頁尾與 `v0.6.0`／`v1.0.0 GA` 候選信任鏈卡片 |
| S7 | `/docs/ja/` | 1440×900 | 日文文件站首頁、頁首「公式サイト / DuDuClaw プラットフォーム / Vettalon」、日文頁尾 |
| S8 | `/docs/os/guides/hardware-requirements/` | 1440×900（淺／深） | 側邊欄 4px 琥珀現行頁標記、Live ISO vs WIC（`v0.6.0` Secure Boot＋dm-verity 與 `v1.0.0 GA` 候選 TPM2-LUKS PCR 7 + Signed PCR 11）表格、程式碼塊海軍藍底 |
