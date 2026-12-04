# Publish: gather a deployable bundle (backend exe + static + plugins + samples
# + config templates) into a zip. Keep this file pure ASCII (PS 5.1 parses
# BOM-less files as ANSI/GBK).
# Usage: powershell -File scripts\publish.ps1 [-OutDir dist] [-SkipBuild] [-Edition full|pure|dsh]
# Editions: full = dock + AI assistant + plugins (default); pure = plain office,
# no assets at all; dsh = pure + skills/commands (no plugins; deployed into DSH).
param(
  [string]$OutDir = "$PSScriptRoot\..\dist",
  [switch]$SkipBuild,
  [ValidateSet('full','pure','dsh')][string]$Edition = 'full'
)
$ErrorActionPreference = "Stop"
$root = (Resolve-Path "$PSScriptRoot\..").Path

# 1) backend release exe
if (-not $SkipBuild) {
  Push-Location "$root\backend"
  cargo build --release
  if ($LASTEXITCODE -ne 0) { Pop-Location; throw "cargo build --release failed" }
  Pop-Location
}
$exe = "$root\backend\target\release\artcraft-office.exe"
if (-not (Test-Path $exe)) { throw "artcraft-office.exe not found (run without -SkipBuild)" }

# 1b) frontend build with the edition flag (static must match the edition;
# emptyOutDir=false keeps kernel wasm dirs already deployed under static)
if (-not $SkipBuild) {
  # 清掉上一代 hash 产物（index.html 只引用最新一组，残留会积压包体且干扰 diff 验证）
  Remove-Item "$root\backend\static\assets\*" -Recurse -Force -ErrorAction SilentlyContinue
  $env:VITE_EDITION = $Edition
  # 相对 base 构建：index.html/JS 全部走 ./ 相对路径，7778 直连、/office/、/web/office/
  # 三种入口通吃，无需构建后改写压缩 JS（调用方可显式设置 ARTCRAFT_BASE 覆盖）
  if (-not $env:ARTCRAFT_BASE) { $env:ARTCRAFT_BASE = './' }
  Push-Location "$root\frontend"
  npm run build
  if ($LASTEXITCODE -ne 0) { Pop-Location; throw "frontend build failed" }
  Pop-Location
  Remove-Item Env:VITE_EDITION -ErrorAction SilentlyContinue
  Remove-Item Env:ARTCRAFT_BASE -ErrorAction SilentlyContinue
}

# 2) frontend + kernel artifacts must already be deployed
if (-not (Test-Path "$root\backend\static\index.html")) {
  throw "backend\static\index.html missing; first run: cd frontend && npm run build (+ kernel deploy scripts)"
}
# 4 kernel static dirs: a missing one makes that doc type fail at runtime
# (requests fall back to the 464B SPA page); fail the publish instead
$missing = @('wordcraft','gridcraft','deckcraft','pdfcraft') |
  Where-Object { -not (Test-Path "$root\backend\static\$_\index.html") }
if ($missing) {
  throw ("kernel static dirs missing under backend\static: {0}; run scripts/build-kernel-web.ps1 + pack-kernel-static.ps1 first" -f ($missing -join ', '))
}

# 3) stage the bundle (runtime paths are cwd-relative: ./static ./samples ./assets)
$stage = "$env:TEMP\artcraft-publish"
Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory "$stage\artcraft-office" | Out-Null
Copy-Item $exe "$stage\artcraft-office\"
robocopy "$root\backend\static" "$stage\artcraft-office\static" /E /XF .trunk-lock /NFL /NDL /NJH /NJS | Out-Null
if ($LASTEXITCODE -gt 7) { throw "robocopy static failed $LASTEXITCODE" }
# assets per edition: full = everything; dsh = skills/commands only (plugin
# dirs excluded, this bundle is deployed into DSH as the engine itself);
# pure = no assets at all (plain office)
if ($Edition -eq 'full') {
  Copy-Item "$root\assets" "$stage\artcraft-office\assets" -Recurse
} elseif ($Edition -eq 'dsh') {
  New-Item -ItemType Directory "$stage\artcraft-office\assets" | Out-Null
  robocopy "$root\assets" "$stage\artcraft-office\assets" /E /XD ai-assistant dsh-ai /NFL /NDL /NJH /NJS | Out-Null
  if ($LASTEXITCODE -gt 7) { throw "robocopy assets failed $LASTEXITCODE" }
} else {
  Write-Output "SKIPPED: assets (pure edition ships no plugins/skills/commands)"
}
# legacy converter: bundle the Node sidecar (fast path) and vendor/libreoffice
# (fallback) when present; the exe auto-detects both at runtime
if (Test-Path "$root\vendor\convert-svc") {
  robocopy "$root\vendor\convert-svc" "$stage\artcraft-office\vendor\convert-svc" /E /NFL /NDL /NJH /NJS | Out-Null
  if ($LASTEXITCODE -gt 7) { throw "robocopy convert-svc failed $LASTEXITCODE" }
  Write-Output "BUNDLED: vendor/convert-svc (sidecar conversion engine)"
} else {
  Write-Output "SKIPPED: vendor/convert-svc absent, falling back to LibreOffice only"
}
if (Test-Path "$root\vendor\libreoffice") {
  robocopy "$root\vendor\libreoffice" "$stage\artcraft-office\vendor\libreoffice" /E /NFL /NDL /NJH /NJS | Out-Null
  if ($LASTEXITCODE -gt 7) { throw "robocopy libreoffice failed $LASTEXITCODE" }
  Write-Output "BUNDLED: vendor/libreoffice (legacy doc/xls/ppt conversion enabled)"
} else {
  Write-Output "SKIPPED: vendor/libreoffice absent, legacy formats stay unsupported in the bundle"
}
if (Test-Path "$root\backend\samples") { Copy-Item "$root\backend\samples" "$stage\artcraft-office\samples" -Recurse }
Copy-Item "$root\backend\.env.example" "$stage\artcraft-office\.env.example"
# config template: the bundle runs the exe at the root, so dev_dir ../assets/plugins -> ./assets/plugins
$cfg = Get-Content "$root\backend\config.toml.example" -Raw -Encoding UTF8
$cfg = $cfg -replace 'dev_dir = "\.\./assets/plugins"', 'dev_dir = "./assets/plugins"'
# per-edition default port so multiple bundles coexist on one server: pure 7777 / full 7778 / dsh 7779
# replace every port mention in the example (bind / public_base_url / comment) to keep one consistent story
$port = @{ pure = '7777'; full = '7778'; dsh = '7779' }[$Edition]
$cfg = $cfg -replace '7778', $port
[IO.File]::WriteAllText("$stage\artcraft-office\config.toml.example", $cfg, (New-Object System.Text.UTF8Encoding($false)))

# 4) zip
New-Item -ItemType Directory $OutDir -Force | Out-Null
$zip = Join-Path $OutDir ("artcraft-office-{0}-{1}.zip" -f $Edition, (Get-Date -Format "yyyyMMdd-HHmm"))
Compress-Archive -Path "$stage\artcraft-office" -DestinationPath $zip -Force
Remove-Item $stage -Recurse -Force
Write-Output ("PUBLISHED: {0} ({1} MB)" -f $zip, [Math]::Round((Get-Item $zip).Length / 1MB, 1))
