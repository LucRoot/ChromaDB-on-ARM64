<#
.SYNOPSIS
    Build a grpcio wheel for Windows ARM64 (win_arm64).

.DESCRIPTION
    Encodes the build configuration that successfully produces a working
    grpcio wheel on Windows 11 ARM64 using the ARM64 MSVC toolchain.
    Reproduces the process documented in the README.

    The script does NOT modify your venv beyond installing the build
    prerequisites (cython, setuptools, wheel). It does NOT modify your
    registry; if LongPathsEnabled is not set, the script reports the
    issue and exits rather than silently elevating.

    Compatible with Windows PowerShell 5.1 and PowerShell 7+.

.PARAMETER VenvPath
    Path to an existing Python virtual environment containing an ARM64
    Python. The script does not create the venv; create it yourself first.

.PARAMETER GrpcioVersion
    Version of grpcio to build. Defaults to 1.80.0 (the version validated
    against this script). Other versions may work but are unverified.

.PARAMETER WorkRoot
    Short directory path used as the build root. Must be 12 characters or
    fewer to keep deepest source paths under the 260-character Windows
    limit. Defaults to C:\g.

.PARAMETER TempRoot
    Short directory used as TMP/TEMP for the build session. Defaults to
    C:\t.

.PARAMETER OutputDir
    Where to copy the final wheel. Defaults to .\dist relative to the
    script.

.PARAMETER SkipPreflight
    Skip the environment validation checks. Use only if you know what
    you're doing and the preflight is producing a false negative.

.EXAMPLE
    .\build-grpcio-win-arm64.ps1 -VenvPath C:\dev\.venv

    Build grpcio 1.80.0 using the venv at C:\dev\.venv. Output to .\dist.

.EXAMPLE
    .\build-grpcio-win-arm64.ps1 -VenvPath C:\dev\.venv -GrpcioVersion 1.81.0

    Try building a newer grpcio version. Unverified; may fail.

.NOTES
    License: PolyForm Noncommercial 1.0.0
    Status:  Point-in-time. Not maintained. See README.md.

    Reference build:
      OS        : Windows 11 24H2 ARM64
      Python    : 3.12 ARM64 (from python.org)
      Toolchain : Visual Studio Build Tools 2022, MSVC 14.44.35207
      SDK       : Windows 10/11 SDK 10.0.26100.0
      Result    : grpcio-1.80.0-cp312-cp312-win_arm64.whl
                  SHA-256: 1bd2fe31fae074ef469789e0a74226f4a360512de64aa2a7cf7000c363f597c8
                  Size:    4,489,895 bytes
                  Duration: 30-90 minutes depending on hardware
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$VenvPath,

    [Parameter()]
    [string]$GrpcioVersion = "1.80.0",

    [Parameter()]
    [ValidateScript({
        if ($_.Length -gt 12) {
            throw "WorkRoot must be 12 characters or fewer to keep build paths under the Windows 260-character limit. '$_' is $($_.Length) characters."
        }
        $true
    })]
    [string]$WorkRoot = "C:\g",

    [Parameter()]
    [ValidateScript({
        if ($_.Length -gt 8) {
            throw "TempRoot must be 8 characters or fewer. '$_' is $($_.Length) characters."
        }
        $true
    })]
    [string]$TempRoot = "C:\t",

    [Parameter()]
    [string]$OutputDir = (Join-Path $PSScriptRoot "dist"),

    [Parameter()]
    [switch]$SkipPreflight
)

# Stop on unhandled errors. Some commands don't set $? correctly; we
# handle those with explicit $LASTEXITCODE checks.
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------

$script:StepNumber = 0

function Write-Step {
    param([string]$Message)
    $script:StepNumber++
    Write-Host ""
    Write-Host ("=" * 76) -ForegroundColor DarkCyan
    Write-Host ("  Step {0}: {1}" -f $script:StepNumber, $Message) -ForegroundColor Cyan
    Write-Host ("=" * 76) -ForegroundColor DarkCyan
}

function Write-Detail {
    param([string]$Message)
    Write-Host "  $Message" -ForegroundColor Gray
}

function Write-Pass {
    param([string]$Message)
    Write-Host "  [OK] $Message" -ForegroundColor Green
}

function Write-Warn {
    param([string]$Message)
    Write-Host "  [WARN] $Message" -ForegroundColor Yellow
}

function Write-Fail {
    param([string]$Message)
    Write-Host "  [FAIL] $Message" -ForegroundColor Red
}

function Stop-WithMessage {
    param([string]$Message)
    Write-Fail $Message
    Write-Host ""
    Write-Host "Build aborted." -ForegroundColor Red
    exit 1
}

# ---------------------------------------------------------------------------
# Resolve key paths early so we can echo them
# ---------------------------------------------------------------------------

# Explicitly stringify Resolve-Path result to work on PowerShell 5.1
# (Resolve-Path returns a PathInfo object that behaves inconsistently)
$resolvedVenv = Resolve-Path -LiteralPath $VenvPath -ErrorAction SilentlyContinue
if ($resolvedVenv) {
    $VenvPath = [string]$resolvedVenv.Path
}

$VenvPython = Join-Path $VenvPath "Scripts\python.exe"
$VenvPip = Join-Path $VenvPath "Scripts\pip.exe"
$BuildSourceDir = Join-Path $WorkRoot "grpcio"
$WheelOutputDir = Join-Path $WorkRoot "wheels"
$LogPath = Join-Path $WorkRoot "build.log"

Write-Host ""
Write-Host "================================================================" -ForegroundColor White
Write-Host "  grpcio Windows ARM64 build script" -ForegroundColor White
Write-Host "================================================================" -ForegroundColor White
Write-Host ""
Write-Detail "grpcio version  : $GrpcioVersion"
Write-Detail "Venv path       : $VenvPath"
Write-Detail "Work root       : $WorkRoot"
Write-Detail "Temp root       : $TempRoot"
Write-Detail "Output dir      : $OutputDir"
Write-Detail "Build log       : $LogPath"
Write-Host ""

# ---------------------------------------------------------------------------
# PREFLIGHT: validate the environment before doing real work
# ---------------------------------------------------------------------------

if (-not $SkipPreflight) {

    Write-Step "Preflight: Verify the venv exists and contains an ARM64 Python"

    if (-not (Test-Path $VenvPython)) {
        Stop-WithMessage "Python not found at: $VenvPython`n  Create the venv first with: python -m venv $VenvPath"
    }
    Write-Pass "Found python.exe at: $VenvPython"

    $arch = & $VenvPython -c "import platform; print(platform.machine())" 2>&1
    if ($LASTEXITCODE -ne 0) {
        Stop-WithMessage "Failed to invoke Python: $arch"
    }
    $arch = $arch.Trim()
    if ($arch -ne "ARM64") {
        Stop-WithMessage "Venv Python is '$arch', not ARM64.`n  Recreate the venv using an ARM64 Python installation.`n  x64 Python running under emulation will silently produce a wrong-architecture wheel."
    }
    Write-Pass "Venv Python is ARM64"

    $pyVersion = & $VenvPython -c "import sys; print(f'{sys.version_info.major}.{sys.version_info.minor}')" 2>&1
    $pyVersion = $pyVersion.Trim()
    Write-Pass "Python version: $pyVersion"
    if ($pyVersion -ne "3.12") {
        Write-Warn "This script was validated against Python 3.12. You are using $pyVersion. The build may still work but is unverified at this version."
    }

    Write-Step "Preflight: Verify tar.exe is available"

    # tar ships with Windows 10 1803+ but check anyway
    $tarCmd = Get-Command tar -ErrorAction SilentlyContinue
    if (-not $tarCmd) {
        Stop-WithMessage "tar.exe not found on PATH.`n  Windows 10 1803+ and Windows 11 include tar by default.`n  If you are on an older system, install a tar utility or extract the sdist manually."
    }
    Write-Pass "Found tar.exe at: $($tarCmd.Source)"

    Write-Step "Preflight: Verify Visual Studio ARM64 build tools are present"

    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path $vswhere)) {
        Stop-WithMessage "vswhere.exe not found. Install Visual Studio 2022 Build Tools or Community edition first.`n  https://visualstudio.microsoft.com/downloads/"
    }
    Write-Pass "Found vswhere.exe"

    # If this stops working, the component ID may have changed.
    # Run "vswhere -all" to see what's installed and find the current ID.
    $vsInstall = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.ARM64 -property installationPath 2>$null
    if (-not $vsInstall) {
        Stop-WithMessage "Visual Studio is installed but the ARM64 build tools component is missing.`n  Open the Visual Studio Installer, modify your installation,`n  and add 'MSVC v143 - VS 2022 C++ ARM64 build tools' under Individual Components."
    }
    Write-Pass "Found VS install with ARM64 tools at: $vsInstall"

    $msvcRoot = Join-Path $vsInstall "VC\Tools\MSVC"
    if (-not (Test-Path $msvcRoot)) {
        Stop-WithMessage "MSVC tools directory not found at: $msvcRoot"
    }
    $msvcVersion = (Get-ChildItem $msvcRoot -Directory | Sort-Object Name -Descending | Select-Object -First 1).Name
    Write-Pass "MSVC version: $msvcVersion"

    $clArm64 = Join-Path $msvcRoot "$msvcVersion\bin\HostARM64\ARM64\cl.exe"
    if (-not (Test-Path $clArm64)) {
        Stop-WithMessage "ARM64 cl.exe not found at: $clArm64`n  Verify the ARM64 build tools component is fully installed."
    }
    Write-Pass "Found ARM64 cl.exe"

    Write-Step "Preflight: Verify Windows long-path support is enabled"

    $regKey = "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem"
    $longPathsProp = Get-ItemProperty -Path $regKey -Name LongPathsEnabled -ErrorAction SilentlyContinue
    $longPaths = if ($longPathsProp) { $longPathsProp.LongPathsEnabled } else { $null }

    if ($longPaths -ne 1) {
        Write-Fail "LongPathsEnabled is not set to 1 (current value: $(if ($null -eq $longPaths) { 'unset' } else { $longPaths }))."
        Write-Host ""
        Write-Host "  Run this in an elevated PowerShell, then restart your shell:" -ForegroundColor Yellow
        Write-Host ""
        Write-Host '    New-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem" `' -ForegroundColor White
        Write-Host '      -Name "LongPathsEnabled" -Value 1 -PropertyType DWORD -Force' -ForegroundColor White
        Write-Host ""
        Stop-WithMessage "Cannot proceed without long-path support."
    }
    Write-Pass "LongPathsEnabled = 1"

    Write-Step "Preflight: Verify network access to PyPI"

    try {
        $resp = Invoke-WebRequest -Uri "https://pypi.org/simple/grpcio/" -UseBasicParsing -TimeoutSec 10
        if ($resp.StatusCode -ne 200) {
            throw "HTTP $($resp.StatusCode)"
        }
        Write-Pass "PyPI reachable"
    } catch {
        Stop-WithMessage "Cannot reach PyPI: $_`n  Verify network connectivity before proceeding."
    }

    Write-Step "Preflight complete"
    Write-Pass "Environment looks good. Proceeding to build."

} else {
    Write-Warn "Preflight checks skipped at user request."
}

# ---------------------------------------------------------------------------
# STEP 1: Set the short TMPDIR for this session
# ---------------------------------------------------------------------------

Write-Step "Configure short TMPDIR for the build session"

if (-not (Test-Path $TempRoot)) {
    New-Item -ItemType Directory -Path $TempRoot -Force | Out-Null
    Write-Pass "Created $TempRoot"
} else {
    Write-Pass "$TempRoot already exists"
}

$env:TMP = $TempRoot
$env:TEMP = $TempRoot
Write-Pass "TMP and TEMP set to $TempRoot for this session"

Write-Detail "Note: This is a session-scoped change. It does not affect other shells."

# ---------------------------------------------------------------------------
# STEP 2: Install build prerequisites into the venv
# ---------------------------------------------------------------------------

Write-Step "Install build prerequisites into the venv"

Write-Detail "Installing cython (pulls win_arm64 wheel from PyPI; no compilation)"
& $VenvPip install --upgrade cython
if ($LASTEXITCODE -ne 0) {
    Stop-WithMessage "Failed to install cython"
}
Write-Pass "cython installed"

Write-Detail "Installing setuptools and wheel (required for --no-build-isolation)"
& $VenvPip install --upgrade setuptools wheel
if ($LASTEXITCODE -ne 0) {
    Stop-WithMessage "Failed to install setuptools/wheel"
}
Write-Pass "setuptools and wheel installed"

# ---------------------------------------------------------------------------
# STEP 3: Prepare the work root and download the grpcio source
# ---------------------------------------------------------------------------

Write-Step "Prepare work root at $WorkRoot"

if (Test-Path $WorkRoot) {
    Write-Detail "Cleaning existing $WorkRoot"
    Remove-Item -Recurse -Force $WorkRoot
}
New-Item -ItemType Directory -Path $WorkRoot -Force | Out-Null
Write-Pass "Work root ready: $WorkRoot"

Write-Step "Download grpcio $GrpcioVersion source distribution"

& $VenvPip download "grpcio==$GrpcioVersion" --no-binary :all: --no-deps -d $WorkRoot
if ($LASTEXITCODE -ne 0) {
    Stop-WithMessage "Failed to download grpcio==$GrpcioVersion sdist"
}

$sdist = Get-ChildItem -Path $WorkRoot -Filter "grpcio-*.tar.gz" | Select-Object -First 1
if (-not $sdist) {
    Stop-WithMessage "Could not locate downloaded grpcio sdist in $WorkRoot"
}
Write-Pass "Downloaded: $($sdist.Name) ($([math]::Round($sdist.Length / 1MB, 1)) MB)"

# ---------------------------------------------------------------------------
# STEP 4: Extract the source
# ---------------------------------------------------------------------------

Write-Step "Extract grpcio source to $BuildSourceDir"

# Use full paths to avoid relying on cwd
& tar -xzf $sdist.FullName -C $WorkRoot
if ($LASTEXITCODE -ne 0) {
    Stop-WithMessage "tar extraction failed"
}

$extractedDir = Get-ChildItem -Path $WorkRoot -Directory -Filter "grpcio-*" | Select-Object -First 1
if (-not $extractedDir) {
    Stop-WithMessage "Could not locate extracted grpcio directory"
}

Rename-Item -Path $extractedDir.FullName -NewName "grpcio"
Write-Pass "Source extracted to $BuildSourceDir"

# Sanity check: confirm the deepest path is under 260 characters.
# Note: this measures SOURCE paths only. The build creates intermediate
# .obj files under pyb\temp.win-arm64-cpython-312\Release\... which add
# roughly 70 characters of overhead. A "safe" source path is therefore
# roughly 190 characters or fewer.
Write-Detail "Checking deepest source path length..."
$deepestPath = Get-ChildItem $BuildSourceDir -Recurse -File -ErrorAction SilentlyContinue |
               Sort-Object { $_.FullName.Length } -Descending |
               Select-Object -First 1
if ($deepestPath) {
    $depth = $deepestPath.FullName.Length
    $estimatedBuildDepth = $depth + 70
    if ($depth -gt 260) {
        Write-Warn "Deepest source path is $depth characters (over 260 already)."
        Write-Warn "  Build will almost certainly fail. Use a shorter WorkRoot."
    } elseif ($estimatedBuildDepth -gt 260) {
        Write-Warn "Deepest source path is $depth characters."
        Write-Warn "  Estimated build-output paths (~$estimatedBuildDepth chars) will exceed 260."
        Write-Warn "  Build depends on LongPathsEnabled working correctly at link time."
    } else {
        Write-Pass "Deepest source path is $depth characters, estimated build paths ~$estimatedBuildDepth (safe)"
    }
}

# ---------------------------------------------------------------------------
# STEP 5: Build the wheel
# ---------------------------------------------------------------------------

Write-Step "Build the wheel (30-90 minutes depending on hardware)"

Write-Detail "Output directory: $WheelOutputDir"
Write-Detail "Log file:         $LogPath"
Write-Detail "Starting build at $(Get-Date -Format 'HH:mm:ss')..."
Write-Host ""

$buildStartTime = Get-Date

Push-Location $BuildSourceDir
try {
    & $VenvPython -m pip wheel . `
        --no-build-isolation `
        --no-deps `
        -w $WheelOutputDir `
        -v 2>&1 | Tee-Object -FilePath $LogPath

    $buildExitCode = $LASTEXITCODE
} finally {
    Pop-Location
}

$buildDuration = (Get-Date) - $buildStartTime
Write-Host ""
Write-Detail "Build finished at $(Get-Date -Format 'HH:mm:ss') after $([math]::Round($buildDuration.TotalMinutes, 1)) minutes"

if ($buildExitCode -ne 0) {
    Write-Fail "Build returned exit code $buildExitCode"
    Write-Host ""
    Write-Host "  Common failure modes:" -ForegroundColor Yellow
    Write-Host "    LNK1181 / cannot open input file  -> path length issue, even with LongPaths set" -ForegroundColor Yellow
    Write-Host "    C1083 with empty filename         -> path length, source side" -ForegroundColor Yellow
    Write-Host "    BackendUnavailable                -> setuptools missing from venv" -ForegroundColor Yellow
    Write-Host "    LNK1104 on Cython                 -> cython missing from venv" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Inspect the log for the first 'fatal error' or 'LNK' string:" -ForegroundColor Yellow
    Write-Host "    Select-String -Path $LogPath -Pattern 'error C[0-9]|fatal error|LNK[0-9]{4}' -Context 2,5 | Select-Object -Last 10" -ForegroundColor Yellow
    Write-Host ""
    Stop-WithMessage "Build failed. See $LogPath for details."
}

# ---------------------------------------------------------------------------
# STEP 6: Locate and verify the wheel
# ---------------------------------------------------------------------------

Write-Step "Verify the produced wheel"

$wheel = Get-ChildItem -Path $WheelOutputDir -Filter "grpcio-*-win_arm64.whl" -ErrorAction SilentlyContinue |
         Select-Object -First 1
if (-not $wheel) {
    Stop-WithMessage "No win_arm64 wheel found in $WheelOutputDir"
}

Write-Pass "Wheel: $($wheel.Name)"
Write-Pass "Size:  $($wheel.Length) bytes ($([math]::Round($wheel.Length / 1MB, 1)) MB)"

$hash = (Get-FileHash -Path $wheel.FullName -Algorithm SHA256).Hash
Write-Pass "SHA-256: $hash"

# ---------------------------------------------------------------------------
# STEP 7: Copy the wheel to the user-facing output directory
# ---------------------------------------------------------------------------

Write-Step "Copy wheel and provenance to $OutputDir"

if (-not (Test-Path $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}

$finalWheel = Join-Path $OutputDir $wheel.Name
Copy-Item -Path $wheel.FullName -Destination $finalWheel -Force
Write-Pass "Wheel copied to: $finalWheel"

$sumsFile = Join-Path $OutputDir "SHA256SUMS.txt"
"$hash  $($wheel.Name)" | Out-File -FilePath $sumsFile -Encoding ASCII
Write-Pass "SHA256SUMS.txt written"

$archivedLog = Join-Path $OutputDir "build.log"
Copy-Item -Path $LogPath -Destination $archivedLog -Force
Write-Pass "Build log archived to: $archivedLog"

# ---------------------------------------------------------------------------
# STEP 8: Smoke test
# ---------------------------------------------------------------------------

Write-Step "Smoke test the wheel"

# Note: --force-reinstall will replace any existing grpcio in the venv.
# This is correct behavior for a smoke test but be aware if you had a
# different grpcio version installed for other purposes.
Write-Detail "Installing the freshly built wheel into the venv..."
$installOutput = & $VenvPip install --force-reinstall $finalWheel 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Fail "pip install returned exit code $LASTEXITCODE"
    Write-Host $installOutput -ForegroundColor Red
    Stop-WithMessage "Wheel failed to install."
}
Write-Pass "Wheel installed cleanly"

Write-Detail "Importing grpc and instantiating a channel..."
$smoke = & $VenvPython -c @"
import grpc
print(f'version={grpc.__version__}')
ch = grpc.insecure_channel('localhost:50051')
print(f'channel_ok={ch is not None}')
ch.close()
print('smoke=PASS')
"@ 2>&1

if ($LASTEXITCODE -ne 0) {
    Write-Fail "Smoke test failed:"
    Write-Host $smoke -ForegroundColor Red
    Stop-WithMessage "The wheel installs but the C extension does not load correctly."
}

$smoke | ForEach-Object { Write-Detail $_ }

# Multi-line output; -match is a regex operator and returns true if any
# line matches the pattern, which is what we want.
if ($smoke -match "smoke=PASS") {
    Write-Pass "Smoke test passed"
} else {
    Write-Warn "Smoke test output did not match expected pattern"
}

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------

Write-Host ""
Write-Host "================================================================" -ForegroundColor Green
Write-Host "  Build succeeded" -ForegroundColor Green
Write-Host "================================================================" -ForegroundColor Green
Write-Host ""
Write-Detail "Wheel:    $finalWheel"
Write-Detail "Hash:     $hash"
Write-Detail "Log:      $archivedLog"
Write-Detail "Duration: $([math]::Round($buildDuration.TotalMinutes, 1)) minutes"
Write-Host ""
Write-Host "  Next steps:" -ForegroundColor White
Write-Host "    1. Verify hash against the README:" -ForegroundColor Gray
Write-Host "       Get-FileHash $finalWheel -Algorithm SHA256" -ForegroundColor Gray
Write-Host "    2. Install in any venv:" -ForegroundColor Gray
Write-Host "       pip install $finalWheel" -ForegroundColor Gray
Write-Host ""
