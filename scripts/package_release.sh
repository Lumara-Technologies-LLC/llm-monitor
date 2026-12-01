#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-1.0.0}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DIST_DIR="${REPO_ROOT}/dist"
APP_BUNDLE="${REPO_ROOT}/build/LLMMonitor.app"
ZIP_NAME="LLMMonitor-v${VERSION}-macos-arm64.zip"
DMG_NAME="LLMMonitor-v${VERSION}-macos-arm64.dmg"
DMG_STAGING="${DIST_DIR}/dmg-staging"

cd "${REPO_ROOT}"

bash "${SCRIPT_DIR}/build_app.sh"

rm -rf "${DIST_DIR}"
mkdir -p "${DIST_DIR}" "${DMG_STAGING}"

ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${DIST_DIR}/${ZIP_NAME}"

cp -R "${APP_BUNDLE}" "${DMG_STAGING}/LLMMonitor.app"
ln -s /Applications "${DMG_STAGING}/Applications"
hdiutil create \
    -volname "LLMMonitor ${VERSION}" \
    -srcfolder "${DMG_STAGING}" \
    -ov \
    -format UDZO \
    "${DIST_DIR}/${DMG_NAME}" >/dev/null
rm -rf "${DMG_STAGING}"

(
    cd "${DIST_DIR}"
    shasum -a 256 "${DMG_NAME}" "${ZIP_NAME}" > SHA256SUMS.txt
)

echo "Packaged release artifacts in ${DIST_DIR}:"
ls -lh "${DIST_DIR}"
cat "${DIST_DIR}/SHA256SUMS.txt"
