# DuDuClaw OS v0.6.0 真機驗收清單

用同一版候選映像分別驗收 Intel N305 與 AMD Ryzen 7 8845HS mini-PC。每台各填一份，記錄通過、失敗、受阻或不適用，並附上原因與證據。QEMU 序列埠 smoke 另行記錄。

## 候選版本與設備

- [ ] 記錄 Git SHA、映像檔名、SHA-256、位元組數、建置 overlay，以及 OS／平台／核心版本。檢查 `appliance`、`live`、`live-desktop` 三種產物及發布檔各自的 2 GiB 上限，依候選版本的發行說明驗證簽章與雜湊。
- [ ] 記錄主機型號、UEFI 版本與 Secure Boot 初始狀態、CPU、RAM、NVMe 型號及容量。保留 `lspci -nnk`、`lsusb` 輸出，標註 NIC 埠位、螢幕、音訊端點及支援的序列埠。
- [ ] 準備可清空的測試 NVMe 和 USB 安裝碟、HDMI 螢幕與喇叭、3.5 mm 耳機、可控的 WPA2／WPA3 測試 AP，以及第二台同網段驗收電腦。
- [ ] 合流建置後核對 `bitbake -e systemd` 的 `PACKAGECONFIG` 含 `pni-names`，實際 rootfs 的 `/usr/lib/systemd/network/99-default.link` 有非空的 `NamePolicy=`。確認兩個 A/B UKI 與兩種 live 開機項目皆以 `console=tty0` 在前，序列埠在後。QEMU smoke 須仍從序列埠辨識開機成功。

## USB live-desktop 安裝與開機信任鏈

- [ ] 將核驗過的 genericx86-64 `live-desktop.iso` 寫入指定 USB。從 UEFI 的 USB 開機項目進入圖形安裝精靈，記錄開機至精靈的時間及 HDMI 是否看得到核心訊息。有實體序列埠時同步擷取 115200 baud 日誌。
- [ ] 在精靈核對目標 NVMe 型號與容量後，安裝到可清空的 NVMe。完成後拔 USB，以 NVMe 開機並登入桌面。核對精靈寫入的語系、鍵盤、網路與帳號設定，重開機確認設定保留。
- [ ] 在專用驗收機依候選映像的 Secure Boot 註冊流程進入 UEFI User Mode。以韌體畫面、`bootctl status` 和開機日誌核對 Secure Boot 已啟用、已選入預期 UKI、註冊流程已結束。使用發布方準備的拒載驗證媒體確認韌體拒絕不受信任的開機檔，保留畫面，再以正式簽章映像重開。
- [ ] 用 `lsblk -o NAME,TYPE,PARTLABEL,PARTUUID,MOUNTPOINTS`、`findmnt -no SOURCE,OPTIONS /`、`findmnt /data`、`cat /proc/cmdline` 與核心日誌核對 A/B 及雜湊分割區、目前開機槽、dm-verity 映射、唯讀 root、可持久寫入的 `/data`。若有正式簽章的候選更新，從正常更新入口切到另一槽，重複檢查並確認 `/data` 保留。
- [ ] 用準備好的 verity 驗收測試碟確認校驗錯誤會拒絕讀取並中止正常啟動，記錄 HDMI、序列埠及可取得的核心日誌。還原乾淨測試碟後確認可正常開機。

## 顯示、Vulkan LLM 與音訊

- [ ] 透過 HDMI 進入桌面，核對螢幕解析度與更新率，測試拔插後恢復畫面。用 `lspci -nnk`、`ls -l /dev/dri`、`/sys/class/drm/card*-*/status` 及核心日誌確認 N305 使用 `i915`、8845HS 使用 `amdgpu`，記錄韌體載入錯誤。
- [ ] 從出貨版的 `duduclaw-llama-server.service` 啟動固定 GGUF 測試模型。依 [AI runtime 指南](../../docs/guides/ai-runtimes.md) 設定模型、查詢模型清單並送出固定短 prompt。記錄服務 UID、render node、模型與層數，保留 `llama-server --list-devices` 與服務日誌，確認 N305 的 ANV／8845HS 的 RADV 實際卸載模型層並回傳推論結果。
- [ ] 用 `cat /proc/asound/cards`、`wpctl status` 核對 ALSA 和 PipeWire 的 HDA 輸出。從桌面播放同一段測試音，切換 HDMI、支援時的 DP 與 3.5 mm，確認各端點實際出聲與音量可調。若機器有內建麥克風，再錄音回放並記錄 ACP、ALSA UCM 或 SOF 遺漏訊息。
- [ ] 用實體鍵盤測試密碼欄注音輸入，並觀察應用程式視窗在頂端的位置與 Launcher 焦點。8845HS 如支援睡眠，喚醒後重查畫面與音訊。

## Wi-Fi 與無螢幕開機

- [ ] 從儀表板掃描並連線至 WPA2、WPA3 測試 AP，確認取得 IP、正常解析 DNS、拔除有線後可走 Wi-Fi，且重新開機會自動連線。插回有線後用 `ip route` 確認可用時優先走有線。記錄 PCI ID、驅動、韌體日誌與 `iwctl station <interface> show`。如裝有 BE200，驗證 `iwlmld`；如遇 MT7927，記錄精確裝置 ID 與支援狀態。
- [ ] 關機後拔掉 HDMI／DP 及顯示轉接器，冷開機。從第二台電腦確認 Gateway 可達，透過可用的序列埠或授權診斷確認系統到達正常服務狀態。記錄 `systemctl --failed`、compositor／kiosk 的 journal 和重啟次數，確認沒有持續重啟。插回螢幕確認可恢復桌面與輸入。

## KVM 與 rootless Podman

- [ ] 確認 UEFI 已開啟 VT-x／SVM。正常冷開機後先看 `lsmod`、`stat /dev/kvm`、核心 journal，確認 `kvm_intel` 或 `kvm_amd` 自動載入並建立裝置。記錄裝置擁有者、群組與模式。
- [ ] 使用出貨的 `duduclaw-podman.socket`，確認服務以 UID 1000 啟動、Podman 回報 rootless。從正式入口 `duduclaw compat windows-vm setup` 完成 Windows VM 設定，再用 `duduclaw compat windows-vm status`、容器及客體開機日誌確認 guest 實際使用 KVM 並進入可用狀態。記錄 `/dev/kvm` 及其他必要裝置的拒絕訊息，以原始權限重現並評定結果。

## Maintenance SSH

- [ ] 從第二台電腦驗證預設關閉。使用儀表板開啟限時維護視窗並登錄一次性公鑰，核對主機金鑰後以 `duduclaw-maint` 登入，確認顯示受限選單且可執行允許的唯讀診斷。使用既定測試帳號核對未註冊金鑰與禁止的登入方式均被拒絕。
- [ ] 驗證手動關閉、到期和重開機三種收尾情境。從第二台電腦確認既有連線中止、不能重新連線，並核對對應稽核事件。記錄視窗識別碼和時間。

## NIC 命名與指紋連續 10 次重開機

同一台主機先用固定 hostname、有線埠及 Wi-Fi 設定建立一份基準。雙有線機種接上兩埠，有 Wi-Fi 的主機保持連線設定啟用。每輪等系統及網路服務到達同一就緒點再採樣，固定介面集合與外接裝置。

```sh
cat /proc/sys/kernel/random/boot_id
hostname
ip -br link
ip -o link show
duduclaw license fingerprint
```

- [ ] 每個實體 NIC 記錄 MAC、介面名與對應 PCI／USB 路徑，保留 `udevadm info --query=property --path=/sys/class/net/<interface>`。記錄 ifindex，供診斷核心列舉順序。
- [ ] 基準完成後連續重開 10 次。每次記錄 boot ID、時間、介面名對照、指紋及結果。10 次 boot ID 各自不同，每張 NIC 的名稱與對應關係、以及 CLI 指紋都須與基準相同。若指紋變動，保留首次失敗當下的介面順序、udev 資料與核心日誌。可預測命名與指紋的 NIC 選取順序要分別核對。

| 項目 | 基準 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Boot ID／證據檔 | | | | | | | | | | | |
| NIC 對照一致 | — | | | | | | | | | | |
| 指紋一致 | — | | | | | | | | | | |

證據放在受控驗收資料夾。分享報告時遮蔽 MAC、完整指紋、IP、金鑰與使用者資料。
