<#
.SYNOPSIS
    Run the headless COMSOL (.mph) -> HDF5 (.h5) exporter using COMSOL's bundled OpenJDK JRE
    strictly for this MATLAB process (leaving MATLAB's global default jenv untouched).

.PARAMETER ModelFile
    Optional path to the COMSOL .mph file. When omitted, uses the default inside run_export_comsol_h5.m.

.PARAMETER OutputH5
    Optional path to the output .h5 file.

.PARAMETER ComsolPath
    Optional COMSOL Multiphysics root directory (auto-detected if omitted).

.PARAMETER MatlabCmd
    Optional custom MATLAB expression to execute inside this scoped MATLAB_JAVA session
    (overrides the default run_export_comsol_h5 call).

.EXAMPLE
    .\Codebase\ASSTEROID\scripts\pipeline\run_export_comsol_h5.ps1

.EXAMPLE
    .\Codebase\ASSTEROID\scripts\pipeline\run_export_comsol_h5.ps1 -MatlabCmd "inspectComsolModel('D:\~Projects\COMSOL\SERS\Hexagonal Lattice\Hexagonal Lattice SERS Sphere.mph')"
#>
[CmdletBinding()]
param(
    [string]$ModelFile = "",
    [string]$OutputH5 = "",
    [string]$ComsolPath = "",
    [string]$MatlabCmd = ""
)

$ErrorActionPreference = "Stop"

# Auto-detect COMSOL Multiphysics root and its bundled OpenJDK JRE
function Resolve-ComsolJre {
    param([string]$ExplicitRoot)
    $candidates = @()
    if ($ExplicitRoot) {
        $candidates += (Join-Path $ExplicitRoot "java\win64\jre")
        $candidates += (Join-Path $ExplicitRoot "Multiphysics\java\win64\jre")
    }
    if ($env:COMSOL_ROOT) {
        $candidates += (Join-Path $env:COMSOL_ROOT "java\win64\jre")
        $candidates += (Join-Path $env:COMSOL_ROOT "Multiphysics\java\win64\jre")
    }
    foreach ($base in @("C:\Program Files\COMSOL", "D:\Program Files\COMSOL")) {
        if (Test-Path $base) {
            Get-ChildItem $base -Directory -Filter "COMSOL*" | Sort-Object Name -Descending | ForEach-Object {
                $candidates += (Join-Path $_.FullName "Multiphysics\java\win64\jre")
                $candidates += (Join-Path $_.FullName "java\win64\jre")
            }
        }
    }
    foreach ($c in $candidates) {
        if (Test-Path (Join-Path $c "bin\server\jvm.dll")) {
            return $c
        }
    }
    throw "Could not locate COMSOL bundled JRE (java\win64\jre\bin\server\jvm.dll). Pass -ComsolPath explicitly."
}

$jreDir = Resolve-ComsolJre -ExplicitRoot $ComsolPath
$assteroidRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path

if (-not $MatlabCmd) {
    if ($ModelFile -or $OutputH5) {
        $argsList = @()
        if ($ModelFile) { $argsList += "ModelFile='$($ModelFile.Replace("'","''"))'" }
        if ($OutputH5)  { $argsList += "OutputH5='$($OutputH5.Replace("'","''"))'" }
        $cfgCall = "cfg = exportComsolArchiveConfig($($argsList -join ', ')); exportComsolArchiveWorkflow(cfg, ProgressReporter(Mode='console'));"
        $MatlabCmd = $cfgCall
    } else {
        $MatlabCmd = "run_export_comsol_h5;"
    }
}

$batchExpr = "addpath('$($assteroidRoot.Replace("'","''"))'); setup_project; $MatlabCmd"

# Scope MATLAB_JAVA strictly to this child process (never mutates MATLAB's global jenv)
$prevJava = $env:MATLAB_JAVA
try {
    $env:MATLAB_JAVA = $jreDir
    Write-Host "Using scoped MATLAB_JAVA = $jreDir (MATLAB global jenv unchanged)"
    & matlab -batch $batchExpr
    if ($LASTEXITCODE -ne 0) {
        exit $LASTEXITCODE
    }
} finally {
    if ($null -eq $prevJava) {
        Remove-Item Env:MATLAB_JAVA -ErrorAction SilentlyContinue
    } else {
        $env:MATLAB_JAVA = $prevJava
    }
}
