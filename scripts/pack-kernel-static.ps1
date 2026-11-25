# Pack platform-neutral kernel artifacts (4 kernel wasm apps + CJK fonts)
# from backend/static into dist/kernel-static-YYYYMMDD.zip, for uploading as a
# GitHub release asset that CI downloads before building publish bundles.
# (backend/static is gitignored, kernels are wasm = OS-neutral, so one asset
# serves all three CI platforms.)
# Usage: powershell -File scripts\pack-kernel-static.ps1
param(
  [string]$OutDir = "$PSScriptRoot\..\dist"
)
$ErrorActionPreference = "Stop"
$static = "$PSScriptRoot\..\backend\static"
$dirs = 'wordcraft', 'gridcraft', 'deckcraft', 'pdfcraft', 'fonts'

foreach ($d in $dirs) {
  if (-not (Test-Path "$static\$d")) { throw "backend\static\$d missing (kernels not deployed on this machine?)" }
}

# stage to keep the zip layout flat: <zip-root>/<dir>
$stage = "$env:TEMP\kernel-static-pack"
Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory $stage | Out-Null
foreach ($d in $dirs) {
  robocopy "$static\$d" "$stage\$d" /E /NFL /NDL /NJH /NJS | Out-Null
  if ($LASTEXITCODE -gt 7) { throw "robocopy $d failed $LASTEXITCODE" }
}

New-Item -ItemType Directory $OutDir -Force | Out-Null
$zip = Join-Path $OutDir ("kernel-static-{0}.zip" -f (Get-Date -Format "yyyyMMdd"))
Compress-Archive -Path "$stage\*" -DestinationPath $zip -Force
Remove-Item $stage -Recurse -Force
Write-Output ("PACKED: {0} ({1} MB)" -f $zip, [Math]::Round((Get-Item $zip).Length / 1MB, 1))
