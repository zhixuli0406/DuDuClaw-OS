# DuDuClaw-OS v1.0.0 GA 跨模型對抗安全審查與實測總報告

- **發布候選版本**：DuDuClaw OS `v1.0.0`（內部 `DISTRO_VERSION` 與平台版本 `1.89.0`，`DISTRO_CODENAME = "ga"`，回滾底線 `DUDUCLAW_MIN_ROLLBACK_VERSION = "1.73.4-y1-bringup"`）
- **實測基準提交**：`d437c545f1935ffb31fa1fcb63e941cd74c524c2`（PR #77 合併至 `main`；整合 Track 1 PR #73 `440d0d8`、Track 2 PR #75 `9b5b5b3`、Track 3/4 PR #76 `ae269e8`／`968fadc` 與 PR #77 `f5e6f3b`）
- **本輪收尾補強**：修復 Yocto OVMF `TPM2_ENABLE` 編譯旗標（`meta-duduclaw/recipes-core/ovmf/ovmf_git.bbappend`）並補入 Second-Time Rule 確定性靜態守門（`scripts/tests/trust-chain.sh`）
- **實測資料來源**：GCP `r4` 雙機型建置與隔離驗收完整紀錄（Round 1–4，`/Volumes/Build/duduclaw-v100-e2e/verification-zh-TW.md`）

---

## 1. 總體結論

DuDuClaw OS v1.0.0 GA 透過四條並行工程軌道（Track 1–4）與跨模型紅隊對抗審查（Codex × Antigravity Maker-Checker），搭配四輪雲端真實建置、靜態信任鏈核驗與隔離虛擬化（QEMU + `swtpm` + Debian trixie Secure Boot OVMF）實測，已完成核心軟體靜態信任鏈核驗與 Debian trixie OVMF 隔離虛擬化主體測試；惟**尚未達成完整軟硬體 GA 放行**——Yocto 自建 OVMF 重烘複驗、正式端到端簽署 TP-D OTA bundle、離線發版資產 minisign 完整性簽章，以及實體機（Intel N305 / AMD Ryzen 7 8845HS）硬體驗收仍為待驗項（詳見第 4 節）：

1. **安全紅隊攔獲項目全數關閉並固化為自動化回歸測試**：包含 `duduclaw-sysd` 對 Gateway cgroup v2 委派子群組的精確白名單、Podman 對 `/run/duduclaw-spawnd` 控制通道的掛載命名空間隔離、RSA-2048 PCR 金鑰託管與 tmpfs 邊界、`ukify` 空階段（empty phase）補丁、`systemd-boot-native` sysroot 任務相依順序，以及 OVMF `TPM2_ENABLE=TRUE` 編譯旗標修復（含靜態解析守門與負向測例）。
2. **Debian trixie OVMF 隔離虛擬化 TPM2-LUKS 五態機實測通過（Round 4，含續測與補測）**：於具備完整 `EFI_TCG2_PROTOCOL` 量測能力之 Debian trixie OVMF 環境下，通過 Secure Boot 自動登錄、首次封存（TP-A）、雙次冷啟動自動解鎖（TP-B）、無 TPM 明文相容（TP-C1）、無 TPM 加密磁碟拒掛載保護（TP-C2）、v0.6.0 舊 ext4 資料相容性（TP-D compat）與 A→B→A 跨槽 Signed PCR 11 解鎖（TP-E）；上述不含正式端到端簽署 TP-D OTA bundle 與 Yocto 自建 OVMF 重烘複驗。
3. **加密態 Node Mesh 原語 5/5 通過**：於 Round 4 TP-B 第二次加密態冷開機續測實證 `duduclaw-spawnd` socket activation 與 Podman 隔離、`/run/duduclaw/work` 0700 `tmpfs`、`nftables` Outbound WSS、`duduclaw-updated` 預設停用，以及 Gateway 在 `DelegateSubgroup=gateway` 下經認證呼叫 `duduclaw-sysd`。
4. **出貨產物矩陣 18/18 通過 2 GiB 上限與 Mac SHA-256 回讀**：三組 `--no-sign` 封裝（`qemux86-64 appliance + live-desktop`、`genericx86-64 A/B + live`、`genericx86-64 appliance + live-desktop`）所有檔案皆嚴格小於 GitHub Release 單檔上限（`2,147,483,648` bytes），三張 ISO 內嵌之已簽章生產 WIC（具 UEFI PE / UKI Secure Boot 簽章）均通過 `zstd -dc | cmp` 逐位元組比對；三組檔案本體尚未執行離線發版資產 minisign 完整性簽章。

尚未驗證之實體機硬體（Intel N305 / AMD Ryzen 7 8845HS）、Yocto 自建 OVMF 重烘複驗、正式端到端簽署 TP-D OTA bundle、離線發版資產 minisign 簽章，以及 Live ISO `bzImage` 不具備 UEFI PE / UKI Secure Boot 簽章的兩層簽章邊界，均誠實列於第 4 節，不得與上述已通過項目混淆。

---

## 2. Track 1–4 跨模型（Codex × Antigravity）紅隊審查攔獲與關閉項目

| 編號 | 軌道／來源 | 攔獲風險與根本原因 | 修復落地位置與機制 | 確定性守門（Second-Time Rule） |
| --- | --- | --- | --- | --- |
| **F-01** | Track 1（PR #73 / `440d0d8`） | **Gateway cgroup 委派與 `sysd` 權限邊界衝突／寬鬆風險**：Gateway 啟用 `Delegate=cpu memory pids` 後，因 cgroup v2 `no-internal-process` 規則須將主行程移入子群組 `DelegateSubgroup=gateway`；若 `duduclaw-sysd` 僅放寬為前綴比對，遭入侵的同 UID 子行程或惡意子 cgroup 可能繞過身分查驗。 | `meta-duduclaw/recipes-duduclaw/duduclaw-cli/files/duduclaw-gateway.service` 固定 `DelegateSubgroup=gateway`；`meta-duduclaw/recipes-duduclaw/duduclaw-sysd/files/duduclaw-sysd-src/src/server.rs` 之 `cgroup_is_unit()` 結合 `SO_PEERPIDFD` + `MainPID` 查驗，對 `duduclaw-gateway.service` 僅白名單允許 `0::/system.slice/duduclaw-gateway.service` 與 `0::/system.slice/duduclaw-gateway.service/gateway`，明確拒絕子層（`.../gateway/child`）、`user.slice`、同名尾綴偽造與 cgroup v1 條目。 | `scripts/tests/node-mesh.py`（`test_gateway_subgroup_matches_sysd_cgroup_gate`）直接編譯並執行生產 Rust `cgroup_is_unit()` 驗證所有正反例。 |
| **F-02** | Track 1（PR #73 / `440d0d8`） | **Rootless Podman 橫向接觸 `duduclaw-spawnd` 控制介面**：`duduclaw-podman.service` 與 Gateway 共用 UID/GID 1000（`duduclaw`），且因 `newuidmap`/`newgidmap` 需求不可設 `NoNewPrivileges=yes`；若未封鎖 launch broker 目錄，Podman 行程或容器脫逸後可直接連線 `root:duduclaw 0660` 的 `/run/duduclaw-spawnd/control.sock`。 | `meta-duduclaw/recipes-duduclaw/duduclaw-podman/files/duduclaw-podman.service` 於 `InaccessiblePaths=` 明確加入 `-/run/duduclaw-spawnd`，並於 `After=` 納入 `duduclaw-spawnd.socket`；實測確認 Podman 掛載命名空間內該路徑被 systemd 遮蔽為 `/systemd/inaccessible/dir`。 | `scripts/tests/node-mesh.py`（`test_podman_cannot_access_launch_broker`）靜態鎖定 `InaccessiblePaths` 與 `After` 宣告。 |
| **F-03** | Track 2（PR #75 / `9b5b5b3`） | **PCR 簽章金鑰演算法漂移、權限外洩與跨版輪替失效**：TPM 2.0 Signed PCR 11 政策金鑰若誤用非 RSA-2048、落盤於持久磁碟、允許 symlink、與離線 Secure Boot 私鑰（`PK.key`/`KEK.key`/`db-backup.key`）混放，或隨版本任意重建，將造成金鑰外洩或跨 A/B 更新後所有設備無法解鎖 `/data`。 | `meta-duduclaw/scripts/sb-keygen.sh` 與 `meta-duduclaw/classes/duduclaw-tpm.bbclass` 強制 `pcr-private.pem`（`0400`）與 `pcr-public.pem`（`0444`）為一般檔案、位於 `0500`/`0700` 之 `tmpfs`、排除離線私鑰同目錄、嚴格鎖定 RSA-2048 並驗證公私鑰成對一致，且跨版本保留不覆寫；三個 UKI（Slot A、Slot B、Rescue）皆寫入並驗證 `.pcrpkey` 與 `.pcrsig`。 | `scripts/tests/trust-chain.sh`（PCR keygen／`keycheck.sh`／`do_duduclaw_pcr_keys` 故障注入）與 `scripts/verify-os-trust-chain.py --tpm`。 |
| **F-04** | Track 2（PR #75 / `9b5b5b3`） | **`ukify` 拒絕 BusyBox initrd 之空 PCR 階段路徑**：DuDuClaw OS 採用 BusyBox initrd，開機過程不會主動向 PCR 11 延伸 `enter-initrd` 階段；上游 systemd 259.5 `ukify.py` 之 `parse_phase_paths()` 將 `--phases=:` 判為未知階段而中止建置。 | 新增 `meta-duduclaw/recipes-core/systemd/files/ukify-allow-unextended-pcr-phase.patch` 放行 `path == ':'` 傳遞給 `systemd-measure`，並以獨立配方 `meta-duduclaw/recipes-core/systemd/systemd-measure-native_259.5.bb` 建置具備 OpenSSL 與 TPM2 支援之 native `systemd-measure`。 | `meta-duduclaw/recipes-core/systemd/systemd-boot-native_%.bbappend` 於 `do_install:append()` 透過 AST 載入實測 `parse_phase_paths(":") == [":"]`。 |
| **F-05** | Track 4（Round 1 攔獲 → PR #77 / `f5e6f3b`） | **`systemd-boot-native:do_install` 缺少 native Python sysroot（退出碼 127）**：上游 native recipe 刪除 `do_configure` 與 `do_compile`，BitBake 由 `do_patch` 直接進入 `do_install`，導致 `do_install:append()` 呼叫 `${PYTHON}` 時 `recipe-sysroot-native/usr/bin/python3-native/python3` 尚未建立。 | `meta-duduclaw/recipes-core/systemd/systemd-boot-native_%.bbappend` 補齊 `inherit python3native` 與 `addtask install after do_prepare_recipe_sysroot`；Round 2 確認先跑 `do_prepare_recipe_sysroot` 再以 sysroot 內 Python `3.14.5` 完成安裝驗證。 | `scripts/tests/trust-chain.sh` 靜態斷言兩行指令必存在於 `systemd-boot-native_%.bbappend`。 |
| **F-06** | Track 4（Round 3 診斷定位 → 本輪修復） | **Yocto 自建 OVMF 遺失 TPM 2.0 量測與 `EFI_TCG2_PROTOCOL`**：Round 3 以 Yocto 自建 `ovmf.secboot.qcow2` 搭配 `swtpm`（無論 `tpm-tis` 或 `tpm-crb`）皆在 `signed-pcr-preflight-failed` 中止，PCR 7／11 全零。核對釘選 OE-core（`5d1aa5c806c061a2994f4decb59016610f093213`）之 `ovmf_git.bb` 與 EDK2 `edk2-stable202511`（`46548b1adac82211d8d11da12dd914f41e7aa775`），確認 OE-core 傳遞失效的 `-D TPM_ENABLE=TRUE`，而 EDK2 `OvmfPkg`（`OvmfTpmDefines.dsc.inc`、`OvmfTpmComponentsPei/Dxe.dsc.inc`、`OvmfTpmSecurityStub.dsc.inc`、`OvmfTpmDxe.fdf.inc`）實際以 `TPM2_ENABLE == TRUE` 閘控所有 TPM 2.0 PEI/DXE 驅動與 `DxeTpm2MeasureBootLib`。 | 新建 `meta-duduclaw/recipes-core/ovmf/ovmf_git.bbappend`，覆寫 `PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"`，確保 Yocto 自建 OVMF 編譯入真實 `Tcg2Pei`／`Tcg2Dxe`／`EFI_TCG2_PROTOCOL` 與量測開機鏈。 | `scripts/tests/trust-chain.sh` 新增單用途靜態守門：去除純註解行與空行後，全檔僅允許唯一一行完整字面賦值 `PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"`（禁止多餘欄位、反斜線續行或額外賦值），並附負向測例確認停用欄位、7 欄 `PACKAGECONFIG`、反斜線續行與後續覆寫皆遭拒絕。 |

### 補充防線（Track 2–3 內建強化）

- **版本排序與回滾底線防線（`scripts/tests/version-order.py`）**：將 `DISTRO_VERSION` 自 `1.88.0-y1-bringup` 推進至正式版 `1.89.0`（維持 `DUDUCLAW_MIN_ROLLBACK_VERSION = "1.73.4-y1-bringup"`），同步以 `systemd-analyze compare-versions`（UAPI.10）、`duduclaw-sysd` Rust `OsVersion` 與 `duduclaw-rollback-prune.sh` 三套比較器交叉證明 `1.73.4-y1-bringup < 1.88.0-y1-bringup < 1.89.0` 一致成立，排除 `1.0.0` 或未升版號造成升級降版誤判。
- **首次轉加密前置防線（`duduclaw-data-open.sh`）**：僅於 `ext4` + `LABEL=duduclaw-new` + TPM 存在時允許轉換，轉換前逐項核驗單一 `linux-generic` 資料分割區、乾淨未髒寫 ext4（`tune2fs` + `ro,noload`）、UEFI `SecureBoot == 1`、白名單三份安裝精靈 handoff JSON（`oobe_state.json`、`pending-account.json`、`pending-network.json`，禁 symlink、hardlink=1、總量 `<= 1 MiB`）與 `systemd-creds --with-key=tpm2-with-public-key` 預檢；復原金鑰以原子暫存寫入 `/data/system/recovery-key.pending`（`0:0:600`），絕不落入 ESP，且任何階段失敗均清理 tmpfs 暫存並卸除 mapper。

---

## 3. TPM2-LUKS 五態機與 Round 1–4 實測數據

### 3.1 TPM2-LUKS 五態機（State Machine）

```mermaid
stateDiagram-v2
    [*] --> Probe
    state "探測 /data 與 TPM 裝置" as Probe
    state "已加密並完成解鎖 (luks-unlocked)" as Unlocked
    state "無 TPM 明文相容模式 (plain-fail-open)" as Plain
    state "既有 ext4 升級相容模式 (plain-legacy-upgrade)" as Legacy
    state "已加密且需復原 (needs-recovery)" as Recovery
    state "轉換預檢或流程錯誤 (error)" as Error

    Probe --> Unlocked: "TP-A: ext4(duduclaw-new) + TPM + SB -> 轉 LUKS2 (PCR 7 + Signed PCR 11)"
    Unlocked --> Unlocked: "TP-B 冷啟動 / TP-E 跨 A/B 簽章 UKI 切槽自動解鎖"
    Probe --> Plain: "TP-C1: 無 TPM 且 /data 為 ext4"
    Probe --> Recovery: "TP-C2: 已為 LUKS2 但缺 TPM 或解鎖失敗"
    Probe --> Legacy: "TP-D: 有 TPM 且 /data 為既有 ext4(duduclaw-data)"
    Probe --> Error: "非預期檔案、未開 Secure Boot、Signed PCR 預檢或 repart 失敗"
    Recovery --> [*]: "拒掛載 /data，保留 LUKS header"
    Error --> [*]: "中止轉換，清理 handoff tmpfs"
```

### 3.2 四輪雲端建置與驗收演進摘要

| 輪次 | 候選提交 | 關鍵動作與發現 | 結論與清理狀態 |
| --- | --- | --- | --- |
| **Round 1** | `968fadc`（PR #76） | GCP `r4` 啟動與 Option A 簽章 tmpfs 驗證通過；`systemd-measure-native` 與 OVMF 建置通過；首次 `qemux86-64 appliance` 遭 `systemd-boot-native:do_install` 退出碼 127 阻塞（命中 **F-05**）。 | 中止後續矩陣、清空簽章 tmpfs、移除容器、`r4` 獨立回讀 `TERMINATED`。 |
| **Round 2** | `d437c54`（PR #77） | `systemd-boot-native` 修復實跑通過；完成 `qemux86-64 appliance + live-desktop`（含 OVMF Secure Boot ~150s 登入 smoke，**該 smoke 未接 TPM**）與 `genericx86-64 A/B + live`（略過僅支援 `qemux86-64` 之內建開機 smoke）兩組 `--no-sign` 封裝與 Mac 12/12 SHA-256 回讀；`genericx86-64 live-desktop` 於 ISO 壓縮達 18,900s 限時。 | 清理簽章 tmpfs 與容器、釋回 r4 上 8.5 GiB 舊 v0.6.0 副本、`r4` 獨立回讀 `TERMINATED`。 |
| **Round 3** | `d437c54`（PR #77） | 完成 `genericx86-64 appliance + live-desktop` 封裝與 Mac 6/6 回讀（累計 18/18）；隔離客體於 TP-C1 通過開機驗收並以補測取得無 TPM 態 Node Mesh 5/5，惟 TP-C1 關機等候逾時（由測試器中止 QEMU）且 TP-A 於 Yocto 自建 OVMF 重現 PCR 7／11 全零（定位 **F-06**），隔離主 harness 回傳 **exit 1**（其彙總亦將 TP-C1 列為未完成並漏列已取得的 Node Mesh 子測項）。 | 完整保留診斷日誌，清理簽章 tmpfs 與容器、`r4` 獨立回讀 `TERMINATED`。 |
| **Round 4** | `d437c54`（PR #77） | 唯讀掛載既有 QA WIC、Slot B UKI 與官方 v0.6.0 WIC，不搬移簽章金鑰、不執行 BitBake；改用 Debian trixie OVMF 執行隔離驗收。原始主 harness 在 TP-A 與 TP-C1 驗收命令成功後因等候關機逾時回傳 **exit 1**（並衍生標記後續相依情境未完成）；隨後於同一隔離容器修正序列輸出持續讀取並執行獨立冷啟動續測與關機補測，**實證取得 TP-A/B/C1（含正常關機）/C2/D-compat/E 與加密態 Node Mesh 5/5 全數通過證據**。 | 僅建立單一隔離容器，EXIT trap 清理完成、`r4` 獨立回讀 `TERMINATED`。 |

### 3.3 Round 4 隔離驗收環境與實測結果

- **虛擬化與韌體基準（Debian trixie）**：
  - `ovmf 2025.02-8+deb13u1`、`swtpm 0.7.1-1.5`、`qemu-system-x86 / qemu-utils 1:10.0.13+ds-0+deb13u1`
  - `OVMF_CODE_4M.secboot.fd`（唯讀 pflash）SHA-256：`1a46295574430cfb7f825ee3e4dc64b052acbef08e310377ed7c64cb757a9dc1`
  - `OVMF_VARS_4M.fd`（每客體獨立複製為可寫 pflash）原版 SHA-256：`5d2ac383371b408398accee7ec27c8c09ea5b74a0de0ceea6513388b15be5d1e`

| 驗收情境 | 判定 | 實測關鍵數據與證據 |
| --- | --- | --- |
| **Secure Boot 與 TPM 2.0 量測鏈** | **通過** | 空白 VARS 首次開機由 ESP `.auth` 自動登錄 PK／KEK／db 並自動重啟；EFI `SecureBoot` 屬性為 `1`；`bootctl status` 回報 `TPM2 Support: yes`、`Measured UKI: yes`，`LoaderTpm2ActivePcrBanks` 存在，Slot A SHA-256 PCR 7 與 PCR 11 皆非全零。 |
| **TP-A：首次封存、Handoff 與復原金鑰** | **通過** | 狀態回報 `luks-unlocked`，`/dev/mapper/duduclaw-data` 掛載成功，讀回 TPM2 token 與 recovery slot；`/data/system/recovery-key.pending` 權限 `0:0:600`（未讀取內容）；ESP 搜尋確認無復原金鑰殘留；三份合成安裝精靈 JSON（`oobe_state.json`、`pending-account.json`、`pending-network.json`）逐檔 SHA-256 相符。 |
| **TP-B：同 TPM 雙次冷啟動自動解鎖** | **通過（獨立續測）** | 原始主 harness 於首次關機逾時；後續於同一隔離容器保留已同步之加密磁碟、VARS 與 `swtpm` 狀態並修正序列輸出持續讀取，連續兩次冷啟動皆無人值守自動解鎖；LUKS UUID：`4d570cd1-e6ee-457e-8317-5e51a81667d0`；marker SHA-256：`3f030d08a9130aaaba6deeca72c8db3295e59cadadcee55fc560e6a2e287f299`；根檔案系統為唯讀 `dm-verity`；兩次均正常關機。 |
| **TP-C1：無 TPM 全新磁碟明文相容** | **通過（含關機補測）** | 狀態回報 `plain-fail-open`，可登入且 `/data` 維持 `ext4`、無 TPM 裝置與 LUKS mapper；原始主 harness 初次關機逾時，獨立補測修正序列輸出持續讀取後，QEMU 正常退出（exit code 0）。 |
| **TP-C2：無 TPM 已加密磁碟拒掛載保護** | **通過** | 使用 TP-A 同組已封存磁碟複本移除 TPM 後開機，狀態回報 `luks-present-tpm-absent`，`/data` 未掛載、未建立 mapper；同一 LUKS UUID 可讀，開機前後前 16 MiB header 區域 SHA-256 完全相同（零破壞）。 |
| **TP-D（Compat）：v0.6.0 舊 ext4 資料相容性** | **相容性通過**（正式 OTA 待驗） | 驗證官方 v0.6.0 六分割 WIC SHA-256 相符；將其 ext4 資料分割區與合成 marker 置入帶 TPM 的 `1.89.0` 客體，狀態回報 `plain-legacy-upgrade`；兩次讀回皆維持 ext4、UUID `543dc432-a271-4adc-ac77-566bdd8e8e33`、marker SHA-256 `534a8709ec021d67d8ff688b785755f9918a52e04264c6d92d5380faac6ea008`。 |
| **TP-E：A→B→A 跨槽 Signed PCR 11 解鎖** | **通過（獨立續測）** | 承接獨立續測之同一加密 `/data`、VARS 與 `swtpm` 狀態，僅修改驗收磁碟複本將同批 root／verity 寫入 Slot B 並安裝原樣已簽 Slot B UKI；於 Slot B 與回切 Slot A 後皆自動解鎖同一 LUKS UUID（`4d570cd1-e6ee-457e-8317-5e51a81667d0`），marker 雜湊不變，PCR 7 維持一致且 PCR 11 隨 UKI 變動（詳見下表）。 |

> **實跑執行細節註記（Round 2–4）**：
> - **Round 2**：`qemux86-64` OVMF Secure Boot 約 150 秒登入 smoke **未接 TPM**（僅驗無 TPM 路徑之開機至登入提示）。
> - **Round 3**：隔離主 harness 回傳 **exit 1**；除 TP-A 因 Yocto OVMF 缺 `TPM2_ENABLE` 失敗外，TP-C1 亦於開機驗收通過後發生關機等候逾時而由測試器中止 QEMU，使主 harness 彙總誤將 TP-C1 列為未完成並漏列已於 TP-C1 補測取得之無 TPM 態 Node Mesh 5/5 證據。
> - **Round 4**：原始主 harness 在 TP-A 與 TP-C1 驗收命令成功後皆因等候關機逾時回傳 **exit 1**，並衍生標記後續相依情境未完成／略過；修正序列輸出持續讀取後，於同一隔離容器內以獨立冷啟動續測（`round-4/logs/cold-continuation.log`）與 TP-C1 關機補測（`round-4/logs/tp-c1-poweroff.log`）取得 TP-B 雙次冷啟動與正常關機、TP-C1 正常關機（exit 0）、TP-E（A→B→A）與加密態 Node Mesh 5/5 全數通過之實跑證據。

#### 實測 SHA-256 PCR 7 / PCR 11 雜湊對照表（TP-E：A → B → A）

| SHA-256 PCR | Slot A（首次／基準） | Slot B（切槽） | 回切 Slot A |
| --- | --- | --- | --- |
| **PCR 7**（Secure Boot 策略） | `a23f0dcc9370ef51fabe02f265747d7840fb0202d3c51a84368608853bc73375` | `a23f0dcc9370ef51fabe02f265747d7840fb0202d3c51a84368608853bc73375`（同 A） | `a23f0dcc9370ef51fabe02f265747d7840fb0202d3c51a84368608853bc73375`（同 A） |
| **PCR 11**（UKI 量測） | `5d35c5548fb497eff1a6df39921ca3b8d7cb8bf356b0b5cb4fb98e9c6c8fa17d` | `6e0df9a18a1edfab28daf660937a19cea7dd01bcc91793297671df3cc754aa22` | `5d35c5548fb497eff1a6df39921ca3b8d7cb8bf356b0b5cb4fb98e9c6c8fa17d`（同 A） |

> 上表直接證明 Signed PCR 11 設計目標成立：當 Slot A 切換至 Slot B 時，PCR 11 因 UKI 映像不同而發生預期變更，但因兩顆 UKI 均由同一把 RSA-2048 PCR 政策金鑰簽署 `.pcrsig`，且 Secure Boot 狀態（PCR 7）未遭破壞，TPM 2.0 授權無須重新封存即可無縫解鎖同一份 LUKS2 `/data` 磁區。

### 3.4 加密態 Node Mesh 原語實測（5/5 通過，TP-B 第二次冷啟動）

| 原語編號 | 驗證項目 | Round 4 加密態客體實測結果 |
| --- | --- | --- |
| **NM-1** | `duduclaw-spawnd` socket activation 與 Podman 隔離 | `/run/duduclaw-spawnd/control.sock` 權限 `root:duduclaw 0660`，連線後由 systemd 按需啟動 `duduclaw-spawnd.service`；於 `duduclaw-podman.service` 命名空間檢視該目錄確認被覆寫為 `/systemd/inaccessible/dir`。 |
| **NM-2** | 工作區 `tmpfs` 隔離 | `/run/duduclaw/work` 為 UID/GID 1000、`mode=0700` 之 `tmpfs`，含 `nodev`、`nosuid`、`noexec`。 |
| **NM-3** | `nftables` Outbound WSS 規則 | UID 1000 完成 TLS、HTTP 101 Upgrade 與遮罩訊框（masked frame）回音測試，`nft` 封包追蹤命中 `@node_mesh_peers4`／`@node_mesh_control_ports` 之 `accept` 規則，同時 `input` 鏈維持預設 `drop`。 |
| **NM-4** | `duduclaw-updated` 預設停用 | 確認 `duduclaw-updated` 預設為 disabled 且服務未執行。 |
| **NM-5** | Gateway 委派 cgroup 呼叫 `duduclaw-sysd` | Gateway 主行程位於 `/system.slice/duduclaw-gateway.service/gateway`（`DelegateSubgroup=gateway`），經客體 loopback 認證呼叫 `maintenance.status` RPC 成功並回傳 `ssh_observed_active=false`。 |

### 3.5 出貨產物矩陣（18/18 檔案、全數 `< 2 GiB`）

| 封裝組（`package --no-sign`） | 產出輪次 | 檔案數與 Mac SHA-256 回讀 | 最大單檔（ISO）位元組數 | `< 2 GiB` 邊界餘裕 | 內嵌 WIC 逐位元組比對 |
| --- | --- | --- | --- | --- | --- |
| `qemux86-64` appliance + `live-desktop` | Round 2 | 6/6 相符（5 產物 + manifest） | `2,081,087,488` bytes | 通過（低於上限約 63.3 MiB） | 通過（`zstd -dc \| cmp`） |
| `genericx86-64` A/B + `live` | Round 2 | 6/6 相符（5 產物 + manifest） | `576,716,800` bytes | 通過（低於上限約 1,498.0 MiB） | 通過（`zstd -dc \| cmp`） |
| `genericx86-64` appliance + `live-desktop` | Round 3 | 6/6 相符（5 產物 + manifest） | `2,091,909,120` bytes | 通過（低於上限約 53.0 MiB） | 通過（`zstd -dc \| cmp`） |
| **合計** | — | **18/18 Mac 回讀相符** | 全數 `< 2,147,483,648` bytes | **全數通過** | **3/3 ISO 通過** |

> 註：兩組 `genericx86-64` 封裝（base `live` 與 `live-desktop`）共享部分資產檔名，取用與後續離線發版資產 minisign 完整性簽章時須嚴格依據各自獨立保存之 `manifest.json` 與 `ALL.sha256` 清冊。

---

## 4. 誠實載明未驗證邊界與兩層簽章區隔（Unverified Boundaries）

下列五項邊界**尚未**在本輪隔離虛擬化與靜態驗收中完成實證，發布前或實體機驗收階段須按序補齊：

1. **實體硬體開機、驅動與 iGPU Vulkan 效能（Intel N305 / AMD Ryzen 7 8845HS）**：
   - 目前所有開機與 TPM2-LUKS 測試均於 QEMU + `swtpm` 隔離容器完成，尚未於 Intel N305（`i915` / Mesa ANV）與 AMD Ryzen 7 8845HS（`amdgpu` / Mesa RADV）兩款實體 mini-PC 驗證實際 UEFI Secure Boot Setup Mode 自動登錄、實體離散／fTPM 2.0 PCR 量測、`duduclaw-llama-server.service` iGPU Vulkan layer offload 與推論吞吐、ALSA/PipeWire 音訊、Wi-Fi（含 BE200 `iwlmld` / MT7927）、無螢幕開機、rootless KVM 與 `pni-names` 連續 10 次重開機穩定性。對應驗收程序已整理於 [real-hw-acceptance-checklist-v100.md](./real-hw-acceptance-checklist-v100.md)。
2. **兩層簽章語意區隔與 Live ISO 未具 UEFI PE / UKI Secure Boot 簽章之邊界**：
   - **第一層：UEFI PE / UKI Secure Boot 簽章**（由 `sb-signing.yml` 與 `db.key`/`db.crt` 簽署，供主機 UEFI 韌體與 `systemd-boot` 於開機階段驗證）：僅涵蓋生產 WIC 映像內之 `systemd-boot` 與 Slot A / Slot B / Rescue UKI（`.efi`）。`duduclaw-image-live.bb` 與 `duduclaw-image-live-desktop.bb` 採用 OE-core `image-live.bbclass` 建置，定位為拋棄式安裝媒介，其開機載入之 **`bzImage` 與 `initramfs` 不具備 UEFI PE / UKI Secure Boot 簽章**。
   - **第二層：發版資產 minisign 完整性簽章**（由離線金鑰主機透過 `scripts/release-os.sh sign` 產生 `.minisig`，供使用者下載發版檔案後驗證檔案來源與完整性）：`scripts/release-os.sh sign` 為個別二進位／映像／roothash 資產（`.wic.zst`、`.live-desktop.iso`、`.live.iso` 等 ISO 檔本體，以及 `.slot-b.efi`、`.verity-x86-64.raw`、`.verity-x86-64.roothash`）產出 `.minisig`（搭配獨立 `.sha256`）供下載完整性校驗，不直接簽署 `manifest.json`；任何彙總 `SHA256SUMS` 及其簽章屬發版階段另行執行與驗簽之步驟，並非 `scripts/release-os.sh` 內建自動機制，且本輪尚未執行離線簽章或發布。**即便 Live ISO 檔案本體完成發版資產 minisign 完整性簽章，亦僅保證 ISO 下載檔未被竄改，不會賦予 ISO 內部 `bzImage` UEFI PE / UKI Secure Boot 簽章**，兩層簽章不可混為一談。
   - 因此，若目標實體機已處於 UEFI Secure Boot User Mode 且未載入允許規則，韌體將拒載該 Live USB；於安裝階段雖可先暫停 Secure Boot 以啟動 Live USB 並將 ISO 內嵌之已具備 UEFI PE / UKI Secure Boot 簽章的生產 WIC（`duduclaw-install.wic.zst`）寫入內部 NVMe，但**拔除 USB 後首次由 NVMe 開機若要由 `systemd-boot` 自動登錄 PK／KEK／db 並鎖入 User Mode，UEFI 韌體前提必須處於 Setup Mode（清除既有平台金鑰 PK），而非僅暫停 Secure Boot**。
3. **TP-D 正式端到端簽署 OTA Bundle 升級（待驗項）**：
   - Round 4 僅完成「舊 ext4 資料分割區相容性（TP-D compat）」驗證，證明 `1.89.0` 面對既有 `LABEL=duduclaw-data` ext4 磁區會維持 `plain-legacy-upgrade` 而不誤轉加密或破壞資料。
   - 尚未以正式發版金鑰鏈簽署完整 GA OTA bundle，並從既有 v0.6.0 系統透過正式 `systemd-sysupdate` 更新入口執行端到端線上／離線雙槽升級驗收。
4. **Yocto 自建 OVMF（含 `ovmf_git.bbappend`）重烘複驗（待驗項）**：
   - 本輪已於 `meta-duduclaw/recipes-core/ovmf/ovmf_git.bbappend` 修正 `-D TPM2_ENABLE=TRUE` 並由 `scripts/tests/trust-chain.sh` 單行完整字面靜態守門，惟未啟動 GCP VM 重新執行 `bitbake ovmf` 產出新版 `ovmf.secboot.qcow2` 並複跑 TP-A；下一次雲端建置須核對 `bitbake -e ovmf` 顯示 `-D TPM2_ENABLE=TRUE` 並抽驗 `ovmf.secboot.qcow2` 具非零 PCR 7／11 量測。
5. **離線發版資產 minisign 完整性簽章與對外發布動作（待驗／待放行）**：
   - 三組 18 份產物目前為 `package --no-sign` 驗證暫存狀態（生產 WIC 內部之 UEFI PE / UKI Secure Boot 簽章與 Signed PCR 11 簽章雖已於建置階段完成，但發版檔案本體之 **minisign 完整性簽章**尚未執行）；尚未於離線金鑰主機執行 `scripts/release-os.sh sign`、建立 `v1.0.0` Git tag 或上傳 GitHub Release（須待上述待驗項收斂、實體機驗收與主人明確放行）。
