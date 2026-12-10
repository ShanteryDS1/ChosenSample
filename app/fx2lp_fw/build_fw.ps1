#===============================================================================
# Build FX2LP 8051 Slave FIFO firmware (slave_fifo_ep6.hex) using SDCC
# Invokes sdcpp -> sdcc --c1mode -> sdas8051 -> sdld directly so SDCC works
# reliably even when installed in a path containing spaces ("Program Files").
#===============================================================================
$ErrorActionPreference = "Stop"

$sdccRoot = "D:\Program Files\SDCC"
$sdccBin  = Join-Path $sdccRoot "bin"
$fwDir    = $PSScriptRoot
$appDir   = Split-Path -Parent $fwDir
$binDir   = Join-Path $appDir "bin"

if (-not (Test-Path $binDir)) {
    New-Item -ItemType Directory -Path $binDir | Out-Null
}

Push-Location $fwDir
try {
    $incMcs51 = Join-Path $sdccRoot "include\mcs51"
    $incStd   = Join-Path $sdccRoot "include"
    $libSmall = Join-Path $sdccRoot "lib\small"

    # 1. Preprocess
    & "$sdccBin\sdcpp.exe" -nostdinc -Wall -std=c11 -D__SDCC=4_2_0 -D__SDCC_mcs51 -D__SDCC_MODEL_SMALL -isystem $incMcs51 -isystem $incStd "slave_fifo_ep6.c" "slave_fifo_ep6.i"
    if ($LASTEXITCODE -ne 0) { throw "sdcpp failed ($LASTEXITCODE)" }

    # 2. Compile preprocessed C -> 8051 assembly (use raw stdin redirection via cmd)
    & cmd /c "`"$sdccBin\sdcc.exe`" --c1mode -mmcs51 --model-small -o slave_fifo_ep6.asm < slave_fifo_ep6.i"
    if ($LASTEXITCODE -ne 0) { throw "sdcc --c1mode failed ($LASTEXITCODE)" }

    # 3. Assemble -> relocatable object
    & "$sdccBin\sdas8051.exe" -plosgff "slave_fifo_ep6.asm"
    if ($LASTEXITCODE -ne 0) { throw "sdas8051 failed ($LASTEXITCODE)" }

    # 4. Link -> Intel HEX (code @ 0x0000, XRAM @ 0x3C00 for FX2LP 16KB internal RAM)
    $lkScript = @"
-muwx
-i slave_fifo_ep6.ihx
-M
-Y
-X
-b HOME = 0x0000
-b ISEG = 0x0000
-b BSEG = 0x0000
-b XSEG = 0x3c00
-k $libSmall
-l mcs51
-l libsdcc
-l libint
-l liblong
-l libfloat
slave_fifo_ep6.rel
-e
"@
    Set-Content -Path "slave_fifo_ep6.lk" -Value $lkScript -Encoding Ascii
    & "$sdccBin\sdld.exe" -nf "slave_fifo_ep6.lk"
    if ($LASTEXITCODE -ne 0) { throw "sdld failed ($LASTEXITCODE)" }

    Copy-Item -Force "slave_fifo_ep6.ihx" "slave_fifo_ep6.hex"
    Copy-Item -Force "slave_fifo_ep6.hex" (Join-Path $binDir "slave_fifo_ep6.hex")

    # Clean intermediate files
    Remove-Item -ErrorAction SilentlyContinue slave_fifo_ep6.i, slave_fifo_ep6.asm, slave_fifo_ep6.lst, slave_fifo_ep6.map, slave_fifo_ep6.mem, slave_fifo_ep6.rel, slave_fifo_ep6.rst, slave_fifo_ep6.sym, slave_fifo_ep6.lk, slave_fifo_ep6.ihx

    Write-Host "FX2LP firmware built successfully: $(Join-Path $fwDir 'slave_fifo_ep6.hex')"
} finally {
    Pop-Location
}
