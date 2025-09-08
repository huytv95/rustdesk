Param(
  [string]$OverlayPath = "overlay/flutter",
  [switch]$Portable,
  [switch]$SkipPortablePack,
  [switch]$KeepOverlay,
  [string]$ExtraArgs = ""
)

$ErrorActionPreference = "Stop"

function Write-Info($msg) { Write-Host "[overlay] $msg" -ForegroundColor Cyan }
function Write-Warn($msg) { Write-Host "[overlay] $msg" -ForegroundColor Yellow }
function Write-Err($msg)  { Write-Host "[overlay] $msg" -ForegroundColor Red }

$RepoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $RepoRoot

$FlutterDir = Join-Path $RepoRoot "flutter"
$OverlayAbs = $null
try { $OverlayAbs = (Resolve-Path $OverlayPath -ErrorAction Stop).Path } catch { $OverlayAbs = $null }
$BackupRoot = Join-Path $RepoRoot ".overlay_backup"
New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
$ManifestPath = Join-Path $BackupRoot "manifest.json"

function Ensure-BridgeGenerated() {
  $bridge = Join-Path $FlutterDir "lib/generated_bridge.dart"
  if (Test-Path $bridge) { return }
  Write-Info "generated_bridge.dart missing; generating (one-time)."
  & cargo install flutter_rust_bridge_codegen --version 1.80.1 --features uuid | Out-Null
  Push-Location $FlutterDir
  & flutter pub get | Out-Null
  Pop-Location
  & flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs --dart-output ./flutter/lib/generated_bridge.dart
}

function Apply-Overlay() {
  if (-not $OverlayAbs) { Write-Info "No overlay folder found; skipping overlay."; return }
  Write-Info "Applying overlay from: $OverlayAbs"
  $overlayFiles = Get-ChildItem -Path $OverlayAbs -Recurse -File
  $backups = @()
  $created = @()
  foreach ($f in $overlayFiles) {
    $rel = Resolve-Path -LiteralPath $f.FullName | ForEach-Object { $_.Path.Substring($OverlayAbs.Length).TrimStart('\','/') }
    $target = Join-Path $FlutterDir $rel
    $targetDir = Split-Path -Parent $target
    if (-not (Test-Path $targetDir)) { New-Item -ItemType Directory -Force -Path $targetDir | Out-Null }
    if (Test-Path $target) {
      $backupPath = Join-Path $BackupRoot $rel
      $backupDir = Split-Path -Parent $backupPath
      if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Force -Path $backupDir | Out-Null }
      Copy-Item -LiteralPath $target -Destination $backupPath -Force
      $backups += $rel
    } else {
      $created += $rel
    }
    Copy-Item -LiteralPath $f.FullName -Destination $target -Force
  }
  $manifest = [pscustomobject]@{ backups = $backups; created = $created }
  $manifest | ConvertTo-Json -Depth 3 | Set-Content -Encoding UTF8 -Path $ManifestPath
}

function Restore-Overlay() {
  if (-not (Test-Path $ManifestPath)) { return }
  Write-Info "Restoring original files and removing new overlay files"
  $manifest = Get-Content $ManifestPath -Raw | ConvertFrom-Json
  foreach ($rel in $manifest.backups) {
    $backupPath = Join-Path $BackupRoot $rel
    $target = Join-Path $FlutterDir $rel
    if (Test-Path $backupPath) { Copy-Item -LiteralPath $backupPath -Destination $target -Force }
  }
  foreach ($rel in $manifest.created) {
    $target = Join-Path $FlutterDir $rel
    if (Test-Path $target) { Remove-Item -LiteralPath $target -Force }
  }
  Remove-Item -Recurse -Force $BackupRoot -ErrorAction SilentlyContinue
}

try {
  Ensure-BridgeGenerated
  Apply-Overlay

  $args = @('--flutter','--hwcodec','--vram')
  if ($Portable) { $args += '--portable' }
  if ($SkipPortablePack) { $args += '--skip-portable-pack' }
  if ($ExtraArgs -and $ExtraArgs.Trim().Length -gt 0) { $args += $ExtraArgs }

  Write-Info ("Invoking build.py with args: {0}" -f ($args -join ' '))
  & python .\build.py @args

  Write-Info "Build finished."
}
catch {
  Write-Err $_
  throw
}
finally {
  if (-not $KeepOverlay) { Restore-Overlay }
  else { Write-Warn "Keeping overlay changes in the working tree (no restore)." }
}

