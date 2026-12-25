# DuDuClaw OS v1.0.0 GA 實體機驗收清單

以同一組 v1.0.0 GA 候選映像（內部 `DISTRO_VERSION` 與平台版本 `1.89.0`，`DISTRO_CODENAME=ga`）分別驗收 **Intel N305** 與 **AMD Ryzen 7 8845HS** 兩台實體 mini-PC。每台主機各填寫一份，逐項標註「通過／失敗／受阻／不適用」，並附上命令輸出、日誌或畫面截圖佐證。

> **目前驗收狀態提醒**：目前僅完成靜態信任鏈核驗與 Debian trixie OVMF + QEMU + `swtpm` 隔離虛擬化主體測試（詳見 [v100-ga-security-audit.md](./v100-ga-security-audit.md)）；**實體機（Intel N305 / AMD Ryzen 7 8845HS）驗收、Yocto 自建 OVMF 重烘複驗、正式端到端簽署 TP-D OTA bundle，以及離線發版資產 minisign 完整性簽章均仍為待驗項**。

---

## 1. 候選版本、產物完整性與設備前置

- [ ] 記錄候選 Git SHA（基準：`d437c545f1935ffb31fa1fcb63e941cd74c524c2` + 本輪收尾提交）、映像檔名、SHA-256、位元組數、建置 kas overlay（含 `sb-signing.yml` 與 `tpm-luks.yml`），以及 OS（`1.0.0`）／平台（`1.89.0`）／核心（Linux `6.18`）版本。
- [ ] 核對三組出貨封裝（`qemux86-64 appliance + live-desktop`、`genericx86-64 A/B + live`、`genericx86-64 appliance + live-desktop`，共 18 份檔案）皆嚴格小於 GitHub Release 單檔 `2 GiB`（`2,147,483,648` bytes）上限，並依各自 `manifest.json` 完成 SHA-256 校驗（以及離線簽章後之**發版資產 minisign 完整性簽章** `.minisig` 驗證；該 minisign 簽章用於校驗下載檔案本體完整性，與開機階段之 UEFI PE / UKI Secure Boot 簽章分屬不同層級）。
- [ ] 記錄受測主機型號、BIOS／UEFI 韌體版本、TPM 2.0 裝置型態（Intel PTT / AMD fTPM / 離散 dTPM）與啟用狀態、Secure Boot 初始狀態、CPU、RAM、NVMe 型號與容量。留存 `lspci -nnk`、`lsusb` 輸出，標記所有 NIC 埠位、顯示輸出、音訊端點與可用序列埠。
- [ ] 準備可完全清空的測試 NVMe、USB 安裝碟、HDMI 螢幕與喇叭、3.5 mm 耳機、可控 WPA2／WPA3 測試 AP，以及第二台同網段驗收電腦。
- [ ] 核對開機後映像設定：`DISTRO_FEATURES` 含 `pni-names`、`/usr/lib/systemd/network/99-default.link` 具備非空 `NamePolicy=`，且 Slot A／Slot B UKI 與 live 開機項目皆維持 `console=tty0` 在前、序列埠在後。

---

## 2. USB `live-desktop` 安裝與 Secure Boot Setup Mode 自動登錄

> **兩層簽章邊界提醒（UEFI PE / UKI Secure Boot 簽章 vs. 發版資產 minisign 完整性簽章）**：`genericx86-64` `live-desktop.iso` 為拋棄式安裝媒介，其開機載入之 `bzImage` 與 `initramfs` **不具備 UEFI PE / UKI Secure Boot 簽章**；即使發版時對 ISO 檔案本體加上 **minisign 完整性簽章**（`.minisig`），該簽章亦僅供使用者校驗 ISO 下載檔案完整性，不具 UEFI Secure Boot 開機驗簽效力。相對地，ISO 內嵌之 `duduclaw-install.wic.zst` 為已具備完整 **UEFI PE / UKI Secure Boot 簽章**與 Signed PCR 11 簽章之生產 A/B 映像。

- [ ] 進入實體主機 UEFI 設定：確認 **TPM 2.0（PTT / fTPM / dTPM）已啟用**，並將 **Secure Boot 切至 Setup Mode**（清除既有廠商 PK／KEK／db 金鑰，或確認允許開機未具 UEFI Secure Boot 簽章之 Live USB 並於安裝後處於 Setup Mode 以觸發自動登錄）。
- [ ] 將通過雜湊核對的 `genericx86-64` `live-desktop.iso` 寫入測試 USB。自 UEFI 啟動菜單進入圖形安裝精靈，記錄開機至精靈時間、HDMI 核心訊息是否可見（具實體序列埠時同步擷取 115200 baud 日誌）。
- [ ] 在安裝精靈核對目標 NVMe 型號與容量後執行寫入，並完成精靈階段的語系、鍵盤、網路與帳號設定（產生 installer handoff JSON：`oobe_state.json`、`pending-account.json`、`pending-network.json`）。
- [ ] 安裝完成後關機並**拔除 USB**，由內部 NVMe 首次開機。確認 `systemd-boot`（`secure-boot-enroll force`）自 ESP `/loader/keys/auto/{PK,KEK,db}.auth` 自動完成 PK／KEK／db 登錄並自動重啟進入 **UEFI User Mode**。
- [ ] 首次正常進入系統後執行以下指令留證：

```sh
bootctl status
od -An -tu1 -j4 -N1 /sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c
lsblk -o NAME,TYPE,FSTYPE,LABEL,PARTLABEL,PARTUUID,MOUNTPOINTS
findmnt -no SOURCE,OPTIONS /
findmnt -no SOURCE,FSTYPE,OPTIONS /data
cat /proc/cmdline
```

- [ ] 確認 `bootctl status` 顯示：Secure Boot 為 `enabled (user)`、`TPM2 Support: yes`、`Measured UKI: yes`，且存在 `LoaderTpm2ActivePcrBanks` EFI 變數；根目錄 `/` 掛載自唯讀 `dm-verity`（`/dev/mapper/duduclaw-vroot`）。
- [ ] 使用發布方準備的未具 UEFI PE / UKI Secure Boot 簽章之拒載測試媒體，確認 UEFI 韌體拒絕啟動並留存畫面，再切回內部 NVMe 正常開機。
- [ ] 使用獨立準備的 `dm-verity` 損壞測試碟驗證校驗失敗會拒絕讀取並中止正常啟動，留存 HDMI／序列埠日誌後還原乾淨測試碟。

---

## 3. TPM2-LUKS（PCR 7 + Signed PCR 11）首次封存與 A/B 跨槽解鎖

### 3.1 首次封存與 Installer Handoff（對照 TP-A）

- [ ] 檢查首次由 NVMe 進系統後的 `/run/duduclaw-tpm-status.json`，確認 `"tpm_present":true` 且 `"mode":"luks-unlocked"`、`"detail":"ok"`。
- [ ] 確認 `/data` 已由 `/dev/mapper/duduclaw-data` 掛載，且底層分割區為 `crypto_LUKS`（LUKS2）；以 `cryptsetup luksDump <data-part>` 留存輸出（**僅檢視 token 與 keyslot 結構，嚴禁印出金鑰內容**），確認同時具備 `systemd-tpm2` token（綁定 PCR 7 與 Signed PCR 11）及 `recovery` keyslot。
- [ ] 核對復原金鑰權限與隔離邊界：
  - `stat -c '%u:%g:%a %s' /data/system/recovery-key.pending` 必須為 `0:0:600` 且檔案非空（**嚴禁 `cat` 印出復原金鑰內容**）。
  - 確認 `/data/system/.enroll-recovery` 已於封存完成後自動清除。
  - 檢查 ESP（`/boot` 或對應掛載點）全域檔名搜尋，確認**不存在任何復原金鑰檔**。
- [ ] 確認安裝精靈寫入之三份 handoff 設定檔（`oobe_state.json`、`pending-account.json`、`pending-network.json`）已正確帶入加密後的 `/data` 且語系／網路／帳號生效；確認 `/run/duduclaw-data-handoff` 暫存目錄已清除。
- [ ] 寫入一份驗證 marker 檔至 `/data` 並記錄其 SHA-256 與 LUKS UUID（`blkid -s UUID -o value <data-part>`）。

### 3.2 連續冷啟動自動解鎖（對照 TP-B）

- [ ] 完整關機斷電（冷開機）連續執行 **2 次**，確認兩次皆於無人值守下自動解鎖 `/dev/mapper/duduclaw-data`、抵達登入／桌面狀態。
- [ ] 兩次冷開機後皆核對：LUKS UUID 不變、`/data` marker 檔 SHA-256 與基準一致、`/` 維持唯讀 `dm-verity`、`/run/duduclaw-tpm-status.json` 為 `luks-unlocked`。

### 3.3 實體 PCR 量測與 A/B 跨槽解鎖（對照 TP-E）

- [ ] 於 Slot A 執行 `tpm2_pcrread sha256:7,11`，記錄 Slot A 基準 SHA-256 PCR 7 與 PCR 11 雜湊（兩者皆不可為全零）。
- [ ] 透過具備 UEFI PE / UKI Secure Boot 簽章與 Signed PCR 11 簽章之 Slot B 候選映像（或正式端到端簽署之 OTA bundle 更新入口）切換至 **Slot B** 開機，重複執行 `tpm2_pcrread sha256:7,11`、`cat /run/duduclaw-tpm-status.json`、`blkid` 與 marker 雜湊核對：
  - **PCR 7** 須與 Slot A **完全一致**。
  - **PCR 11** 須與 Slot A **不同**（反映 Slot B UKI 內容變更）。
  - `/data` 須無須重新封存即**自動解鎖同一 LUKS UUID**，marker 檔與使用者資料完整無損。
- [ ] 自 Slot B **回切至 Slot A** 開機，確認 PCR 7 與 PCR 11 回到 Slot A 基準值，且 `/data` 同樣自動解鎖並保持資料完整。

| 槽位 | 開機成功 | `luks-unlocked` | LUKS UUID 一致 | Marker SHA-256 一致 | SHA-256 PCR 7 | SHA-256 PCR 11 |
| --- | --- | --- | --- | --- | --- | --- |
| Slot A（基準） | | | — | — | | |
| Slot B（切槽） | | | | | | |
| Slot A（回切） | | | | | | |

### 3.4 退化保護與舊資料升級邊界（選測／視硬體 UEFI 支援度）

- [ ] **已加密磁碟停用 TPM 保護（對照 TP-C2）**：若主機 UEFI 支援獨立停用 TPM 2.0，停用後冷開機確認 `/run/duduclaw-tpm-status.json` 回報 `needs-recovery`／`luks-present-tpm-absent`、`/data` 拒絕掛載且不破壞 LUKS header；重新啟用 TPM 後可恢復正常自動解鎖。
- [ ] **既有 v0.6.0 明文 `/data` 升級（對照 TP-D，正式端到端 OTA 仍為待驗項）**：若有 v0.6.0 實體機基準碟與正式端到端簽署之 GA OTA bundle，自正式 `systemd-sysupdate` 更新入口升級至 v1.0.0（`1.89.0`），確認舊有 `LABEL=duduclaw-data` ext4 分割區維持 `plain-legacy-upgrade` 並完整保留既有資料與帳號，不強制覆寫加密。

---

## 4. 顯示、iGPU Vulkan LLM Offload 與音訊

- [ ] 透過 HDMI（及支援時的 DP）進入桌面，核對螢幕解析度與更新率，實測熱拔插後恢復畫面。
- [ ] 以 `lspci -nnk`、`ls -l /dev/dri`、`/sys/class/drm/card*-*/status` 與 `journalctl -k` 確認：
  - **Intel N305** 載入 `i915` 驅動與對應 GuC／HuC 韌體，`/dev/dri/renderD128` 存在。
  - **AMD Ryzen 7 8845HS** 載入 `amdgpu` 驅動與對應韌體，`/dev/dri/renderD128` 存在。
  - 記錄任何遺失韌體或 GPU reset 警告。
- [ ] 啟動出貨版 `duduclaw-llama-server.service` 並載入固定 GGUF 測試模型（依 `docs/guides/ai-runtimes.md` 設定）：
  - 執行 `llama-server --list-devices` 並留存服務日誌，確認 **Intel N305 識別 Mesa ANV**、**AMD Ryzen 7 8845HS 識別 Mesa RADV**。
  - 查詢模型清單並送出固定短 prompt（連續 3 次取中位數），記錄服務 UID、render node、模型名稱、實際 offload 層數（`n_gpu_layers`）、prompt eval 速度（tokens/s）、生成速度（tokens/s）與記憶體／VRAM 佔用。
- [ ] 用 `cat /proc/asound/cards` 與 `wpctl status` 核對 ALSA 與 PipeWire 輸出端點，播放同一段測試音並切換 HDMI、DP（若支援）與 3.5 mm 耳機，確認出聲與音量調節正常；具內建麥克風機種加測錄音回放並記錄 ACP／UCM／SOF 訊息。
- [ ] 實體鍵盤測試密碼欄注音輸入、應用程式頂端視窗定位與 Launcher 焦點；AMD 8845HS 若支援睡眠（S0ix/S3），實測喚醒後畫面、音訊與 TPM2 狀態正常。

---

## 5. Wi-Fi 與無螢幕（Headless）開機

- [ ] 由儀表板掃描並連線至 WPA2 與 WPA3 測試 AP，驗證取得 IP、DNS 解析正常、拔除有線網路後自動改走 Wi-Fi，且重開機自動回連。插回有線後以 `ip route` 核對有線路由優先。
- [ ] 記錄無線網卡 PCI ID、載入驅動、韌體日誌與 `iwctl station <interface> show`；裝配 Intel BE200 時驗證 `iwlmld`，遇 MediaTek MT7927 時記錄精確 PCI/USB ID 與支援現況。
- [ ] 關機後拔除所有 HDMI／DP 線材與顯示模擬器（dummy plug）進行無螢幕冷開機；由第二台電腦確認 Gateway（port `18789`）可連線，確認 `systemctl --failed` 為空且 compositor／kiosk 無持續重啟迴圈；插回螢幕確認畫面與輸入恢復正常。

---

## 6. Node Mesh 原語實體機驗證（加密態 `/data`）

於已完成 TPM2-LUKS 加密解鎖的實體機上逐項驗證 5 項 Node Mesh 原語：

- [ ] **NM-1（`duduclaw-spawnd` socket activation 與 Podman 隔離）**：
  - 確認 `systemctl is-enabled duduclaw-spawnd.socket` 為 `enabled`，`/run/duduclaw-spawnd/control.sock` 權限為 `root:duduclaw 0660`，首次連線可按需喚起 `duduclaw-spawnd.service`。
  - 確認 `/var/lib/duduclaw-spawnd` 係自 `/data/system/spawnd`（`0700 root:root`）以 `bind,nosuid,nodev,noexec` 掛載。
  - 檢查 `duduclaw-podman.service` 掛載命名空間（`nsenter` 或其 `/proc/<pid>/mountinfo`），確認 `/run/duduclaw-spawnd` 遭 `InaccessiblePaths` 隔離為不可存取（`/systemd/inaccessible/dir`）。
- [ ] **NM-2（工作區 `tmpfs`）**：
  - 確認 `findmnt -no SOURCE,FSTYPE,OPTIONS /run/duduclaw/work` 為 `tmpfs`，具 `uid=1000`、`gid=1000`、`mode=0700`、`nodev`、`nosuid`、`noexec`（上限 `size=25%`）。
- [ ] **NM-3（`nftables` Outbound WSS 與預設阻擋）**：
  - 執行 `nft list ruleset`，確認 `inet filter input` 採 `policy drop`，僅開放 `lo`、ICMP/ICMPv6、mDNS（UDP 5353）、Dashboard（TCP `18789`）與動態維護埠集合 `@maintenance_tcp_ports`。
  - 確認 `output` 鏈存在 UID 1000 針對 `@node_mesh_peers4`／`@node_mesh_peers6` 與 `@node_mesh_control_ports`（預設 `443`）之規則，並以 UID 1000 實測對內網可控測試 peer 建立 TLS + WSS（HTTP 101）連線成功。
- [ ] **NM-4（`duduclaw-updated` 預設停用）**：
  - 確認 `duduclaw-updated` 未安裝於出貨 appliance 映像，或服務狀態為 `disabled`／`inactive`。
- [ ] **NM-5（Gateway 委派 cgroup 呼叫 `duduclaw-sysd`）**：
  - 核對 `duduclaw-gateway.service` MainPID 之 `/proc/<pid>/cgroup` 為 `0::/system.slice/duduclaw-gateway.service/gateway`（`DelegateSubgroup=gateway`）。
  - 經認證 loopback 呼叫 `duduclaw-sysd`（例如 `maintenance.status`）確認回應成功且預設 `ssh_observed_active=false`。
  - 負面驗證：以 UID 1000 非 MainPID 行程嘗試連線 `/run/duduclaw/sysd.sock`，確認遭 `sysd` 拒絕（回傳 `unauthorized`）。

---

## 7. Rootless Podman 與 KVM 權限核對

- [ ] 確認 UEFI 已開啟硬體虛擬化（Intel VT-x / AMD SVM）；正常冷開機後執行 `lsmod | grep kvm` 與 `stat -c '%U:%G %a %n' /dev/kvm`，確認 `kvm_intel` 或 `kvm_amd` 自動載入並記錄 `/dev/kvm` 擁有者、群組與權限模式。
- [ ] 核對 `duduclaw-podman.socket` 與 `duduclaw-podman.service` 以 `User=duduclaw`（UID/GID 1000）啟動、`podman info` 回報 `rootless: true`，且服務位於 `DelegateSubgroup=supervisor`。
- [ ] 核對權限最小化與防線：
  - 檢查全系統（唯讀 `/`）具 setuid／setgid 位元之二進位檔，確認僅保留 `newuidmap` 與 `newgidmap`（無多餘 setuid/setgid 或 file capabilities）。
  - 確認 `duduclaw-podman.service` 之 `CapabilityBoundingSet` 僅限 `CAP_SETUID CAP_SETGID CAP_DAC_OVERRIDE CAP_SYS_ADMIN`，且一般 `podman` 行程 `CapEff` 為 `0`。
  - 確認 `nft list chain inet filter duduclaw_podman_egress` 已由 `podman-egress-guard` 載入規則，並實測容器內**無法**透過 loopback 連線至主機監聽埠（如 `127.0.0.1:18789` 或 `127.0.0.1:8080`）。
- [ ] 透過正式入口執行 `duduclaw compat windows-vm setup` 與 `duduclaw compat windows-vm status`，確認客體實質使用 KVM 硬體加速並進入可用狀態；若遇 `/dev/kvm` 或其他裝置權限拒絕，保留原始權限與錯誤日誌評定結果（嚴禁以臨時 `chmod 666` 繞過）。

---

## 8. Maintenance SSH

- [ ] 由第二台電腦確認 port 22 預設拒絕連線（dropbear 停用且 `@maintenance_tcp_ports` 為空）。
- [ ] 由儀表板開啟限時維護視窗並登錄一次性公鑰，核對主機金鑰指紋後以 `duduclaw-maint` 登入，確認進入受限選單並可執行允許之唯讀診斷；確認未登錄公鑰與禁止登入方式皆遭拒絕。
- [ ] 實測「手動關閉」、「時間到期」與「主機重開機」三種收尾情境：確認既有連線立即中斷、無法重連、port 22 自 `nftables` 移除，並核對稽核事件時間與視窗識別碼。

---

## 9. `pni-names` 連續 10 次重開機網卡命名與指紋穩定性

同一台受測主機以固定 `hostname`、固定有線埠接線（雙有線機種兩埠皆接）與固定 Wi-Fi 設定建立基準；連續 10 輪皆於系統與網路服務達同一就緒狀態後採樣，過程中不增減任何外接網路裝置。

```sh
cat /proc/sys/kernel/random/boot_id
hostname
ip -br link
ip -o link show
duduclaw license fingerprint
```

- [ ] 為每張實體 NIC 記錄 MAC、介面名稱（確認符合 `pni-names` 可預測命名，非 `eth0`）、ifindex 與 PCI／USB 路徑，並留存 `udevadm info --query=property --path=/sys/class/net/<interface>`。
- [ ] 連續重開機 **10 次**：確認 10 個 `boot_id` 兩兩相異、所有實體 NIC 介面名稱與硬體對照 **10/10 與基準完全相同**、`duduclaw license fingerprint` **10/10 與基準完全相同**。若發生任何飄移，立即封存首次失敗當下之介面列舉順序、`udevadm` 屬性與核心日誌。

| 項目 | 基準 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Boot ID／證據檔 | | | | | | | | | | | |
| NIC 名稱與對照一致 | — | | | | | | | | | | |
| 授權指紋一致 | — | | | | | | | | | | |

---

## 10. 雙機最終驗收簽核摘要

| 受測機型 | Secure Boot 自動登錄 | TPM2-LUKS（TP-A/B/E） | iGPU Vulkan LLM | Node Mesh 5/5 | Rootless KVM | `pni-names` 10/10 | 總判定 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **Intel N305** | | | | | | | |
| **AMD Ryzen 7 8845HS** | | | | | | | |

> **證據管理與遮蔽規範**：所有原始日誌存放於受控驗收目錄；對外或跨團隊分享驗收報告前，必須遮蔽實體 MAC 位址、完整授權指紋、內網 IP、任何復原金鑰或使用者個資。
