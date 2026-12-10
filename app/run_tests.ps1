#===============================================================================
# Compile and run AdcPacketDecoder unit tests
#===============================================================================
$ErrorActionPreference = "Stop"

$csc    = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$appDir = $PSScriptRoot
$tmpExe = Join-Path $appDir "tests\AdcPacketDecoderTests.exe"

& $csc /nologo /target:exe /optimize+ /warn:4 `
    /out:$tmpExe `
    (Join-Path $appDir "src\AdcPacketDecoder.cs") `
    (Join-Path $appDir "tests\AdcPacketDecoderTests.cs")

if ($LASTEXITCODE -ne 0) {
    Write-Error "Test compilation failed ($LASTEXITCODE)"
    exit $LASTEXITCODE
}

try {
    & $tmpExe
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Unit tests failed ($LASTEXITCODE)"
        exit $LASTEXITCODE
    }
} finally {
    Remove-Item -ErrorAction SilentlyContinue $tmpExe
}
