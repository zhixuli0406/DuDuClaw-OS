# 把 OS 對齊到一個平台版本（`scripts/sync-platform.sh`）

DuDuClaw OS 映像裡跑的 gateway（`duduclaw-cli`）與 sysd 是平台 repo
（`zhixuli0406/DuDuClaw`）的 Rust crate，以「快照」形式 vendor 在
`meta-duduclaw/recipes-duduclaw/<name>/files/<name>-src/`。compositor（`duduclaw-comp`）
與 shell（`duduclaw-shell`＋`duduclaw-native-gui`）自 2026-09-29 起住在**本 repo** 的
`crates/`（平台功能盤點 S16-B：它們本來就是平台 workspace `exclude` 的獨立 crate，平台沒有任何
crate 依賴它們），快照同樣放在各自 recipe 的 `files/`，但來源是本 repo、不跟平台版本走。
平台每出一版，OS 這邊要做的事是固定的四步，`scripts/sync-platform.sh` 一次做完：

1. 用 `duduclaw-cli`／`duduclaw-sysd` 各自的 `refresh-src.sh` 從平台 checkout 重新產生快照，並更新獨立維護工具快照及其 workspace patch。
   （`duduclaw-comp`／`duduclaw-shell` 的 `refresh-src.sh` 同一趟也會跑，但讀的是本 repo `crates/`，
   覆寫路徑用 `DUDUCLAW_OS_SRC_ROOT`，不吃 `DUDUCLAW_CLI_SRC_ROOT`）；
2. 把 `meta-duduclaw/conf/distro/include/duduclaw-platform-version.inc` 改成該版本
   （它連動 `DISTRO_VERSION`、os-release 的 `VERSION_ID`、UKI 檔名、A/B loader 項），
   CLI、sysd 與維護工具的 recipe 檔名改成 `<name>_<版本>.bb`，引用這些檔名的註解一併更新
   （comp／shell 的 recipe 檔名保留自己的 PV，不隨平台版本改）；
3. 比對每份快照的 crates.io 依賴集合有沒有變（變了就得重生 `*-crates.inc`）；
4. 在 `CHANGELOG.md` 的 `[Unreleased]` 放一段 `### Changed` 樣板，列出帶進來的平台 commit。

OS 自己的 release 版本（repo 根目錄 `VERSION`，0.x 直到 GA）不在此腳本的範圍，
兩條線是解耦的：平台版本決定映像裡跑什麼，`VERSION` 決定 GitHub Release 的 tag 與產物檔名。
從 OS v1.0.0 起，映像內部版號直接使用平台版號，例如 `1.89.0`。A/B 版本排序須高於
`1.88.0-y1-bringup`，歷史回滾下限仍是 `1.73.4-y1-bringup`。

`duduclaw-spawnd` 與 `duduclaw-updated` 的獨立 Yocto recipe 由釘選版本的
`scripts/sync-protected-daemons.py` 管理。平台同步會更新 CLI 快照內的 workspace 依賴。
獨立 daemon recipe 的 PV 與來源更新須一併核對其 Cargo.lock 和 systemd 服務檔。

## 用法

同步腳本使用 Python 3.11 以上讀取 `Cargo.lock`，確認維護工具的依賴可以沿用 CLI 的鎖定版本。

```bash
# 平台 checkout 要在同層（../DuDuClaw）或用 --src-root 指定，且已 checkout 到該版本
git -C ../DuDuClaw checkout v1.88.0

scripts/sync-platform.sh 1.88.0 --check   # 只跑防呆，不改任何東西
scripts/sync-platform.sh 1.88.0           # 真做
```

選項：`--src-root PATH`（平台 checkout 或來源封存解壓目錄，等同環境變數 `DUDUCLAW_CLI_SRC_ROOT`）、
`--platform-only`（只更新 CLI 與 sysd 快照、平台版本和對應 recipe）、
`--check`（只驗證）、`--no-web-build`（dashboard dist 過期時不自動 `npm run build`，改為失敗）、
`--force`（接受平台 checkout 裡未提交的變更被 vendor 進來）。

從封存檔同步時，先核對封存對應的 Git commit，並將其 SHA 傳入
`DUDUCLAW_PLATFORM_COMMIT` 供 sysd 快照記錄。平台版本更新保留獨立的回滾下限。

## 它會擋下什麼（都是 2026-09-08 手動做時真的踩到的）

| 防呆 | 沒擋會發生什麼 |
|---|---|
| 平台 checkout 的 `[workspace.package] version` 不是你要的版本 | vendor 到錯的程式碼 |
| 平台 `crates/`、`web/`、`Cargo.*` 有未提交變更（`--force` 可放行） | 快照混進沒進版控的東西 |
| 本 repo `crates/` 三個 detached crate 的 `Cargo.lock` 與 `Cargo.toml` 版本不一致（含 shell lock 裡的 `duduclaw-native-gui`） | bitbake 的 `cargo build --frozen` 無法自行同步 lock，改去要 zed 的 git 來源而離線失敗 |
| 某個相依表格（`[dependencies.xxx]`）的 `version` 被改成平台版本 | comp 的 smithay 被改成 `^1.63.0`，編譯死在版本解析 |
| `crates/duduclaw-dashboard/dist/` 比 `web/` 最後一次 commit 舊 | cli 快照把舊的 dashboard 靜態檔烤進映像 |

對齊到 **2026-09-29 之後**的平台版本時多一步：`meta-duduclaw/recipes-duduclaw/duduclaw-cli/duduclaw-cli_<版本>.bb`
裡 `CARGO_BUILD_FLAGS` 要換成帶 `app-compat` 的那行（檔內已備好註解掉的替換行）。平台把 `duduclaw compat`
子命令族改成了預設不編的 feature，而本 image 的殼與 `compat.d/windows-vm.toml` 都會呼叫它；不換的話對齊後的 image 會少掉這個子命令。

跑完後若 crates.io 依賴集合有變，腳本會以 exit code 2 結束並列出 recipe：
`duduclaw-cli` 用 `kas shell … -c 'bitbake -c update_crates duduclaw-cli'`，
`duduclaw-comp`／`duduclaw-sysd` 用各自目錄的 `gen-crates-inc.py`，做完再烤。

腳本可重複執行：同一版本再跑一次不會產生任何差異（每份 refresh 的輸出都是確定性的；sysd 的 flattened Cargo.toml 標的是平台 commit，不是產生時間）。

## v1.88.0 的 spawnd 與 updated 基礎 recipes 評估

以下以平台標籤 v1.88.0（`df4c5a7feca7067fc982d498f58d3fb7de90262c`）為準。
CLI 的 Linux 建置也要核對 Yocto Rust 工具鏈，啟用的 `ort 2.0.0-rc.15` 要求 Rust 1.92 以上。
用上游 Cargo.lock 起算，在兩份精簡 workspace 移除 dev-dependencies，以
`cargo metadata --offline --filter-platform x86_64-unknown-linux-gnu` 解析。
`Cargo.lock` 的 registry 計數涵蓋跨目標與選用套件，recipe 的離線來源清單須納入這些項目。

| 目標 | Linux 正常及建置閉包 | 精簡 Cargo.lock 的 registry 套件 |
|---|---|---:|
| `duduclaw-updated` | 本身、`duduclaw-isolation` 與 58 個 registry 套件 | 63 |
| `duduclaw-spawnd` | 本身、`duduclaw-isolation`、`duduclaw-isolation-storage`、`duduclaw-mcp-boundary`、`duduclaw-migration`、`duduclaw-run`、`duduclaw-updated` 與 178 個 registry 套件 | 262 |

- 兩份 recipe 以 `inherit cargo cargo-update-recipe-crates` 消費精簡 workspace、保留上游版本的 lock 與帶 SHA-256 的 `crate://` 清單。spawnd 的來源快照還要包含選用 workspace member `duduclaw-execution`，讓 Cargo 讀取 MCP boundary 的路徑相依。spawnd 須保留內嵌的兩份 systemd 探測與自測 unit。
- updated 固定 `aws-lc-rs 1.18.1`、`aws-lc-sys 0.45.0`、`cmake 0.1.58`。spawnd 在 Linux 也會編入這組。兩份 recipe 都須提供目標 C 工具鏈與 `cmake-native`，供 aws-lc-sys 的 CMake fallback 使用，並把 CMake 平行度和 Cargo 一起設上限。spawnd 透過 migration 使用 `rusqlite 0.41.1` 和 `libsqlite3-sys 0.39.1`，依上游的 `bundled,vtab,fallible_uint` 以目標 C 工具鏈編譯內附 SQLite。這兩個解析閉包的 Rust 最低版本分別為 1.88 與 1.89。
- 分別選擇 daemon binary 建置。spawnd 上游 unit 從 `/usr/lib/duduclaw/duduclaw-spawnd` 啟動，使用 `duduclaw-spawnd.socket`、system D-Bus、配套 slices、`duduclaw` 群組和 root 擁有的持久狀態。updated 以同一 ELF 出貨 `duduclaw-updated` 與固定路徑 `/usr/libexec/duduclaw-updated-launch`，後者供 systemd 使用。部署前須核對唯讀根檔案系統上的 launcher 路徑、可寫狀態掛載與完整的 protected Linux 元件。
- updated 的啟用流程須在 Cargo 編譯時匯入獨立發布的 `DUDUCLAW_BOOTSTRAP_ROOT_SHA256`。缺少 pin 的 binary 可以編譯，實際 bootstrap 會拒絕。簽署的 root、manifest 及 artifacts 是發版輸入。啟用前仍需驗證安裝遷移、A/B 啟動與 readiness。

這次只完成依賴解析與包裝條件查核。兩份基礎 recipes、Yocto 離線建置與受保護服務的啟用仍待實作與驗收。

## 之後

1. `git diff` 看一遍，改 CHANGELOG 樣板的措辭。
2. 烤映像，一次一個（build 卷 89 GB，兩個映像一起烤會滿）：
   `bitbake duduclaw-image-appliance-test`，再 `bitbake duduclaw-image-live-desktop`。
   `duduclaw-cli` 的 recipe 已固定 cargo `-j 1`，gateway 大 crate 不會再和別的 rustc 搶記憶體。
3. QEMU 開 test 映像驗：`/etc/os-release` 的 `VERSION_ID`、`duduclaw --version`、
   `bootctl status` 的 Current Entry 是新的 UKI 檔名。實例見
   `wiki/eval/fix14-launcher-footer-qemu-2026-09-08.md` §5。
4. commit（快照更新與版本對齊一個 commit，其他修正另拆）。
