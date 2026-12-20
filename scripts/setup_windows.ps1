param(
  [switch]$SetupOnly,
  [switch]$Reinstall
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$VenvDir = Join-Path $RepoRoot ".venv"
$PyBin = Join-Path $VenvDir "Scripts\python.exe"
$PipBin = Join-Path $VenvDir "Scripts\pip.exe"
$EnvFile = Join-Path $RepoRoot ".env"
$EnvExample = Join-Path $RepoRoot ".env.example"
$WebDir = Join-Path $RepoRoot "apps\web"
$WebNodeModules = Join-Path $WebDir "node_modules"
$ServerDir = Join-Path $RepoRoot "server"

function Test-CommandExists {
  param([string]$Name)
  return $null -ne (Get-Command $Name -ErrorAction SilentlyContinue)
}

function Ensure-SystemTool {
  param(
    [string]$CmdName,
    [string]$WingetId,
    [string]$DisplayName
  )
  if (Test-CommandExists $CmdName) {
    return
  }
  if (Test-CommandExists "winget") {
    Write-Host "==> Installing $DisplayName via winget..."
    winget install --id $WingetId --accept-source-agreements --accept-package-agreements
    Write-Host "Installed $DisplayName. If it is not recognized yet, restart PowerShell and re-run this script."
  } else {
    Write-Error "$DisplayName ($CmdName) is missing. Install it from the official site (or install winget) and re-run."
    exit 1
  }
}

Write-Host "==> Checking base Windows runtimes..."
$PythonCmd = $null
if (Test-CommandExists "python") {
  $PythonCmd = "python"
} elseif (Test-CommandExists "py") {
  $PythonCmd = "py"
} else {
  Ensure-SystemTool -CmdName "python" -WingetId "Python.Python.3.12" -DisplayName "Python 3.12"
  $PythonCmd = "python"
}
Ensure-SystemTool -CmdName "node" -WingetId "OpenJS.NodeJS.LTS" -DisplayName "Node.js LTS"
Ensure-SystemTool -CmdName "npm" -WingetId "OpenJS.NodeJS.LTS" -DisplayName "Node.js LTS"

if (-not (Test-Path $EnvFile)) {
  Write-Host "==> Creating .env from .env.example..."
  Copy-Item $EnvExample $EnvFile
}

if (-not (Test-Path $PyBin)) {
  Write-Host "==> Creating Python virtual environment (.venv)..."
  & $PythonCmd -m venv $VenvDir
}

$DepsOk = $false
if (-not $Reinstall) {
  try {
    & $PyBin -c "import flask, flask_socketio, argon2, jwt, pydantic, dotenv, redis, sqlite_web" 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
      $DepsOk = $true
    }
  } catch {
    $DepsOk = $false
  }
}

if ($Reinstall -or (-not $DepsOk)) {
  Write-Host "==> Installing Python backend dependencies..."
  & $PipBin install -r (Join-Path $ServerDir "requirements.txt")
  if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
  }
} else {
  Write-Host "==> Python dependencies already installed (skipping pip install)."
}

if ($Reinstall -or (-not (Test-Path $WebNodeModules))) {
  Write-Host "==> Installing frontend dependencies..."
  npm --prefix $WebDir install
  if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
  }
} else {
  Write-Host "==> Frontend dependencies already installed (skipping npm install)."
}

if ($SetupOnly) {
  Write-Host "==> Setup complete. Run .\scripts\setup_windows.ps1 without -SetupOnly to start CallSphere."
  exit 0
}

$env:APP_ENV = "development"
$env:DB_TYPE = "sqlite"
$env:USE_INMEMORY_STORE = "true"
$env:PORT = "5000"
$env:PYTHONPATH = $ServerDir
$env:VITE_API_TARGET = "http://127.0.0.1:5000"

Write-Host "==> Starting CallSphere backend on http://127.0.0.1:5000 (SQLite + In-Memory)..."
$RunPy = Join-Path $ServerDir "run.py"
$BackendProc = Start-Process -FilePath $PyBin -ArgumentList "`"$RunPy`"" -NoNewWindow -PassThru
$DbUiProc = $null
$DbFile = Join-Path $ServerDir "callsphere_dev.db"
$DbUiPort = "8080"
$SqliteWebExe = Join-Path $VenvDir "Scripts\sqlite_web.exe"

try {
  for ($i = 0; $i -lt 40; $i++) {
    try {
      $resp = Invoke-WebRequest -Uri "http://127.0.0.1:5000/api/v1/health" -TimeoutSec 1 -UseBasicParsing
      if ($resp.StatusCode -eq 200) {
        break
      }
    } catch {
      Start-Sleep -Milliseconds 200
    }
  }

  if ((Test-Path $SqliteWebExe) -and (Test-Path $DbFile)) {
    $DbUiProc = Start-Process -FilePath $SqliteWebExe -ArgumentList "`"$DbFile`"","--host","127.0.0.1","--port",$DbUiPort,"--no-browser" -WindowStyle Hidden -PassThru
  }

  Write-Host ""
  Write-Host "============================================================"
  Write-Host "  CallSphere (Local Dev)"
  Write-Host "============================================================"
  Write-Host "  App URL                : http://localhost:5173/"
  Write-Host "  DB Admin UI            : http://127.0.0.1:$DbUiPort/"
  Write-Host "  Public tunnel command  : cloudflared tunnel --url http://localhost:5173"
  Write-Host "  Database               : SQLite (server\callsphere_dev.db)"
  Write-Host "============================================================"
  Write-Host ""

  npm --prefix $WebDir run dev
} finally {
  if ($null -ne $DbUiProc -and (-not $DbUiProc.HasExited)) {
    Stop-Process -Id $DbUiProc.Id -Force -ErrorAction SilentlyContinue
  }
  if ($null -ne $BackendProc -and (-not $BackendProc.HasExited)) {
    Write-Host "==> Stopping CallSphere backend..."
    Stop-Process -Id $BackendProc.Id -Force -ErrorAction SilentlyContinue
  }
}
