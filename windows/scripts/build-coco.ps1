# Builds the Coco (Gradii) installers for Windows, in one command.
#
# Run it from PowerShell on a Windows 10/11 PC, in the repo's windows\ folder:
#
#   powershell -ExecutionPolicy Bypass -File scripts\build-coco.ps1
#
# It checks the build tools first and says how to install any that are missing
# (winget commands), then builds and copies the installers to windows\release\:
#   Coco-Windows-<version>-setup.exe   per-user install, no admin prompt (give this one to employees)
#   Coco-Windows-<version>.msi         per-machine, for IT tools (Intune, GPO)
#
# The first build downloads the Rust crates, the speech model's static library,
# NSIS and WiX: allow 15 to 30 minutes and a good connection. Later builds are faster.

$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root

function Fail($message) {
    Write-Host ""
    Write-Host "  $message" -ForegroundColor Red
    Write-Host ""
    exit 1
}

function Step($message) {
    Write-Host ""
    Write-Host "==> $message" -ForegroundColor Cyan
}

Step "Checking the build tools"

if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    Fail "Node.js is missing. Install it, then open a new PowerShell:  winget install OpenJS.NodeJS.LTS"
}
$nodeMajor = [int]((node --version).TrimStart("v").Split(".")[0])
if ($nodeMajor -lt 20) { Fail "Node.js 20 or later is needed (found $(node --version)):  winget install OpenJS.NodeJS.LTS" }

if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
    Fail "Rust is missing. Install it, then open a new PowerShell:  winget install Rustlang.Rustup"
}

$vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
$vc = $null
if (Test-Path $vswhere) {
    $vc = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
}
if (-not $vc) {
    Fail ("The Microsoft C++ build tools are missing. Install them (about 5 GB), then run this again:`n" +
          "  winget install Microsoft.VisualStudio.2022.BuildTools --override `"--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended`"")
}

rustup default stable | Out-Null
rustup target add x86_64-pc-windows-msvc | Out-Null
Write-Host "  Node $(node --version), $(cargo --version), C++ tools in $vc"

$keyLine = Get-Content src-tauri\coco-update-key.pub | Where-Object { $_.Trim() -and -not $_.StartsWith("#") }
if (-not $keyLine) {
    Write-Host "  Warning: src-tauri\coco-update-key.pub has no key, so this build will NOT update itself." -ForegroundColor Yellow
    Write-Host "  On the Mac: node windows/scripts/coco-update.mjs init, commit the key, then copy the repo here again." -ForegroundColor Yellow
}

Step "Installing the JavaScript packages"
npm ci --no-audit --no-fund
if ($LASTEXITCODE -ne 0) { Fail "npm ci failed (see above)." }

Step "Building Coco (the hook relay, the app, then the installers)"
npm run tauri build
if ($LASTEXITCODE -ne 0) { Fail "The build failed (see above)." }

Step "Copying the installers"
node scripts/pack.mjs
if ($LASTEXITCODE -ne 0) { Fail "Packing failed (see above)." }

$version = (Get-Content src-tauri\tauri.conf.json -Raw | ConvertFrom-Json).version
Write-Host ""
Write-Host "  Done. Give employees:  $root\release\Coco-Windows-$version-setup.exe" -ForegroundColor Green
Write-Host "  (the .msi next to it is for IT deployment tools)"
Write-Host ""
