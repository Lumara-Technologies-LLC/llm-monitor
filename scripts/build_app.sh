#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_BUNDLE="${REPO_ROOT}/build/LLMMonitor.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
INFO_PLIST="${REPO_ROOT}/Resources/Info.plist"

cd "${REPO_ROOT}"

SWIFT_BUILD_FLAGS=()
if [[ "${LLMMONITOR_DISABLE_SWIFTPM_SANDBOX:-0}" == "1" ]]; then
    SWIFT_BUILD_FLAGS+=(--disable-sandbox)
fi

swift build -c release ${SWIFT_BUILD_FLAGS[@]+"${SWIFT_BUILD_FLAGS[@]}"}
BIN_DIR="$(swift build -c release ${SWIFT_BUILD_FLAGS[@]+"${SWIFT_BUILD_FLAGS[@]}"} --show-bin-path)"
EXECUTABLE_PATH="${BIN_DIR}/LLMMonitor"

if [[ ! -x "${EXECUTABLE_PATH}" ]]; then
    echo "Error: release binary not found at ${EXECUTABLE_PATH}" >&2
    exit 1
fi

if [[ ! -f "${INFO_PLIST}" ]]; then
    echo "Error: Info.plist not found at ${INFO_PLIST}" >&2
    exit 1
fi

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${EXECUTABLE_PATH}" "${MACOS_DIR}/LLMMonitor"
chmod +x "${MACOS_DIR}/LLMMonitor"
cp "${INFO_PLIST}" "${CONTENTS_DIR}/Info.plist"
GIT_COMMIT="$(git -C "${REPO_ROOT}" rev-parse --short HEAD 2>/dev/null || echo unknown)"
/usr/libexec/PlistBuddy -c "Delete :LLMMonitorGitCommit" "${CONTENTS_DIR}/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :LLMMonitorGitCommit string ${GIT_COMMIT}" "${CONTENTS_DIR}/Info.plist"
printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

codesign --force --sign - "${APP_BUNDLE}"

echo "Built and signed ${APP_BUNDLE}"
