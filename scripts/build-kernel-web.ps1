# Manual web build pipeline for deckcraft / gridcraft / pdfcraft kernels:
# same rationale as build-web-manual.ps1 (trunk's asset-copy stage hangs in this
# environment). Reproduces trunk by hand:
#   cargo build --release (run separately) -> wasm-bindgen -> wasm-opt -Oz
#   -> assemble dist/web (stable names, recomputed SRI) -> deploy to backend.
# Usage: 1) cargo build --release -p <kernel>-web --target wasm32-unknown-unknown
#           (pdfcraft: also -p pdfcraft-ocr-worker; wordcraft/gridcraft/pdfcraft
#            need $env:CRAFT_I18N_DIR pointing at craft-i18n-main)
#        2) powershell -File scripts\build-kernel-web.ps1 -Kernel deckcraft
#           (-Kernel gridcraft | pdfcraft)
#        3) node scripts\inject-kernel-page.mjs
# NOTE: keep this file pure ASCII (PS 5.1 parses BOM-less files as ANSI/GBK).
param([Parameter(Mandatory = $true)][ValidateSet("deckcraft", "gridcraft", "pdfcraft")][string]$Kernel)

$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent

$wb = "$env:LOCALAPPDATA\trunkrs\trunk\cache\wasm-bindgen-0.2.129\wasm-bindgen.exe"
$wo = "$env:LOCALAPPDATA\trunkrs\trunk\cache\wasm-opt-version_131\bin\wasm-opt.exe"
$src = "$root\.kernel-src\$Kernel-main"
$srcWasm = "$src\target\wasm32-unknown-unknown\release\$Kernel-web.wasm"
$dist = "$src\dist\web"
$deployTo = "$root\backend\static\$Kernel"
$stage = "$env:TEMP\$Kernel-stage"
$isPdf = $Kernel -eq "pdfcraft"
if ($isPdf) {
  $srcWorker = "$src\target\wasm32-unknown-unknown\release\pdfcraft-ocr-worker.wasm"
  $wstage = "$env:TEMP\$Kernel-worker-stage"
}

Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory $stage | Out-Null
if ($isPdf) {
  Remove-Item $wstage -Recurse -Force -ErrorAction SilentlyContinue
  New-Item -ItemType Directory $wstage | Out-Null
}

Write-Output "[1] wasm-bindgen"
& $wb --target web --out-dir $stage --out-name "$Kernel-web" --weak-refs $srcWasm
if ($LASTEXITCODE -ne 0) { throw "wasm-bindgen failed $LASTEXITCODE" }
if ($isPdf) {
  & $wb --target web --out-dir $wstage --out-name pdfcraft-ocr-worker --weak-refs $srcWorker
  if ($LASTEXITCODE -ne 0) { throw "wasm-bindgen worker failed $LASTEXITCODE" }
}

Write-Output "[2] wasm-opt"
& $wo -Oz $stage\$Kernel-web_bg.wasm -o $stage\$Kernel-web_bg.opt.wasm
if ($LASTEXITCODE -ne 0) { throw "wasm-opt failed $LASTEXITCODE" }
Move-Item -Force $stage\$Kernel-web_bg.opt.wasm $stage\$Kernel-web_bg.wasm
if ($isPdf) {
  # worker stays at -O3 (same as cargo xtask web-worker-link)
  & $wo -O3 $wstage\pdfcraft-ocr-worker_bg.wasm -o $wstage\pdfcraft-ocr-worker_bg.opt.wasm
  if ($LASTEXITCODE -ne 0) { throw "wasm-opt worker failed $LASTEXITCODE" }
  Move-Item -Force $wstage\pdfcraft-ocr-worker_bg.opt.wasm $wstage\pdfcraft-ocr-worker_bg.wasm
}

Write-Output "[3] assemble dist"
New-Item -ItemType Directory $dist -Force | Out-Null
$jsPat = "^$($Kernel)-web-.+\.js$"
$wasmPat = "^$($Kernel)-web-.+_bg\.wasm$"
Copy-Item "$stage\$Kernel-web.js" "$dist\$Kernel-web.js" -Force
Copy-Item "$stage\$Kernel-web_bg.wasm" "$dist\$Kernel-web_bg.wasm" -Force
Get-ChildItem $dist -File | Where-Object { $_.Name -match $jsPat -or $_.Name -match $wasmPat -or ($isPdf -and $_.Name -match '^pdfcraft-ocr-worker') } | Remove-Item -Force
Remove-Item "$dist\snippets" -Recurse -Force -ErrorAction SilentlyContinue
if (Test-Path "$stage\snippets") { robocopy "$stage\snippets" "$dist\snippets" /E /NFL /NDL /NJH /NJS | Out-Null }
if ($isPdf -and (Test-Path "$wstage\snippets")) { robocopy "$wstage\snippets" "$dist\snippets" /E /NFL /NDL /NJH /NJS | Out-Null }
if ($isPdf) {
  # worker glue + loader shim, plain names first (hashed below, same as cargo xtask web-worker-link)
  Copy-Item "$wstage\pdfcraft-ocr-worker.js" "$dist\pdfcraft-ocr-worker.js" -Force
  Copy-Item "$wstage\pdfcraft-ocr-worker_bg.wasm" "$dist\pdfcraft-ocr-worker_bg.wasm" -Force
  [IO.File]::WriteAllText("$dist\pdfcraft-ocr-worker_loader.js", "import init from './pdfcraft-ocr-worker.js';await init();", (New-Object System.Text.UTF8Encoding($false)))
  # hash the worker trio and rewrite the names inside them (xtask/src/web.rs logic)
  $glue = [IO.File]::ReadAllBytes("$dist\pdfcraft-ocr-worker.js")
  $wasm = [IO.File]::ReadAllBytes("$dist\pdfcraft-ocr-worker_bg.wasm")
  $sha = [System.Security.Cryptography.SHA256]::Create()
  $both = New-Object byte[] ($glue.Length + $wasm.Length)
  [Array]::Copy($glue, 0, $both, 0, $glue.Length)
  [Array]::Copy($wasm, 0, $both, $glue.Length, $wasm.Length)
  $hash = ([BitConverter]::ToString($sha.ComputeHash($both)) -replace '-', '').ToLower().Substring(0, 16)
  $wjs = "pdfcraft-ocr-worker-$hash.js"
  $wwasm = "pdfcraft-ocr-worker-${hash}_bg.wasm"
  $wloader = "pdfcraft-ocr-worker-${hash}_loader.js"
  $glueText = [IO.File]::ReadAllText("$dist\pdfcraft-ocr-worker.js")
  # PS 5.1 String.Split("str") splits by CHAR SET, count via regex full-string match
  if (([regex]::Matches($glueText, [regex]::Escape("pdfcraft-ocr-worker_bg.wasm"))).Count -ne 1) { throw "worker glue does not name its wasm exactly once" }
  [IO.File]::WriteAllText("$dist\$wjs", $glueText.Replace("pdfcraft-ocr-worker_bg.wasm", $wwasm), (New-Object System.Text.UTF8Encoding($false)))
  Move-Item -Force "$dist\pdfcraft-ocr-worker_bg.wasm" "$dist\$wwasm"
  $shim = [IO.File]::ReadAllText("$dist\pdfcraft-ocr-worker_loader.js")
  [IO.File]::WriteAllText("$dist\$wloader", $shim.Replace("./pdfcraft-ocr-worker.js", "./$wjs"), (New-Object System.Text.UTF8Encoding($false)))
  Remove-Item "$dist\pdfcraft-ocr-worker.js", "$dist\pdfcraft-ocr-worker_loader.js" -Force
}
else {
  # app icon: stable copy from the kernel repo assets
  Copy-Item "$src\assets\app-icon\$Kernel.ico" "$dist\$Kernel.ico" -Force
}

Write-Output "[4] write index.html"
function Sri($p) {
  $hex = (Get-FileHash $p -Algorithm SHA384).Hash
  $bytes = [byte[]](0..47 | ForEach-Object { [Convert]::ToByte($hex.Substring($_ * 2, 2), 16) })
  "sha384-" + [Convert]::ToBase64String($bytes)
}
$jsSri = Sri "$dist\$Kernel-web.js"
$wasmSri = Sri "$dist\$Kernel-web_bg.wasm"
$head = @"
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1, user-scalable=no">
"@
$preload = "<link rel=`"modulepreload`" href=`"./$Kernel-web.js`" crossorigin=`"anonymous`" integrity=`"$jsSri`"><link rel=`"preload`" href=`"./$Kernel-web_bg.wasm`" crossorigin=`"anonymous`" integrity=`"$wasmSri`" as=`"fetch`" type=`"application/wasm`"></head>"
$script = @"
  <script type="module">
import init, * as bindings from './$Kernel-web.js';
const wasm = await init({ module_or_path: './$Kernel-web_bg.wasm' });

window.wasmBindings = bindings;

dispatchEvent(new CustomEvent("TrunkApplicationStarted", {detail: {wasm}}));

</script>
"@
if ($isPdf) {
  $html = @"
$head
  <title>PdfCraft</title>
  <meta name="pdfcraft-ocr-worker" content="./$wloader" />
$script
  <style>
    html, body { margin: 0; height: 100%; overflow: hidden; background: #f1f1f3; }
    @media (prefers-color-scheme: dark) { html, body { background: #19191c; } }
    #pdfcraft { width: 100%; height: 100%; display: block; outline: none; }
  </style>
$preload
<body>
  <canvas id="pdfcraft"></canvas>
</body>
</html>
"@
}
else {
  $title = $Kernel.Substring(0, 1).ToUpper() + $Kernel.Substring(1)
  $bg = @{ deckcraft = "#262626"; gridcraft = "#f3f3f3" }[$Kernel]
  $fg = @{ deckcraft = "#b8b8b8"; gridcraft = "#555" }[$Kernel]
  $icoSri = Sri "$dist\$Kernel.ico"
  $html = @"
$head
  <title>$title</title>
  <link rel="icon" href="./$Kernel.ico" integrity="$icoSri"/>
$script
  <style>
    html, body { margin: 0; padding: 0; width: 100%; height: 100%; overflow: hidden; background: $bg; }
    #$($Kernel)_canvas { position: absolute; inset: 0; width: 100%; height: 100%; display: block; }
    #$($Kernel)_loading { position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center;
      color: $fg; font: 14px system-ui, sans-serif; pointer-events: none; }
  </style>
$preload
<body>
  <canvas id="$($Kernel)_canvas"></canvas>
  <div id="$($Kernel)_loading">Loading $title&hellip;</div>
</body>
</html>
"@
}
[IO.File]::WriteAllText("$dist\index.html", $html, (New-Object System.Text.UTF8Encoding($false)))

Write-Output "[5] deploy"
robocopy $dist $deployTo /MIR /XF .trunk-lock /NFL /NDL /NJH /NJS | Out-Null
if ($LASTEXITCODE -gt 7) { throw "robocopy failed $LASTEXITCODE" }
Write-Output "DEPLOY_OK (robocopy exit $LASTEXITCODE, 0-7 = success)"
Get-ChildItem $deployTo -File | Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize
