# ハードウェア要件とファームウェアガイド（DuDuClaw OS）

> **ステータス：** 最新の公開リリースは **`v0.6.0`**（pre-GA、組み込みプラットフォーム `v1.88.0`、QEMU OVMF 検証済み）、ソースブランチは **`v1.0.0` GA 候補**（組み込みプラットフォーム `v1.89.0`、`DISTRO_VERSION = 1.89.0`、分離 `swtpm` 検証済み・リリース前法務／セキュリティ収束中）を追跡しています。以下の仕様は `duduclaw-genericx86-64` のビルド目標および計画上の要件であり、実機互換性認証ではありません。**Intel N305 および AMD Ryzen 7 8845HS での実機起動・dTPM/fTPM 登録・iGPU Vulkan オフロード性能は実機検証待ちチェックリストとして管理されています。**

## 必須要件

| 項目 | 仕様 | 補足 |
|---|---|---|
| **CPU アーキテクチャ** | **AVX2（`x86-64-v3`）** 対応 x86-64 | Intel Haswell（2013）以降、Intel N100/N200/N305、AMD Excavator（2015）以降および Zen 全世代。**arm64（Apple Silicon、Raspberry Pi、ARM ミニ PC）は非対応です。** |
| **ファームウェア** | 純 **UEFI** | Legacy BIOS / CSM のみの機種は非対応。USB 起動メニューがスキップされる場合は Fast Boot を無効化してください。 |
| **ストレージ** | **SSD / NVMe**（最低 64 GB、推奨 128 GB 以上） | 6 パーティションの A/B + dm-verity 構成で 2 つの OS スロットと verity ハッシュ木および `/data` を保持します。HDD は非推奨です。 |
| **メモリ** | 最低 4 GB、推奨 8 GB、ローカル LLM / Windows VM は 16 GB 以上 | ローカル推論（`llama.cpp`）や KVM 仮想化には追加メモリが必要です。 |

## UEFI・Secure Boot・TPM2-LUKS の境界（Live ISO とインストール後の WIC）

**v1.0.0 GA** では、一時的なインストールメディアとインストール先ディスクの信頼チェーンを明確に分けています：

1. **Live インストーラー ISO（`.live-desktop.iso` / `.live.iso`）**：使い捨ての USB/光学メディア環境は `loader/entries/boot.conf` から**未署名の `bzImage`** を起動し、**Secure Boot キー自動登録を含みません**。USB からインストーラーを起動する際は、ファームウェアで **Secure Boot を無効** にしてください。
2. **インストール先ディスク（内蔵 WIC または単体 `.wic.zst`）**：**UEFI Secure Boot PE 署名済み Slot A/B/レスキュー UKI**、**SHA-256 dm-verity**（`root-a-verity` / `root-b-verity`）、ESP の **`PK`/`KEK`/`db`** 登録ファイル（`secure-boot-enroll force`）、および工場準備条件を満たす `/data` 向け **TPM2-LUKS**（**PCR 7 + Signed PCR 11** バインド、A/B UKI で PCR ポリシー公開鍵を共有し各スロットの PCR 11 測定に署名；既存 ext4 `/data` からのアップグレードは既存フォーマットを維持）を含みます。インストール後に SSD から初回起動する際、ファームウェアを **Setup Mode** にすると自己署名キーが自動登録されます（登録しない場合は Secure Boot 無効のまま利用できます）。
3. **メンテナンス SSH（`duduclaw-maint`）**：デスクトップ版 `duduclaw-image-appliance` **専用**（デフォルト無効、ダッシュボードから都度公開鍵を投入して制限メニューへ接続）。最小ベース版 `duduclaw-image-ab` には含まれません。

## 推奨スペック目安

| 構成 | CPU | メモリ | ストレージ |
|---|---|---|---|
| **最低** | AVX2 対応 x86-64 | 4 GB | 64 GB SSD |
| **推奨** | Intel N100 / N305 または AMD Ryzen 5 | 8 GB | 128 GB SSD |
| **快適（ローカル LLM / KVM）** | AMD Ryzen 7 8845HS | 16 GB 以上 | 256 GB 以上 SSD |

## GPU・オーディオ・ネットワークと実機検証範囲

- **ローカルモデル推論（`llama.cpp`）**：**Vulkan（`GGML_VULKAN=ON`）** を有効化し Intel ANV / AMD RADV に対応、GPU 非搭載環境では x86-64-v3 CPU バックエンドへ自動フォールバックします（QEMU 上で CPU 推論を検証済み。実機 iGPU Vulkan オフロードおよび性能は実機検証待ち）。
- **`genericx86-64` ハードウェア対応**：systemd の予測可能ネットワーク名（`pni-names` / `99-default.link`）、`console=tty0` 優先設定、Intel N305 / AMD Ryzen 7 8845HS 向け HDMI/DP オーディオ、Intel BE200 Wi-Fi 7 カーネルモジュールを含みます。
- **実機検証待ちチェックリスト**：Intel N305 / AMD Ryzen 7 8845HS での UEFI/NVMe 実機インストールと起動、Secure Boot 登録と dTPM/fTPM TPM2-LUKS（PCR 7 + Signed PCR 11）解除、iGPU Vulkan オフロード性能、HDMI/DP オーディオ、Wi-Fi 7、ヘッドレス起動、KVM / Windows VM、デュアルディスプレイ DRM、デスクトップ版メンテナンス SSH（`duduclaw-maint`）、複数回再起動後の NIC 命名安定性。
