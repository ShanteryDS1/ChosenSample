# ChosenAdcMonitor (FX2LP Windows A/D モニタアプリ)

K01 ボード搭載の Cypress **CY7C68013A (FX2LP)** から USB 2.0 16-bit Slave FIFO（EP6 IN）経由で届く **AD7914（4ch 10-bit）** の A/D 変換データをリアルタイムに受信・可視化する Windows アプリケーションと、対応する FX2LP 用 Slave FIFO ファームウェアです。

---

## 1. 主な機能

- **4ch リアルタイム数値表示（`CH0/AN1` ～ `CH3/AN4`）**
  - 電圧値（`0.000 V` ～ `Vref`、Vref 調整可能・既定 `3.300 V`）
  - 10-bit 生値（10 進数 `0..1023` / 16 進数 `0x000..0x3FF` / `%`）
  - 各チャネルの `Min / Max / Avg` 統計・レベルバー表示
- **4ch リアルタイム波形オシロスコープ**
  - チャネル別 ON/OFF チェックボックス付き・ダブルバッファリングによるちらつき防止描画
- **FX2LP RAM ファームウェア書き込み機能（`FX2LP FW書込`）**
  - K01 ボードは EEPROM 非搭載のため、同梱の `slave_fifo_ep6.hex` を `CyFX2Device.LoadRAM()` で FX2LP 内部 RAM へ直接転送可能
- **CSV ロギング機能（`CSV記録`）**
  - 経過時間および 4ch 生値・電圧値を CSV 出力
- **デモ波形モード（`デモ波形`）**
  - K01 ボード未接続時でも、FPGA Mode 3 と同一の 16-bit パケット形式で UI・デコーダ動作を確認可能

---

## 2. 構成ファイル

```text
app/
├── bin/
│   ├── ChosenAdcMonitor.exe     # ビルド済み Windows 実行ファイル (.NET Framework 4.8)
│   ├── CyUSB.dll                # Cypress CyUSB .NET ライブラリ (v1.2.2.0)
│   └── slave_fifo_ep6.hex       # 同梱 FX2LP Slave FIFO ファームウェア
├── src/
│   ├── Program.cs               # エントリポイント (DPI 対応)
│   ├── MainForm.cs              # メイン GUI (4ch カード・波形・FW 書込・CSV 記録)
│   ├── WaveformPanel.cs         # 4ch リアルタイム波形描画コントロール
│   ├── Fx2UsbClient.cs          # CyUSB.dll ラッパー (PnP 検出・EP6 IN 受信・LoadRAM)
│   └── AdcPacketDecoder.cs      # 16-bit LE Slave FIFO デコーダ・自動同期・統計管理
├── fx2lp_fw/
│   ├── slave_fifo_ep6.c         # FX2LP 8051 Slave FIFO ファームウェアソース (SDCC)
│   ├── build_fw.ps1             # SDCC ビルドスクリプト
│   └── slave_fifo_ep6.hex       # コンパイル済み Intel HEX
├── tests/
│   └── AdcPacketDecoderTests.cs # パケットデコーダ単体テスト
├── lib/CyUSB.dll                # 参照用 CyUSB.dll
├── ChosenAdcMonitor.csproj      # Visual Studio / MSBuild プロジェクトファイル
├── build_app.ps1                # Windows アプリビルドスクリプト (csc.exe)
└── run_tests.ps1                # 単体テスト実行スクリプト
```

---

## 3. 使い方（実機手順）

1. **FPGA 側準備**: `ChosenSample_impl1.bit` / `.jed` を MachXO へ書き込み、DIP スイッチ `SW3[2:1]` を **`ON, ON`（Mode 3: FX2LP Slave FIFO 送信）** に設定します。
2. **USB 接続**: K01 ボードの USB（`CN3`）を PC に接続します（Cypress `CyUSB` / `CyUSB3` ドライバで認識されます）。
3. **アプリ起動**: `app\bin\ChosenAdcMonitor.exe` を起動します。
4. **FX2LP FW 書込**: デバイス一覧に FX2LP（例: `VID:0x04B4 PID:0x8613`）が表示されたら、**「FX2LP FW書込」** を押して `slave_fifo_ep6.hex` を FX2LP RAM へ書き込みます（電源投入ごとに 1 回必要）。
5. **受信開始**: **「受信開始」** を押すと、`EP6 IN (0x86)` から 16-bit A/D ストリームを受信し、4ch の数値と波形がリアルタイム表示されます。

> **ボード未接続での確認**: **「デモ波形」** ボタンを押すと、実機と同一の 16-bit パケットエンコード／デコード経路を通して 4ch 模擬波形が表示されます。

---

## 4. 通信プロトコル（FPGA Mode 3 ↔ FX2LP ↔ Windows）

- **FX2LP 設定（`slave_fifo_ep6.c`）**:
  - `CPUCS = 0x02`: `USB_CLKO` = 12 MHz 出力（FPGA Pin 24）
  - `IFCONFIG = 0xA3`: `USB_IFCLK` = 30 MHz 内部生成出力（FPGA Pin 25）、同期 Slave FIFO
  - `EP6CFG = 0xE0` / `EP6FIFOCFG = 0x0D`: EP6 Bulk IN (`0x86`)、16-bit (`WORDWIDE=1`)、`AUTOIN=1`（High-Speed 512B / Full-Speed 64B）
  - `PINFLAGSAB = 0x0E` / `FIFOPINPOLAR = 0x00`: `FLAGA` (`USB_CTL0`) = EP6 Full Flag Active-Low（空きあり = `1`）
- **16-bit ワード形式（Little-Endian: `FD[7:0]=USB_PB` が下位バイト、`FD[15:8]=USB_PD` が上位バイト）**:
  - `bit[15:14]` = `2'b10`（フレームヘッダ）
  - `bit[13:12]` = チャネル番号 `0..3`（`AN1..AN4`）
  - `bit[11:10]` = `2'b00`（予約 0）
  - `bit[9:0]`   = 10-bit ストレートバイナリ A/D 値（`0..1023`）

---

## 5. 再ビルド・テスト手順

```powershell
cd d:\AntigravityWork\Diamond\ChosenSample\app

# Windows アプリの再ビルド (Windows 標準の .NET Framework 4.8 csc.exe を使用)
powershell -ExecutionPolicy Bypass -File .\build_app.ps1

# デコーダ単体テストの実行
powershell -ExecutionPolicy Bypass -File .\run_tests.ps1

# FX2LP ファームウェアの再ビルド (SDCC を使用)
powershell -ExecutionPolicy Bypass -File .\fx2lp_fw\build_fw.ps1
```
