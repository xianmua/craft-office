#!/usr/bin/env bash
# Publish for Linux/macOS: same layout as scripts/publish.ps1 (backend exe +
# static + assets + samples + config templates -> one zip).
# Usage: scripts/publish.sh [edition] [outdir]     edition = full|pure|dsh (default full)
# Notes vs the Windows bundle:
#   - vendor/convert-svc ships a Windows node.exe only, skipped here; legacy
#     doc/xls/ppt conversion falls back to system LibreOffice (soffice) at runtime.
# Expects kernel wasm/font dirs to exist under backend/static (see
# scripts/pack-kernel-static.ps1 + GitHub release "kernel-static").
set -euo pipefail

EDITION="${1:-full}"
OUTDIR="${2:-$(dirname "$0")/../dist}"
case "$EDITION" in
  full|pure|dsh) ;;
  *) echo "ERROR: edition must be full|pure|dsh, got '$EDITION'" >&2; exit 1 ;;
esac
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# 1) backend release binary
(cd "$ROOT/backend" && cargo build --release)
EXE="$ROOT/backend/target/release/artcraft-office"
[ -f "$EXE" ] || { echo "ERROR: artcraft-office binary not found" >&2; exit 1; }

# 1b) frontend build with the edition flag (static must match the edition;
# emptyOutDir=false keeps kernel wasm dirs already deployed under static).
# Clear the previous generation of hashed bundles first: index.html only
# references the latest set, stale ones bloat the bundle and confuse diff checks.
rm -rf "$ROOT/backend/static/assets"
(cd "$ROOT/frontend" && VITE_EDITION="$EDITION" npm run build)
[ -f "$ROOT/backend/static/index.html" ] || {
  echo "ERROR: backend/static/index.html missing" >&2; exit 1
}

# 2) stage the bundle (runtime paths are cwd-relative: ./static ./samples ./assets)
STAGE="$(mktemp -d)/artcraft-office"
mkdir -p "$STAGE"
cp "$EXE" "$STAGE/"
rsync -a --exclude .trunk-lock "$ROOT/backend/static/" "$STAGE/static/"

# assets per edition: full = everything; dsh = skills/commands only (plugin
# dirs excluded, deployed into DSH as the engine itself); pure = no assets
case "$EDITION" in
  full) cp -R "$ROOT/assets" "$STAGE/assets" ;;
  dsh)
    mkdir -p "$STAGE/assets"
    rsync -a --exclude ai-assistant --exclude dsh-ai "$ROOT/assets/" "$STAGE/assets/"
    ;;
  *) echo "SKIPPED: assets (pure edition ships no plugins/skills/commands)" ;;
esac

# legacy converter: Windows-only node sidecar skipped on unix; system soffice
# is auto-detected at runtime as the fallback engine
echo "SKIPPED: vendor/convert-svc (Windows-only sidecar; system LibreOffice is the fallback)"
# samples + config templates
[ -d "$ROOT/backend/samples" ] && cp -R "$ROOT/backend/samples" "$STAGE/samples"
cp "$ROOT/backend/.env.example" "$STAGE/.env.example"
# config template: bundle runs the binary at the root -> ./assets/plugins;
# per-edition default port so multiple bundles coexist on one server:
# pure 7777 / full 7778 / dsh 7779
case "$EDITION" in
  pure) PORT=7777 ;;
  dsh)  PORT=7779 ;;
  *)    PORT=7778 ;;
esac
# 统一替换示例内全部端口口径（bind / public_base_url / 注释示例），避免模板内自相矛盾
sed -e 's|dev_dir = "../assets/plugins"|dev_dir = "./assets/plugins"|' \
    -e "s|7778|${PORT}|g" \
  "$ROOT/backend/config.toml.example" > "$STAGE/config.toml.example"

# 3) zip
mkdir -p "$OUTDIR"
OS_TAG="$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m)"
ZIP="$OUTDIR/artcraft-office-${EDITION}-${OS_TAG}-$(date +%Y%m%d-%H%M).zip"
(cd "$(dirname "$STAGE")" && zip -qr "$OLDPWD/$ZIP" artcraft-office)
rm -rf "$(dirname "$STAGE")"
echo "PUBLISHED: $ZIP ($(du -m "$ZIP" | cut -f1) MB)"
