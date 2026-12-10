#===============================================================================
# PowerShell wrapper for ModelSim Lattice FPGA Edition CUI simulation
#===============================================================================
$ErrorActionPreference = "Stop"

$msimBin = "D:\lscc\diamond\3.12\modeltech\win32loem"
$simDir  = $PSScriptRoot

Push-Location $simDir
try {
    & "$msimBin\vsim.exe" -c -do "run_sim.do"
    if ($LASTEXITCODE -ne 0) {
        Write-Error "ModelSim exited with code $LASTEXITCODE"
        exit $LASTEXITCODE
    }
} finally {
    Pop-Location
}
