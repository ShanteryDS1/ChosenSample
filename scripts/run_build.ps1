#===============================================================================
# PowerShell wrapper for Lattice Diamond 3.12 CUI build (ChosenSample)
# Usage:
#   .\scripts\run_build.ps1            # Build existing ChosenSample.ldf
#   .\scripts\run_build.ps1 -Recreate  # Recreate ChosenSample.ldf then build
#===============================================================================
param(
    [switch]$Recreate
)

$ErrorActionPreference = "Stop"

$env:DIAMOND_DIR = "D:\lscc\diamond\3.12"
$env:FOUNDRY     = "$env:DIAMOND_DIR\ispfpga"
$env:PATH        = "$env:DIAMOND_DIR\bin\nt64;$env:DIAMOND_DIR\ispfpga\bin\nt64;$env:PATH"

$prjDir  = Split-Path -Parent $PSScriptRoot
$implDir = Join-Path $prjDir "impl1"
if (-not (Test-Path $implDir)) {
    New-Item -ItemType Directory -Path $implDir | Out-Null
}

Push-Location $prjDir
try {
    $ldfPath = Join-Path $prjDir "ChosenSample.ldf"
    if ($Recreate -or (-not (Test-Path $ldfPath))) {
        Write-Host "Creating ChosenSample.ldf via pnmainc.exe..."
        & "$env:DIAMOND_DIR\bin\nt64\pnmainc.exe" "scripts/create_prj.tcl"
        if ($LASTEXITCODE -ne 0) {
            Write-Error "Project creation failed with exit code $LASTEXITCODE"
            exit $LASTEXITCODE
        }
    }

    $logFile = Join-Path $implDir "build_cli.log"
    Write-Host "Running Diamond CUI build -> $logFile"
    & "$env:DIAMOND_DIR\bin\nt64\pnmainc.exe" "scripts/build.tcl" 2>&1 | Tee-Object -FilePath $logFile
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Diamond build failed with exit code $LASTEXITCODE"
        exit $LASTEXITCODE
    }

    # Verify expected output artifacts exist
    $expected = @(
        "impl1\ChosenSample_impl1.mrp",
        "impl1\ChosenSample_impl1.par",
        "impl1\ChosenSample_impl1.twr",
        "impl1\ChosenSample_impl1.bit",
        "impl1\ChosenSample_impl1.jed"
    )
    foreach ($rel in $expected) {
        $full = Join-Path $prjDir $rel
        if (-not (Test-Path $full)) {
            Write-Error "Expected build output missing: $rel"
            exit 1
        }
    }
    Write-Host "All expected build artifacts verified."
} finally {
    Pop-Location
}
