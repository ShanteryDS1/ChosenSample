# ChosenSample (K01 ボード 周辺ハードウェア サンプルプロジェクト)

Lattice MachXO 搭載 **K01（「挑戦」）ボード** の周辺ハードウェアを一通り活用・検証できる Lattice Diamond 3.12 サンプルプロジェクトです。  
CUI（`pnmainc.exe`）による再現可能なビルドと、Lattice Diamond GUI（`ChosenSample.ldf`）からの直接参照・操作の両方に対応しています。

---

## 1. ターゲットハードウェア仕様

| 項目 | 仕様 |
| --- | --- |
| ボード名 | K01（Rev 1） |
| ターゲット FPGA (U1) | `LCMXO1200C-3T100C`（回路図記載の鉛フリー OPN: `LCMXO1200C-3TN100C`、TQFP100、Speed Grade 3、Commercial） |
| 合成ツール | Lattice Synthesis Engine (`lse`) |
| トップモジュール | `chosen_sample_top` |
| システムクロック | `USB_CLKO`（Pin 24、U2 `CY7C68013A` 出力、パワーオン時デフォルト 12 MHz / 最大 48 MHz） |
| USB Slave FIFO クロック | `USB_IFCLK`（Pin 25、U2 `CY7C68013A` 出力、30 / 48 MHz） |
| グローバルリセット | `USB_RESET2`（Pin 8 `GSRN`、`SW1` タクトスイッチ + RC パワーオンリセット、Active-Low） |
| I/O 電圧 | Bank 0, 1, 2, 3, 5, 6, 7 = 3.3 V（`LVCMOS33`）※ Bank 4 は `JTAG_VCC`（本サンプル未使用） |

### 搭載周辺ハードウェアと本サンプルでの活用内容

1. **4ch 10-bit SPI ADC（`U5`: `AD7914BRUZ` + `U4`: `UPC451G2` 入力バッファ）**
   - `CN2` のアナログ入力 `AN1`～`AN4`（`VR1`～`VR4` でゲイン調整）を連続ラウンドロビン変換（SCLK = 1 MHz @ 12 MHz `USB_CLKO`、0～`REFIN` = 0～3.3 V、ストレートバイナリ出力）。
   - パワーオン後 2 回のダミー変換を実施し、DOUT 内のチャネルタグを用いて 4 チャネル分の 10-bit データを更新。
2. **4ch 絶縁フォトカプラ出力（`PC1`: `TLP281-4` → `CN2` `PC0`～`PC3`）**
   - `CH0`～`CH3`（Active-High、560 Ω 直列制限抵抗で約 5.9 mA 駆動）を動作モードに応じて「コンパレータ出力」「8-bit PWM 駆動（約 976 Hz）」「チェイサ / 手動カウンタ」「USB ステータス」として制御。
3. **4-bit DIP スイッチ（`SW3`: `A6S-4104-H` + `RN1` 10 kΩ プルアップ）**
   - チャタリング除去後に内部で Active-High 化（ON = `1`, OFF = `0`）。動作モード（`SW3[1:0]`）とモニタチャネル / オプション（`SW3[3:2]`）を選択。
4. **ユーザープッシュボタン（`SW2`: `B3FS-1000`）**
   - チャタリング除去＋立ち上がりエッジ 1 クロックパルス生成。各モードでしきい値切替・PWM ホールド・手動ステップ・USB `PKTEND#` 発行に使用。
5. **40-pin 拡張コネクタ デジタル出力（`CN2`: `LPT_1`～`LPT_16`）**
   - ADC 変換値（10-bit）・選択チャネル・動作状態・1 Hz ハートビートをリアルタイム出力（ロジックアナライザ / LED 基板での即時確認用）。
6. **USB 2.0 マイコン（`U2`: `CY7C68013A-56PVXC` / FX2LP）**
   - Mode 3 選択時のみ 16-bit Slave FIFO（EP6 IN）へ ADC データを送信（`usb_clko` ↔ `usb_ifclk` 間はトグルハンドシェイク CDC で非同期クロック対応）。
   - Mode 0～2 では `USB_PB` / `USB_PD` をハイインピーダンス（High-Z）、制御信号をすべて非アクティブ HIGH に保ち、FX2LP 側のバス競合を防止。

---

## 2. 動作モード一覧（`SW3` DIP スイッチ設定）

`SW3` は ON 側で `1`、OFF 側で `0` として扱われます（ビット対応: `SW3-1` = `dip_sw[0]`、`SW3-2` = `dip_sw[1]`、`SW3-3` = `dip_sw[2]`、`SW3-4` = `dip_sw[3]`）。

| Mode (`SW3[2:1]`) | 動作名 | `CH0`～`CH3`（フォトカプラ）出力 | `SW2` ボタン動作 | `LPT_1`～`LPT_16` (`lpt_out[15:0]`) 出力 |
| :---: | --- | --- | --- | --- |
| `2'b00` | **ADC コンパレータ** | `AN1`～`AN4` ≥ しきい値で ON | しきい値を循環切替（`512` → `768` → `256` → `128`） | `[15]`: 1 Hz HB、`[14]`: SW2、`[13:12]`: しきい値番号、`[11:10]`: 選択 ch (`SW3[4:3]`)、`[9:0]`: 選択 ch の 10-bit ADC 値 |
| `2'b01` | **ADC → 4ch PWM 駆動** | `AN1`～`AN4` 上位 8-bit に比例した約 976 Hz PWM | PWM デューティのホールド / 解除をトグル | `[15]`: 1 Hz HB、`[14]`: SW2、`[13]`: 0、`[12]`: ホールド状態、`[11:10]`: 選択 ch (`SW3[4:3]`)、`[9:0]`: 選択 ch の 10-bit ADC 値 |
| `2'b10` | **単体診断（ベンチテスト）** | `SW3-3 = OFF`: 4 Hz ワンホットチェイサ<br>`SW3-3 = ON`: 4-bit 手動カウンタ | `SW3-3 = OFF`: 一時停止 / 再開<br>`SW3-3 = ON`: カウンタ +1 | `[15]`: 1 Hz HB、`[14]`: SW2、`[13:10]`: `dip_sw[3:0]`、`[9:8]`: 状態、`[7:0]`: パターン複製 |
| `2'b11` | **FX2LP Slave FIFO 送信** | `{tx_active, FLAGA, adc_tog, 1 Hz HB}` | `PKTEND#` 短パケット確定パルス発行 | 直近送信 16-bit ワード `{2'b10, ch[1:0], 2'b00, adc_val[9:0]}` |

---

## 3. ピン割り当て表（`ChosenSample.lpf`）

| ポート名 | 回路図ネット名 | Pin | 方向 | 規格 / 備考 |
| --- | --- | :---: | :---: | --- |
| `usb_clko` | `USB_CLKO` | 24 | IN | `LVCMOS33` (U2 `CLKOUT`, 12 MHz 既定) |
| `usb_ifclk` | `USB_IFCLK` | 25 | IN | `LVCMOS33` (U2 `IFCLK`, 30/48 MHz) |
| `usb_reset2_n` | `USB_RESET2` | 8 | IN | `LVCMOS33` (`GSRN`, SW1 Active-Low) |
| `sw2_n` | `SW2` | 14 | IN | `LVCMOS33` (外部プルアップ, Active-Low) |
| `dip_sw_n[3:0]` | `XO_M4_IDC23`, `XO_M5_IDC22`, `XO_K4_IDC21`, `XO_K5_IDC20` | 19, 21, 22, 23 | IN | `LVCMOS33` (`SW3` 4..1, `RN1` 10 kΩ プルアップ) |
| `adc_sclk` / `adc_din` / `adc_dout` / `adc_cs_n` | `SCLK` / `DIN` / `DOUT` / `CS#` | 30 / 31 / 32 / 37 | OUT / OUT / IN / OUT | `LVCMOS33` (U5 `AD7914BRUZ`) |
| `ch_out[3:0]` | `CH3`, `CH2`, `CH1`, `CH0` | 18, 16, 15, 13 | OUT | `LVCMOS33`, `DRIVE=12` (PC1 `TLP281-4`) |
| `lpt_out[0..8]` | `LPT_1`～`LPT_9` | 12, 11, 10, 7, 5, 4, 3, 2, 1 | OUT | `LVCMOS33`, `DRIVE=8` (CN2) |
| `lpt_out[9..15]` | `LPT_10`～`LPT_16` | 99, 98, 97, 96, 95, 93, 92 | OUT | `LVCMOS33`, `DRIVE=8` (CN2) |
| `usb_ctl0` | `USB_CTL0` (`FLAGA`) | 77 | IN | `LVCMOS33`, `PULLMODE=DOWN` |
| `usb_rdy0` / `usb_rdy1` | `USB_RDY0` (`SLRD#`) / `USB_RDY1` (`SLWR#`) | 52 / 51 | OUT | `LVCMOS33` |
| `usb_pa2,4,5,6,7` | `SLOE#`, `FIFOADR0`, `FIFOADR1`, `PKTEND#`, `SLCS#` | 71, 68, 67, 65, 64 | OUT | `LVCMOS33` |
| `usb_pb[7:0]` | `USB_PB7`～`USB_PB0` (`FD[7:0]`) | 78, 79, 81, 82, 84, 85, 86, 87 | INOUT | `LVCMOS33` (Mode 0～2 は High-Z) |
| `usb_pd[7:0]` | `USB_PD7`～`USB_PD0` (`FD[15:8]`) | 53, 54, 55, 57, 58, 60, 61, 62 | INOUT | `LVCMOS33` (Mode 0～2 は High-Z) |

> **ハードウェア上の注意**: Bank 4（Pin 39～49）は `CN1`（外部ターゲット JTAG）に接続されており、`VCCIO4` は `JTAG_VCC` に接続されています。特に **Pin 39 (`PB7B`) は `JTAG_VCC` に直結されているため、出力ピンとして駆動しないよう注意してください**（本プロジェクトでは Bank 4 を未使用・High-Z としています）。

---

## 4. ディレクトリ構成

```text
ChosenSample/
├── ChosenSample.ldf          # Lattice Diamond プロジェクトファイル（GUI 対応）
├── ChosenSample.lpf          # ピン配置・I/O 規格・タイミング制約
├── rtl/
│   ├── chosen_sample_top.v   # トップモジュール
│   ├── rst_sync.v            # リセット同期化（非同期アサート / 同期デアサート）
│   ├── sw_debounce.v         # SW2 / SW3 デバウンサ
│   ├── ad7914_ctrl.v         # AD7914BRUZ 4ch 10-bit SPI ADC コントローラ
│   ├── pwm_gen_4ch.v         # 4ch 8-bit PWM ジェネレータ
│   └── fx2_slave_fifo_tx.v   # CY7C68013A 16-bit Slave FIFO 送信＋CDC
├── sim/
│   ├── tb_chosen_sample.v    # 自己チェック機能付きテストベンチ（AD7914 / FX2LP モデル内蔵）
│   ├── run_sim.do            # ModelSim Lattice Edition バッチ実行スクリプト
│   └── run_sim.ps1           # シミュレーション実行ラッパー
├── scripts/
│   ├── create_prj.tcl        # ChosenSample.ldf 自動生成スクリプト
│   ├── build.tcl             # Synthesis ～ Bitgen/Jedecgen 自動ビルドスクリプト
│   └── run_build.ps1         # Diamond CUI ビルド実行ラッパー
├── impl1/                    # ビルド生成物（レポート・.bit・.jed）
├── app/                      # FX2LP 側 Windows A/D モニタアプリ & FX2LP ファームウェア
│   ├── bin/
│   │   ├── ChosenAdcMonitor.exe  # ビルド済み Windows 実行ファイル (.NET Framework 4.8)
│   │   ├── CyUSB.dll             # Cypress CyUSB .NET ライブラリ (v1.2.2.0)
│   │   └── slave_fifo_ep6.hex    # 同梱 FX2LP Slave FIFO ファームウェア
│   ├── src/
│   │   ├── Program.cs            # エントリポイント (DPI 対応)
│   │   ├── MainForm.cs           # メイン GUI (4ch カード・波形・FW 書込・CSV 記録・デモ)
│   │   ├── WaveformPanel.cs      # 4ch リアルタイム波形オシロスコープ描画
│   │   ├── Fx2UsbClient.cs       # CyUSB.dll ラッパー (PnP 検出・EP6 IN 受信・LoadRAM)
│   │   └── AdcPacketDecoder.cs   # 16-bit LE Slave FIFO デコーダ・自動同期・統計管理
│   ├── fx2lp_fw/
│   │   ├── slave_fifo_ep6.c      # FX2LP 8051 Slave FIFO ファームウェアソース (SDCC)
│   │   ├── build_fw.ps1          # SDCC ビルドスクリプト
│   │   └── slave_fifo_ep6.hex    # コンパイル済み Intel HEX
│   ├── tests/
│   │   └── AdcPacketDecoderTests.cs # パケットデコーダ単体テスト
│   ├── lib/CyUSB.dll             # 参照用 CyUSB.dll
│   ├── ChosenAdcMonitor.csproj   # Visual Studio / MSBuild プロジェクトファイル
│   ├── build_app.ps1             # Windows アプリビルドスクリプト (csc.exe)
│   ├── run_tests.ps1             # デコーダ単体テスト実行スクリプト
│   └── README.md                 # アプリ単体ドキュメント
└── README.md                 # 本ドキュメント
```

---

## 5. ビルドおよびシミュレーション手順

### 5.1 機能シミュレーション（ModelSim Lattice FPGA Edition）

```powershell
cd d:\AntigravityWork\Diamond\ChosenSample
powershell -ExecutionPolicy Bypass -File .\sim\run_sim.ps1
```

Mode 0～3 すべてについて、`AD7914BRUZ` SPI 通信・コンパレータ・PWM デューティ比・単体診断モード・`CY7C68013A` Slave FIFO 非同期クロック転送・High-Z 開放を自動検証し、`ALL TESTS PASSED (0 errors)` を出力します。

### 5.2 CUI フルビルド（Lattice Diamond 3.12）

```powershell
cd d:\AntigravityWork\Diamond\ChosenSample
# 既存 .ldf をビルド
powershell -ExecutionPolicy Bypass -File .\scripts\run_build.ps1

# .ldf から再生成してビルド
powershell -ExecutionPolicy Bypass -File .\scripts\run_build.ps1 -Recreate
```

ビルド完了後、`impl1\ChosenSample_impl1.bit` および `impl1\ChosenSample_impl1.jed` が生成されます。`CN4`（`XO_JTAG` 10-pin）経由で Diamond Programmer から書き込んでください。

### 5.3 GUI からの利用

Lattice Diamond GUI（`D:\lscc\diamond\3.12\bin\nt64\pnmain.exe`）で `ChosenSample.ldf` を開くと、ソース階層・LPF ピン配置・ビルド結果レポートをそのまま参照できます。

---

## 6. FX2LP 側 Windows A/D モニタアプリ & FX2LP ファームウェア（`app/`）

FPGA を **Mode 3（`SW3[2:1] = ON, ON`）** で動作させた際に、`CY7C68013A`（FX2LP）の 16-bit Slave FIFO（EP6 IN）経由で PC へ届く 4ch 10-bit A/D データをリアルタイム表示する Windows GUI アプリケーションと、対応する FX2LP 8051 ファームウェアを `app/` に同梱しています。

### 6.1 アプリの主な機能（`ChosenAdcMonitor.exe`）

- **4ch リアルタイム数値表示（`CH0/AN1` ～ `CH3/AN4`）**: 電圧値（`0.000 V` ～ `Vref`、既定 `3.300 V`、UI 上で変更可）、10-bit 生値（10 進 `0..1023` / 16 進 `0x000..0x3FF` / `%`）、`Min / Max / Avg` 統計、レベルバー
- **4ch リアルタイム波形オシロスコープ**: GDI+ ダブルバッファリングによるちらつき防止描画、チャネル別表示 ON/OFF チェックボックス
- **FX2LP RAM ファームウェア書き込み（`FX2LP FW書込`）**: K01 ボードは EEPROM 非搭載のため、同梱の `slave_fifo_ep6.hex` を `CyFX2Device.LoadRAM()` 経由で FX2LP 内部 RAM へワンクリック転送可能
- **CSV ロギング（`CSV記録`）**: 経過時間および 4ch の生値・電圧値を CSV ファイルへ保存
- **デモ波形モード（`デモ波形`）**: K01 ボード未接続時でも、FPGA Mode 3 と同一の 16-bit パケット形式で模擬入力して UI・デコーダ動作を確認可能

### 6.2 USB Slave FIFO 通信仕様（FPGA Mode 3 ↔ FX2LP ↔ Windows）

- **FX2LP ファームウェア設定（`app/fx2lp_fw/slave_fifo_ep6.c`）**:
  - `USBCS.RENUM = 0`（デフォルト `VID:0x04B4 / PID:0x8613` のまま再列挙せず CyUSB ドライバで即利用、`AltIntfc = 1` で EP6 Bulk IN `0x86` を使用）
  - `CPUCS = 0x02`: `USB_CLKO` = 12 MHz 出力（FPGA Pin 24）
  - `IFCONFIG = 0xA3`: `USB_IFCLK` = 30 MHz 内部生成出力（FPGA Pin 25）、同期 Slave FIFO モード
  - `PORTACFG = 0x00` / `FIFOPINPOLAR = 0x00`: `SLCS#`, `SLWR#`, `SLRD#`, `SLOE#`, `PKTEND#`, `FLAGA` すべて Active-Low
  - `PINFLAGSAB = 0x0E`: `FLAGA`（`USB_CTL0` / FPGA Pin 77）= EP6 Full Flag（空きあり = `1`、満杯 = `0`）
  - `EP6CFG = 0xE0` / `EP6FIFOCFG = 0x0D`: EP6 Bulk IN、16-bit（`WORDWIDE = 1`）、`AUTOIN = 1`（High-Speed 512B / Full-Speed 64B 自動切替）
- **16-bit ワード形式（Little-Endian: 下位バイト `FD[7:0] = USB_PB` → 上位バイト `FD[15:8] = USB_PD`）**:
  - `bit[15:14]` = `2'b10`（フレームヘッダ）
  - `bit[13:12]` = チャネル番号 `0..3`（`AN1..AN4`）
  - `bit[11:10]` = `2'b00`（予約 0）
  - `bit[9:0]` = 10-bit ストレートバイナリ A/D 変換値（`0..1023`）

### 6.3 実行手順

1. **実機で使う場合**:
   1. `impl1\ChosenSample_impl1.bit` または `.jed` を FPGA へ書き込み、`SW3[2:1]` を **Mode 3（ON, ON）** に設定します。
   2. K01 ボードの USB（`CN3`）を PC に接続します（Cypress `CyUSB` / `CyUSB3` ドライバを使用）。
   3. `app\bin\ChosenAdcMonitor.exe` を起動し、**「FX2LP FW書込」** → **「受信開始」** の順に操作します（電源投入ごとに FW 書込が 1 回必要）。
2. **ボード未接続で動作確認する場合**:
   - `app\bin\ChosenAdcMonitor.exe` を起動し、**「デモ波形」** ボタンを押すと 4ch 模擬波形と数値・統計が表示されます。

### 6.4 アプリ・FX2LP ファームウェアの再ビルドと単体テスト

```powershell
cd d:\AntigravityWork\Diamond\ChosenSample\app

# Windows アプリの再ビルド (.NET Framework 4.8 標準の csc.exe を使用)
powershell -ExecutionPolicy Bypass -File .\build_app.ps1

# パケットデコーダ単体テストの実行
powershell -ExecutionPolicy Bypass -File .\run_tests.ps1

# FX2LP ファームウェアの再ビルド (SDCC を使用)
powershell -ExecutionPolicy Bypass -File .\fx2lp_fw\build_fw.ps1
```

---

## 7. ビルド・検証結果（実績）

### 7.1 FPGA ビルド・シミュレーション結果

| 項目 | 結果 |
| --- | --- |
| ModelSim 機能検証 (`sim/run_sim.ps1`) | コンパイルエラー 0・警告 0 / Mode 0～3 全テスト **`ALL TESTS PASSED (0 errors)`** |
| Synthesis (`lse`) | エラー 0、ラッチ推論 0、ビット幅不一致 0 |
| Map (`ChosenSample_impl1.mrp`) | エラー 0、警告 0 / LUT4: **328 / 1200 (27%)**、Register: **357 / 1200 (30%)**、SLICE: **201 / 600 (34%)**、PIO: **56 / 73 (77%)**（56/56 ピンロック済） |
| PAR (`ChosenSample_impl1.par`) | `All signals are completely routed.`（1624 / 1624 配線、未配線 0） |
| Timing (`ChosenSample_impl1.twr`) | Setup エラー **0** / Hold エラー **0**（48 MHz 制約に対し `usb_clko` Fmax = **85.35 MHz**、`usb_ifclk` Fmax = **127.05 MHz**、Worst Setup Slack = **+9.116 ns**、Worst Hold Slack = **+0.273 ns**） |
| Export (`Bitgen` + `ddtcmd`) | DRC エラー 0・警告 0、`impl1/ChosenSample_impl1.bit` および `impl1/ChosenSample_impl1.jed` 生成確認済 |

### 7.2 Windows アプリ・FX2LP ファームウェア検証結果

| 項目 | 結果 |
| --- | --- |
| FX2LP FW ビルド (`app/fx2lp_fw/build_fw.ps1`) | SDCC 4.2.0 コンパイル・リンク成功、`slave_fifo_ep6.hex` 生成確認済 |
| Windows アプリビルド (`app/build_app.ps1`) | `.NET Framework 4.8 csc.exe /warn:4` エラー 0・警告 0、`app/bin/ChosenAdcMonitor.exe` 生成および `CyUSB.dll` 起動スモークテスト正常完了 |
| デコーダ単体テスト (`app/run_tests.ps1`) | 16-bit LE エンコード/デコード、奇数バイト境界分割、1 バイトずれ自動再同期、統計・波形バッファの **全テスト PASS（0 errors）** |
