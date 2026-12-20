#!/usr/bin/env bash
set -euo pipefail

# Build & package AntiDive macOS menu bar app following Freefall's bundle layout:
#   macos/build/AntiDive.app/
#     Contents/Info.plist
#     Contents/MacOS/AntiDive
#     Contents/Resources/brain/antidive_brain/
#     Contents/Resources/schemas/
#     Contents/Resources/run_brain.sh
# Also emits a release zip + SHA256SUMS in macos/build/.

VERSION="${ANTIDIVE_VERSION:-0.1.0}"
ARCH="$(uname -m)"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MACOS_DIR="${REPO_ROOT}/macos"
BUILD_DIR="${MACOS_DIR}/build"
APP_DIR="${BUILD_DIR}/AntiDive.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_BIN_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
ARCHIVE_NAME="AntiDive-v${VERSION}-macos-${ARCH}.zip"

if ! xcrun --find swift >/dev/null 2>&1; then
  echo "ERROR: Valid Swift toolchain / macOS SDK not found (xcrun --find swift failed)." >&2
  echo "Run: xcode-select --install" >&2
  echo "Verify: swift --version" >&2
  exit 1
fi

echo "==> Building AntiDive Swift shell (${VERSION}, ${ARCH}, release)"
cd "${MACOS_DIR}"
swift build -c release
BIN_PATH="$(swift build -c release --show-bin-path)/AntiDive"

echo "==> Assembling ${APP_DIR}"
rm -rf "${APP_DIR}" "${BUILD_DIR}/${ARCHIVE_NAME}" "${BUILD_DIR}/SHA256SUMS"
mkdir -p "${MACOS_BIN_DIR}" "${RESOURCES_DIR}/brain" "${RESOURCES_DIR}/schemas"

cp "${BIN_PATH}" "${MACOS_BIN_DIR}/AntiDive"
chmod +x "${MACOS_BIN_DIR}/AntiDive"

# Bundle stdlib-only Python brain and shared schemas inside Contents/Resources.
cp -R "${REPO_ROOT}/brain/antidive_brain" "${RESOURCES_DIR}/brain/"
find "${RESOURCES_DIR}/brain" -type d -name "__pycache__" -exec rm -rf {} +
cp "${REPO_ROOT}/brain/pyproject.toml" "${RESOURCES_DIR}/brain/"
cp "${REPO_ROOT}/schemas/"*.json "${RESOURCES_DIR}/schemas/"

cat > "${RESOURCES_DIR}/run_brain.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [[ -x "${HERE}/brain/.venv/bin/python3" ]]; then
  PYTHON_BIN="${HERE}/brain/.venv/bin/python3"
else
  PYTHON_BIN="$(command -v python3)"
fi
export PYTHONPATH="${HERE}/brain"
exec "${PYTHON_BIN}" -m antidive_brain "$@"
EOF
chmod +x "${RESOURCES_DIR}/run_brain.sh"

cat > "${CONTENTS_DIR}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>AntiDive</string>
  <key>CFBundleIdentifier</key>
  <string>local.antidive.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>AntiDive</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <false/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSScreenCaptureUsageDescription</key>
  <string>AntiDive captures downscaled screen snapshots only while an active session runs.</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>AntiDive interacts with desktop apps only after user confirmation for sensitive actions.</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>AntiDive listens only while you hold dictation or enable voice stop; audio is processed on-device and never stored.</string>
  <key>NSSpeechRecognitionUsageDescription</key>
  <string>Speech is recognized on-device to set goals and to stop sessions by voice.</string>
</dict>
</plist>
PLIST

# Ad-hoc sign the full bundle so Info.plist and Resources are properly bound (helps TCC persistence).
# Sign with a stable identity when one is configured (Developer ID for releases, or a local
# self-signed "AntiDive Local Signing" cert). Ad-hoc ("-") signatures change identity on every
# build, which makes macOS silently drop Accessibility/Screen Recording/Input Monitoring grants.
SIGN_IDENTITY="${ANTIDIVE_SIGN_IDENTITY:--}"
if [[ "${SIGN_IDENTITY}" == "-" ]]; then
  echo "WARNING: ad-hoc signing; macOS privacy permissions will reset on every build." >&2
fi
codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_DIR}"

echo "==> Packaging ${ARCHIVE_NAME} and SHA256SUMS"
cd "${BUILD_DIR}"
ditto -c -k --sequesterRsrc --keepParent "AntiDive.app" "${ARCHIVE_NAME}"
shasum -a 256 "${ARCHIVE_NAME}" > SHA256SUMS

echo "==> Done:"
echo "  App bundle: ${APP_DIR}"
echo "  Archive:    ${BUILD_DIR}/${ARCHIVE_NAME}"
echo "  Checksums:  ${BUILD_DIR}/SHA256SUMS"
