#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
#
# Signs the iOS release archive for the App Store and exports the .ipa that goes to TestFlight
# (RELEASING.md, "iOS release"):
#
#   scripts/export-ios.sh <Mumcord.xcarchive> <output folder> <team id> <profile UUID>
#
# The archive comes from `scripts/build-ios.sh --archive`; the distribution certificate and the
# profile must be installed (scripts/ios-signing.sh install, which prints the UUID). Signing is
# manual: Xcode signs the app with the profile named here and the "Apple Distribution"
# certificate of the team, never with anything it would pick or create on its own. The export
# options are written at build time, so no team or profile is kept in the repository.
#
# Result: <output folder>/Mumcord.ipa, plus Xcode's ExportOptions.plist and DistributionSummary.plist.
set -euo pipefail

BUNDLE_ID="app.mumcord.mobile"

die() {
  printf 'export-ios: %s\n' "$*" >&2
  exit 1
}

usage="usage: export-ios.sh <Mumcord.xcarchive> <output folder> <team id> <profile UUID>"
[[ $# -eq 4 ]] || die "${usage}"
archive="$1" output="$2" team="$3" profile="$4"
[[ -d "${archive}/Products/Applications/Mumcord.app" ]] || die "${archive} is no archive of the app"
[[ "${team}" =~ ^[A-Z0-9]{10}$ ]] || die "'${team}' is not a team id"
[[ "${profile}" =~ ^[0-9a-fA-F-]{36}$ ]] || die "'${profile}' is not a profile UUID"

mkdir -p "${output}"
options="$(mktemp -d)/ExportOptions.plist"
trap 'rm -rf "$(dirname "${options}")"' EXIT

# app-store-connect: the build for TestFlight and the App Store. The build number stays as the
# archive has it (the release workflow sets it); Xcode must not count it up by itself. The
# embedded bridge framework is signed with the same certificate and needs no profile.
plutil -create xml1 "${options}"
plutil -insert method -string app-store-connect "${options}"
plutil -insert destination -string export "${options}"
plutil -insert teamID -string "${team}" "${options}"
plutil -insert signingStyle -string manual "${options}"
plutil -insert signingCertificate -string "Apple Distribution" "${options}"
plutil -insert provisioningProfiles -dictionary "${options}"
plutil -insert "provisioningProfiles.${BUNDLE_ID//./\\.}" -string "${profile}" "${options}"
plutil -insert manageAppVersionAndBuildNumber -bool NO "${options}"
plutil -insert uploadSymbols -bool YES "${options}"
plutil -insert stripSwiftSymbols -bool YES "${options}"

xcodebuild -exportArchive \
  -archivePath "${archive}" \
  -exportPath "${output}" \
  -exportOptionsPlist "${options}"
[[ -f "${output}/Mumcord.ipa" ]] || die "Xcode exported no Mumcord.ipa"
printf 'Exported %s\n' "${output}/Mumcord.ipa" >&2
