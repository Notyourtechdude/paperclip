#Requires -Version 5.1
<#
.SYNOPSIS
  Set up a Paperclip development checkout on Windows 11.

.DESCRIPTION
  Checks and (optionally) installs the toolchain Paperclip needs on native
  Windows 11, configures Git so the checkout behaves the same as on macOS and
  Linux, clones the repository if needed, installs dependencies with pnpm, and
  can start the dev server.

  What it does, in order:
    1. Refuses to run from an elevated (Administrator) shell, because the
       embedded PostgreSQL that Paperclip starts will not run as Administrator.
    2. Installs Git, Node.js 24 LTS and the Visual C++ runtime with winget
       when they are missing (skip with -SkipToolInstall).
    3. Enables Git long paths and LF line endings for the checkout.
    4. Enables pnpm through Corepack, pinned to the version in package.json.
    5. Clones the repository (when not run from inside a checkout).
    6. Runs `pnpm install`, then optionally `pnpm dev`.

.PARAMETER RepoUrl
  Git URL to clone when the script is not run from inside a checkout.

.PARAMETER Directory
  Where to clone. Defaults to $HOME\src\paperclip. A short path avoids the
  Windows 260-character path limit in deep node_modules trees.

.PARAMETER Branch
  Branch to check out after cloning. Defaults to the repository default.

.PARAMETER SkipToolInstall
  Only check prerequisites; never call winget.

.PARAMETER Start
  Run `pnpm dev` after installing.

.EXAMPLE
  # From a fresh PowerShell window (not "Run as administrator"):
  Set-ExecutionPolicy -Scope Process Bypass -Force
  .\scripts\setup-windows.ps1 -Start
#>
[CmdletBinding()]
param(
  [string]$RepoUrl = "https://github.com/Notyourtechdude/paperclip.git",
  [string]$Directory = (Join-Path $HOME "src\paperclip"),
  [string]$Branch = "",
  [switch]$SkipToolInstall,
  [switch]$Start
)

$ErrorActionPreference = "Stop"
$MinNode = [Version]"24.11.0"

function Write-Step([string]$Message) { Write-Host "[paperclip] $Message" -ForegroundColor Cyan }
function Write-Ok([string]$Message)   { Write-Host "[paperclip] $Message" -ForegroundColor Green }
function Write-Warn2([string]$Message) { Write-Host "[paperclip] warning: $Message" -ForegroundColor Yellow }
function Fail([string]$Message) { Write-Host "[paperclip] error: $Message" -ForegroundColor Red; exit 1 }

function Test-Command([string]$Name) {
  return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

function Update-SessionPath {
  # winget installs update the registry PATH, not the current session's PATH.
  $machine = [Environment]::GetEnvironmentVariable("Path", "Machine")
  $user = [Environment]::GetEnvironmentVariable("Path", "User")
  $env:Path = "$machine;$user"
}

function Invoke-Checked([string]$File, [string[]]$Arguments) {
  & $File @Arguments
  if ($LASTEXITCODE -ne 0) { Fail "'$File $($Arguments -join ' ')' failed with exit code $LASTEXITCODE" }
}

function Install-WithWinget([string]$Id, [string]$Label) {
  if ($SkipToolInstall) { Fail "$Label is missing. Install it, or rerun without -SkipToolInstall." }
  if (-not (Test-Command "winget")) {
    Fail "$Label is missing and winget is not available. Install 'App Installer' from the Microsoft Store, then rerun."
  }
  Write-Step "Installing $Label with winget..."
  & winget install --id $Id --exact --source winget --accept-package-agreements --accept-source-agreements --silent
  if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) {
    # -1978335189 = APPINSTALLER_CLI_ERROR_UPDATE_NOT_APPLICABLE (already installed)
    Fail "winget could not install $Label (exit code $LASTEXITCODE)."
  }
  Update-SessionPath
}

# --- 1. Environment checks ---------------------------------------------------

Write-Step "Checking Windows environment..."

$os = [Environment]::OSVersion.Version
if ($os.Major -lt 10 -or $os.Build -lt 22000) {
  Write-Warn2 "This script targets Windows 11 (build 22000+). Detected build $($os.Build); continuing anyway."
}

if (-not [Environment]::Is64BitOperatingSystem) {
  Fail "Paperclip needs 64-bit Windows (the embedded PostgreSQL binaries are x64)."
}

if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") {
  Write-Warn2 "Windows on ARM detected. Embedded PostgreSQL ships x64 binaries, which run under emulation. If it fails, set DATABASE_URL to an external PostgreSQL."
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Fail "Run this from a normal (non-Administrator) PowerShell window. PostgreSQL refuses to start under an elevated account, so the embedded database would fail later."
}

# --- 2. Toolchain ------------------------------------------------------------

Update-SessionPath

if (-not (Test-Command "git")) { Install-WithWinget "Git.Git" "Git for Windows" }
if (-not (Test-Command "git")) { Fail "Git is still not on PATH. Open a new PowerShell window and rerun." }
Write-Ok "git $((& git --version) -replace 'git version ', '')"

function Get-NodeVersion {
  if (-not (Test-Command "node")) { return $null }
  $raw = (& node --version) -replace '^v', ''
  try { return [Version]($raw -replace '-.*$', '') } catch { return $null }
}

$nodeVersion = Get-NodeVersion
if (-not $nodeVersion -or $nodeVersion -lt $MinNode) {
  if ($nodeVersion) { Write-Warn2 "Node.js $nodeVersion is older than $MinNode." }
  Install-WithWinget "OpenJS.NodeJS.LTS" "Node.js LTS"
  $nodeVersion = Get-NodeVersion
}
if (-not $nodeVersion -or $nodeVersion -lt $MinNode) {
  Fail "Paperclip needs Node.js $MinNode or newer (found: $nodeVersion). Install Node 24 from https://nodejs.org or with 'winget install OpenJS.NodeJS.LTS', open a new window, and rerun. If you use nvm-windows, run 'nvm install 24' and 'nvm use 24'."
}
Write-Ok "node $nodeVersion"

# Embedded PostgreSQL on Windows needs the Visual C++ 2015-2022 runtime.
$vcKey = "HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64"
$vcInstalled = (Test-Path $vcKey) -and ((Get-ItemProperty $vcKey -ErrorAction SilentlyContinue).Installed -eq 1)
if (-not $vcInstalled) {
  if ($SkipToolInstall) {
    Write-Warn2 "Visual C++ x64 runtime not detected. Embedded PostgreSQL may fail to start. Install 'Microsoft.VCRedist.2015+.x64'."
  } else {
    Install-WithWinget "Microsoft.VCRedist.2015+.x64" "Visual C++ runtime"
  }
} else {
  Write-Ok "Visual C++ runtime present"
}

# --- 3. Git configuration ----------------------------------------------------

Write-Step "Configuring Git for Windows (long paths, LF line endings)..."
# node_modules trees go well past 260 characters.
Invoke-Checked "git" @("config", "--global", "core.longpaths", "true")

$longPathKey = "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem"
$longPathsEnabled = (Get-ItemProperty $longPathKey -Name LongPathsEnabled -ErrorAction SilentlyContinue).LongPathsEnabled -eq 1
if (-not $longPathsEnabled) {
  Write-Warn2 "Windows long path support is off. If installs fail with ENAMETOOLONG, run this once in an Administrator PowerShell, then reboot:"
  Write-Host "    New-ItemProperty -Path '$longPathKey' -Name LongPathsEnabled -Value 1 -PropertyType DWORD -Force"
}

# --- 4. Locate or clone the repository ---------------------------------------

$scriptRoot = if ($PSScriptRoot) { Split-Path -Parent $PSScriptRoot } else { $null }
if ($scriptRoot -and (Test-Path (Join-Path $scriptRoot "pnpm-workspace.yaml"))) {
  $repoRoot = $scriptRoot
  Write-Ok "Using existing checkout at $repoRoot"
} elseif (Test-Path (Join-Path $Directory "pnpm-workspace.yaml")) {
  $repoRoot = (Resolve-Path $Directory).Path
  Write-Ok "Using existing checkout at $repoRoot"
} else {
  Write-Step "Cloning $RepoUrl into $Directory ..."
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Directory) | Out-Null
  # Clone with LF endings so shell scripts, patches and snapshots match upstream.
  $cloneArgs = @("-c", "core.autocrlf=false", "-c", "core.eol=lf", "-c", "core.longpaths=true", "clone", $RepoUrl, $Directory)
  if ($Branch) { $cloneArgs += @("--branch", $Branch) }
  Invoke-Checked "git" $cloneArgs
  $repoRoot = (Resolve-Path $Directory).Path
}

Push-Location $repoRoot
try {
  # Per-repo settings so a global autocrlf=true does not rewrite files.
  Invoke-Checked "git" @("config", "core.autocrlf", "false")
  Invoke-Checked "git" @("config", "core.eol", "lf")
  Invoke-Checked "git" @("config", "core.longpaths", "true")
  Invoke-Checked "git" @("config", "core.symlinks", "true")

  if ($repoRoot.Length -gt 60) {
    Write-Warn2 "Checkout path is $($repoRoot.Length) characters long. A short path such as C:\src\paperclip avoids path-length errors."
  }
  if ($repoRoot -match "OneDrive") {
    Write-Warn2 "The checkout is inside OneDrive. Syncing node_modules and the embedded database is slow and can lock files; prefer a folder outside OneDrive."
  }

  # --- 5. pnpm via Corepack ---------------------------------------------------

  $pkg = Get-Content (Join-Path $repoRoot "package.json") -Raw | ConvertFrom-Json
  $pnpmSpec = $pkg.packageManager
  if (-not $pnpmSpec) { $pnpmSpec = "pnpm@9" }
  Write-Step "Activating $pnpmSpec with Corepack..."
  if (Test-Command "corepack") {
    # 'corepack enable' writes shims next to node.exe; fall back to npm if it lacks rights.
    & corepack enable pnpm 2>$null
    & corepack prepare $pnpmSpec --activate
    if ($LASTEXITCODE -ne 0) { Write-Warn2 "corepack prepare failed; falling back to npm." }
  }
  Update-SessionPath
  if (-not (Test-Command "pnpm")) {
    $pnpmVersion = $pnpmSpec -replace '^pnpm@', '' -replace '\+.*$', ''
    Invoke-Checked "npm" @("install", "--global", "pnpm@$pnpmVersion")
    Update-SessionPath
  }
  if (-not (Test-Command "pnpm")) { Fail "pnpm is not on PATH. Open a new PowerShell window and rerun." }
  Write-Ok "pnpm $(& pnpm --version)"

  # --- 6. Install --------------------------------------------------------------

  Write-Step "Installing dependencies (pnpm install). The first run takes several minutes..."
  Invoke-Checked "pnpm" @("install", "--frozen-lockfile")
  Write-Ok "Dependencies installed."

  Write-Host ""
  Write-Ok "Paperclip is ready in $repoRoot"
  Write-Host "  Start it:            pnpm dev"
  Write-Host "  Then open:           http://localhost:3100"
  Write-Host "  Health check:        Invoke-RestMethod http://localhost:3100/api/health"
  Write-Host "  First-time onboard:  pnpm paperclipai run"
  Write-Host ""

  if ($Start) {
    Write-Step "Starting the dev server (Ctrl+C to stop)..."
    & pnpm dev
  }
}
finally {
  Pop-Location
}
