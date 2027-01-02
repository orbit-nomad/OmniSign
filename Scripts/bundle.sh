#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="release"

for arg in "$@"; do
  case "$arg" in
    --debug)
      CONFIG="debug"
      ;;
    --release)
      CONFIG="release"
      ;;
    -h|--help)
      echo "Usage: ./Scripts/bundle.sh [--debug|--release]"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

echo "==> Building OmniSignApp (${CONFIG})..."
cd "$ROOT_DIR"
swift build -c "$CONFIG" --product OmniSignApp

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
BIN_PATH="${BIN_DIR}/OmniSignApp"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: Built executable not found at ${BIN_PATH}" >&2
  exit 1
fi

APP_BUNDLE="${ROOT_DIR}/.build/OmniSign.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp -R "$ROOT_DIR"/Resources/*.lproj "$RESOURCES_DIR/"
cp "$BIN_PATH" "${MACOS_DIR}/OmniSign"
chmod +x "${MACOS_DIR}/OmniSign"
cp "${ROOT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"

if [[ -f "${ROOT_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${ROOT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi

echo "==> Ad-hoc code signing..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo ""
echo "✅ Successfully bundled: ${APP_BUNDLE}"
echo ""
echo "Launch (Live mode):"
echo "  open \"${APP_BUNDLE}\""
echo ""
echo "Launch (Demo mode — no Xcode or physical devices required):"
echo "  \"${MACOS_DIR}/OmniSign\" --demo"
