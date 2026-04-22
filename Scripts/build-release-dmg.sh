#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_PATH="${ROOT_DIR}/Vodex.xcodeproj"
SCHEME="Vodex"
APP_NAME="Vodex"
BUILD_DIR="${ROOT_DIR}/build"
ARCHIVE_PATH="${BUILD_DIR}/${APP_NAME}.xcarchive"
APP_EXPORT_DIR="${BUILD_DIR}/release"
APP_PATH="${APP_EXPORT_DIR}/${APP_NAME}.app"
DMG_STAGING_DIR="${BUILD_DIR}/dmg-root"
DMG_PATH="${BUILD_DIR}/${APP_NAME}.dmg"
SHA_PATH="${DMG_PATH}.sha256"

: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your Apple team identifier.}"
: "${DEVELOPER_ID_APPLICATION:?Set DEVELOPER_ID_APPLICATION to your Developer ID Application signing identity.}"

mkdir -p "${BUILD_DIR}"
rm -rf "${ARCHIVE_PATH}" "${APP_EXPORT_DIR}" "${DMG_STAGING_DIR}" "${DMG_PATH}" "${SHA_PATH}"

xcodebuild \
  -project "${PROJECT_PATH}" \
  -scheme "${SCHEME}" \
  -configuration Release \
  -archivePath "${ARCHIVE_PATH}" \
  DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM}" \
  CODE_SIGN_IDENTITY="${DEVELOPER_ID_APPLICATION}" \
  archive

mkdir -p "${APP_EXPORT_DIR}"
cp -R "${ARCHIVE_PATH}/Products/Applications/${APP_NAME}.app" "${APP_PATH}"

codesign --verify --deep --strict --verbose=2 "${APP_PATH}"

mkdir -p "${DMG_STAGING_DIR}"
cp -R "${APP_PATH}" "${DMG_STAGING_DIR}/${APP_NAME}.app"

hdiutil create \
  -volname "${APP_NAME}" \
  -srcfolder "${DMG_STAGING_DIR}" \
  -ov \
  -format UDZO \
  "${DMG_PATH}"

if [[ -n "${NOTARYTOOL_PROFILE:-}" ]]; then
  xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${NOTARYTOOL_PROFILE}" --wait
elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" && -n "${NOTARY_TEAM_ID:-}" ]]; then
  xcrun notarytool submit "${DMG_PATH}" \
    --apple-id "${APPLE_ID}" \
    --password "${APPLE_APP_SPECIFIC_PASSWORD}" \
    --team-id "${NOTARY_TEAM_ID}" \
    --wait
else
  echo "Skipping notarization. Set NOTARYTOOL_PROFILE or APPLE_ID/APPLE_APP_SPECIFIC_PASSWORD/NOTARY_TEAM_ID."
fi

if xcrun stapler staple "${DMG_PATH}"; then
  true
else
  echo "Stapling skipped or failed. Verify notarization status before distribution." >&2
fi

shasum -a 256 "${DMG_PATH}" | tee "${SHA_PATH}"

echo
echo "Archive: ${ARCHIVE_PATH}"
echo "App: ${APP_PATH}"
echo "DMG: ${DMG_PATH}"
echo "SHA256: ${SHA_PATH}"
