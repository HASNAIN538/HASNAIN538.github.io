#requires -Version 5.1
<#
VAPT Advanced - single-file Windows localhost installer/launcher
Run from Windows PowerShell 5.1+ as a normal user.
Only assess assets covered by explicit written authorization.
#>
$ErrorActionPreference = "Stop"
$Host.UI.RawUI.WindowTitle = "VAPT Advanced - Local VAPT Orchestrator"

function Write-Info($m) { Write-Host "[VAPT] $m" -ForegroundColor Cyan }
function Write-Ok($m) { Write-Host "[+] $m" -ForegroundColor Green }
function Write-Warn($m) { Write-Host "[!] $m" -ForegroundColor Yellow }
function Stop-Now($m) { Write-Host "[ERROR] $m" -ForegroundColor Red; exit 1 }

Write-Host ""
Write-Host " ▄▄▄▄▄▄▄▄▄▄▄  ▄▄▄▄▄▄▄▄▄▄▄  ▄▄▄▄▄▄▄▄▄▄▄  ▄▄▄▄▄▄▄▄▄▄▄  " -ForegroundColor Cyan
Write-Host " █       █ █       █ █       █ █       █ █         █ " -ForegroundColor Cyan
Write-Host " █ ▄▄▄▄▄ █ █   ▄▄▄█ █   ▄▄▄█ █   ▄▄▄█ █ ▄▄▄▄▄▄▄ █ " -ForegroundColor Cyan
Write-Host " █ █   █ █ █  █  █ █  █  █ █ █  █  █ █ █ █       █ " -ForegroundColor Cyan
Write-Host " █ █   █ █ █  █▄▄█ █  █▄▄█ █ █▄▄█▄▄▄▀ █ █       █ " -ForegroundColor Cyan
Write-Host " █ █   █ █ █    █  █    █   █ █   █  █  █ █   ▄▄▄ █ " -ForegroundColor Cyan
Write-Host " █ █   █ █ █    █ █    █   █ █   █  █  █ █   ▐ █ █ " -ForegroundColor Cyan
Write-Host " █ █▄▄▄█ █ █    █ █    █   █ █   █  █  █ █       █ " -ForegroundColor Cyan
Write-Host " ╚ ╚▄▄▄▄▄╝ ❙▄▄▄▄▄▄▄▄▄▄▄▄▄▄ █ █   ▄▄▄█ █ █▄▄▄▄▄▄▄▄▄ █ " -ForegroundColor Cyan
Write-Host "                      █      █ █   █   █  █ █        █ " -ForegroundColor Cyan
Write-Host "                      █       █ █   █   █  █ █        █ " -ForegroundColor Cyan
Write-Host " VAPT Advanced - Local VAPT Orchestrator" -ForegroundColor Gray
Write-Host ""

# Require Python 3.10+
$PythonCmd = Get-Command python -ErrorAction SilentlyContinue
if (-not $PythonCmd) {
    Stop-Now "Python is missing. Install Python 3.11+ from https://www.python.org/downloads/ and enable Add Python to PATH."
}
$PyVersion = & python -c "import sys; print('%d.%d' % sys.version_info[:2])"
if ($LASTEXITCODE -ne 0) { Stop-Now "Python could not start." }
$Parts = $PyVersion.Split(".")
if ([int]$Parts[0] -lt 3 -or ([int]$Parts[0] -eq 3 -and [int]$Parts[1] -lt 10)) {
    Stop-Now "Python 3.10+ is required. Detected $PyVersion"
}

$Project = Join-Path $env:USERPROFILE "VAPT-Advanced"
$Venv = Join-Path $Project ".venv"
$AppDir = Join-Path $Project "app"
$DataDir = Join-Path $Project "data"
$ScanDir = Join-Path $DataDir "scans"
$ReportDir = Join-Path $DataDir "reports"
$ScopeFile = Join-Path $DataDir "scope.txt"
$GoBin = Join-Path $env:USERPROFILE "go\bin"

# Create project structure
if (-not (Test-Path $Project)) { New-Item -ItemType Directory -Path $Project -Force | Out-Null }
if (-not (Test-Path $Venv)) { New-Item -ItemType Directory -Path $Venv -Force | Out-Null }
if (-not (Test-Path $AppDir)) { New-Item -ItemType Directory -Path $AppDir -Force | Out-Null }
if (-not (Test-Path $DataDir)) { New-Item -ItemType Directory -Path $DataDir -Force | Out-Null }
if (-not (Test-Path $ScanDir)) { New-Item -ItemType Directory -Path $ScanDir -Force | Out-Null }
if (-not (Test-Path $ReportDir)) { New-Item -ItemType Directory -Path $ReportDir -Force | Out-Null }

Write-Ok "Project directory created at $Project"

# Install Python dependencies
Write-Info "Installing Python dependencies..."
if (-not (Get-Command pip3 -ErrorAction SilentlyContinue)) {
    Write-Warn "pip3 not found, attempting Python -m pip..."
    & python -m pip install --upgrade pip setuptools wheel
}

# Core VAPT Python packages
$Packages = @(
    "scapy",
    "python-nmap",
    "beautifulsoup4",
    "requests",
    "colorama",
    "tabulate"
)

foreach ($pkg in $Packages) {
    try {
        & python -m pip install $pkg | Out-Null
        Write-Ok "Installed $pkg"
    } catch {
        Write-Warn "Failed to install $pkg - continuing anyway"
    }
}

# Go setup for compiled tools
Write-Info "Checking Go installation..."
if (Test-Path $GoBin) {
    Write-Ok "Go bin directory found at $GoBin"
} else {
    Write-Warn "Go bin directory not found at $GoBin - skipping Go-based tools"
}

# Directory structure summary
Write-Host ""
Write-Ok "VAPT Advanced environment setup complete!"
Write-Info "Project: $Project"
Write-Info "Python packages: $($Packages -join ', ')"
Write-Info "Data directory: $DataDir"
Write-Info "Scope file: $ScopeFile"
Write-Host ""

# Initialize scope file if not exists
if (-not (Test-Path $ScopeFile)) {
    "Target IP/Ranges (one per line)" | Set-Content -Path $ScopeFile -Encoding UTF8
    Write-Ok "Initialized scope.txt - please edit with your authorized targets"
}

# Launch interactive menu
function Show-Menu {
    Write-Host "   [1] Network Scanning & Enumeration"
    Write-Host "   [2] Vulnerability Assessment"
    Write-Host "   [3] Web Application Testing"
    Write-Host "   [4] Wireless Security"
    Write-Host "   [5] Report Generation"
    Write-Host "   [6] Exit"
    Write-Host ""
}

while ($true) {
    Show-Menu
    $choice = Read-Host "Select option (1-6)"
    switch ($choice) {
        "1" { Write-Info "Network scanning module selected - use nmap, masscan, or custom scripts" }
        "2" { Write-Info "Vulnerability assessment - use nuclei, cvss-scoring, or custom checks" }
        "3" { Write-Info "Web application testing - use OWASP ZAP, Burp Suite, or custom payloads" }
        "4" { Write-Info "Wireless security - use aircrack-ng, reaver, or custom analysis" }
        "5" { 
            Write-Info "Report generation..."
            if (Get-ChildItem $ScanDir -File -Recurse) {
                Write-Ok "Found scan reports in $ScanDir"
            } else {
                Write-Warn "No scan reports found"
            }
        }
        "6" { break }
        default { Write-Warn "Invalid option, please select 1-6" }
    }
}