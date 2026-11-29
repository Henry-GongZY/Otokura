#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if [[ -z "${DEVELOPER_DIR:-}" ]] && [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  ACTIVE_DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
  if [[ "$ACTIVE_DEV_DIR" == "/Library/Developer/CommandLineTools" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    echo "INFO: Using DEVELOPER_DIR=$DEVELOPER_DIR"
  fi
fi

echo "==> [1/4] Checking SwiftLint..."
if command -v swiftlint >/dev/null 2>&1; then
  swiftlint lint --strict
else
  echo "WARNING: swiftlint not installed, skipping lint."
fi

echo "==> [2/4] Running Swift Package tests..."
PACKAGES=(
  "Packages/PanMusicCore"
  "Packages/PanMusicLibrary"
  "Packages/PanMusicCloud"
  "Packages/PanMusicAudio"
  "Packages/PanMusicUI"
)

for pkg in "${PACKAGES[@]}"; do
  echo "--> Testing $pkg"
  swift test --package-path "$pkg"
done

echo "==> [3/4] Generating Xcode project via XcodeGen..."
if command -v xcodegen >/dev/null 2>&1; then
  xcodegen generate
else
  echo "WARNING: xcodegen not installed, skipping project generation."
  exit 0
fi

echo "==> [4/4] Building PanMusic iOS Simulator target..."
if xcodebuild -version >/dev/null 2>&1; then
  xcodebuild \
    -project PanMusic.xcodeproj \
    -scheme PanMusic \
    -destination 'generic/platform=iOS Simulator' \
    build
else
  echo "ERROR: xcodebuild requires Xcode developer directory."
  echo "Run: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  exit 1
fi

echo "==> All checks passed!"
