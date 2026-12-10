#===============================================================================
# Build ChosenAdcMonitor.exe (.NET Framework 4.8 WinForms + Cypress CyUSB.dll)
# Uses Windows built-in 64-bit csc.exe (zero NuGet / Visual Studio required).
#===============================================================================
$ErrorActionPreference = "Stop"

$csc    = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$appDir = $PSScriptRoot
$binDir = Join-Path $appDir "bin"
$libDll = Join-Path $appDir "lib\CyUSB.dll"

if (-not (Test-Path $csc)) {
    Write-Error "C# compiler not found: $csc"
    exit 1
}
if (-not (Test-Path $libDll)) {
    Write-Error "CyUSB.dll not found: $libDll"
    exit 1
}
if (-not (Test-Path $binDir)) {
    New-Item -ItemType Directory -Path $binDir | Out-Null
}

$outExe = Join-Path $binDir "ChosenAdcMonitor.exe"

$sources = @(
    (Join-Path $appDir "src\Program.cs"),
    (Join-Path $appDir "src\AdcPacketDecoder.cs"),
    (Join-Path $appDir "src\Fx2UsbClient.cs"),
    (Join-Path $appDir "src\WaveformPanel.cs"),
    (Join-Path $appDir "src\MainForm.cs")
)

Write-Host "Compiling ChosenAdcMonitor.exe..."
& $csc /nologo /target:winexe /platform:anycpu /optimize+ /warn:4 `
    /out:$outExe `
    /r:System.dll `
    /r:System.Drawing.dll `
    /r:System.Windows.Forms.dll `
    /r:$libDll `
    @sources

if ($LASTEXITCODE -ne 0) {
    Write-Error "C# build failed with exit code $LASTEXITCODE"
    exit $LASTEXITCODE
}

# Stage runtime dependencies next to the executable
Copy-Item -Force $libDll (Join-Path $binDir "CyUSB.dll")
$fwHex = Join-Path $appDir "fx2lp_fw\slave_fifo_ep6.hex"
if (Test-Path $fwHex) {
    Copy-Item -Force $fwHex (Join-Path $binDir "slave_fifo_ep6.hex")
}

Write-Host "Build succeeded: $outExe"
