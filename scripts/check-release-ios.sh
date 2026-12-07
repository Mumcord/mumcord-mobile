#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
#
# Checks that an iOS release build is the product and nothing else (RELEASING.md, "iOS release"):
#
#   scripts/check-release-ios.sh <Mumcord.xcarchive> <version> <build number> [<notices>]
#       the unsigned archive of `scripts/build-ios.sh --archive`
#   scripts/check-release-ios.sh <Mumcord.ipa> <version> <build number> <team id> <profile UUID> [<notices>]
#       the signed export of scripts/export-ios.sh, as it goes to TestFlight
#
# Both:
# - the app app.mumcord.mobile and its framework app.mumcord.mobile.bridge, with the version and
#   build number of the release, built for iPhoneOS (not the simulator)
# - every program and library inside for arm64 iPhones and iPads only: no simulator code
# - none of the debug-only code (ios/Mumcord/Debug, the fake engine and its launch switches)
# - no test bundles and no app extensions
# - the generated third-party notices for About -> Third-party licences (THIRD_PARTY_NOTICES.txt
#   in the app, from `scripts/generate-notices.sh --ios`), not the hand-written part that every
#   other build carries; with <notices>, exactly that file. The release workflow always passes it
# The .ipa also:
# - signed by an "Apple Distribution" certificate of the team, and the signature verifies
# - with the App Store profile of that UUID embedded, which has not expired
# - entitlements for the App Store: the app id of the team, TestFlight allowed, no debugger
# Checks that the Info.plist answers Apple's encryption question (ITSAppUsesNonExemptEncryption = NO).
set -euo pipefail

BUNDLE_ID="app.mumcord.mobile"
BRIDGE_ID="app.mumcord.mobile.bridge"

die() {
  printf 'check-release-ios: %s\n' "$*" >&2
  exit 1
}
ok() { printf 'ok: %s\n' "$*"; }

usage="usage: check-release-ios.sh <Mumcord.xcarchive> <version> <build number> [<notices>] | <Mumcord.ipa> <version> <build number> <team id> <profile UUID> [<notices>]"
[[ $# -ge 3 && $# -le 6 ]] || die "${usage}"
input="$1" version="$2" build_number="$3"

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

case "${input}" in
  *.xcarchive)
    [[ $# -le 4 ]] || die "${usage}"
    notices="${4:-}"
    app="${input}/Products/Applications/Mumcord.app"
    signed=false ;;
  *.ipa)
    [[ $# -ge 5 ]] || die "${usage}"
    team="$4" profile_uuid="$5" notices="${6:-}"
    [[ -f "${input}" ]] || die "${input} does not exist"
    ditto -x -k "${input}" "${tmp}/ipa"
    app="${tmp}/ipa/Payload/Mumcord.app"
    signed=true ;;
  *) die "${usage}" ;;
esac
[[ -d "${app}" ]] || die "no Mumcord.app in ${input}"
bridge="${app}/Frameworks/MumcordBridge.framework"
[[ -d "${bridge}" ]] || die "the app does not contain MumcordBridge.framework"

value() {
  plutil -extract "$2" raw -o - "$1" 2>/dev/null
}

# Identity and version of a bundle.
check_bundle() {
  local bundle="$1" id="$2" plist="$1/Info.plist"
  [[ "$(value "${plist}" CFBundleIdentifier)" == "${id}" ]] ||
    die "$(basename "${bundle}") has the bundle id $(value "${plist}" CFBundleIdentifier), expected ${id}"
  [[ "$(value "${plist}" CFBundleShortVersionString)" == "${version}" ]] ||
    die "$(basename "${bundle}") has the version $(value "${plist}" CFBundleShortVersionString), expected ${version}"
  [[ "$(value "${plist}" CFBundleVersion)" == "${build_number}" ]] ||
    die "$(basename "${bundle}") has the build number $(value "${plist}" CFBundleVersion), expected ${build_number}"
  [[ "$(value "${plist}" CFBundleSupportedPlatforms.0)" == iPhoneOS && "$(value "${plist}" DTPlatformName)" == iphoneos ]] ||
    die "$(basename "${bundle}") is not built for iPhoneOS"
  ok "$(basename "${bundle}"): ${id} ${version} (${build_number}) for iPhoneOS"
}
check_bundle "${app}" "${BUNDLE_ID}"
check_bundle "${bridge}" "${BRIDGE_ID}"

# Every Mach-O file: arm64 only, for iOS devices (platform IOS, not IOSSIMULATOR).
binaries=0
while IFS= read -r -d '' file; do
  [[ "$(file -b "${file}")" == Mach-O* ]] || continue
  binaries=$((binaries + 1))
  archs="$(lipo -archs "${file}")"
  [[ "${archs}" == arm64 ]] || die "${file#"${app}/"} contains ${archs}, expected arm64 only"
  platforms="$(xcrun vtool -show-build "${file}" | awk '$1 == "platform" { print $2 }' | sort -u | paste -sd ' ' -)"
  [[ "${platforms}" == IOS ]] || die "${file#"${app}/"} is built for ${platforms:-no platform}, expected IOS"
done < <(find "${app}" -type f -print0)
((binaries >= 2)) || die "found ${binaries} programs in the app, expected the app and the bridge at least"
ok "${binaries} programs, all arm64 for iOS devices"

if [[ -n "$(find "${app}" \( -name '*.xctest' -o -name '*.appex' -o -name PlugIns \) -print -quit)" ]]; then
  die "the app contains test bundles or extensions: $(find "${app}" \( -name '*.xctest' -o -name '*.appex' -o -name PlugIns \) | head -n 3)"
fi
ok "no test bundles or extensions"

# The debug launch switches and the fake engine exist only in DEBUG builds (ios/Mumcord/Debug).
for marker in mumcordFakeEngine FakeEngine mumcordSetupDone; do
  if grep -q -a -F "${marker}" "${app}/Mumcord"; then
    die "the app contains debug-only code (${marker})"
  fi
done
ok "no debug-only code"

# The generated notices have the Rust crates of the bridge for iOS and no note of a development
# build (ios/project.yml, phase "Bundle third-party notices").
bundled="${app}/THIRD_PARTY_NOTICES.txt"
[[ -s "${bundled}" ]] || die "the app has no third-party notices (THIRD_PARTY_NOTICES.txt) or they are empty"
if grep -q -F '(development build)' "${bundled}" ||
  ! grep -q -F 'RUST CRATES (compiled into the bridge framework, MumcordBridge.framework)' "${bundled}"; then
  die "the app carries only the hand-written notices; build it with MUMCORD_NOTICES_FILE from 'scripts/generate-notices.sh --ios'"
fi
if [[ -n "${notices}" ]]; then
  cmp -s "${notices}" "${bundled}" || die "the notices in the app are not the generated ${notices}"
fi
ok "generated third-party notices ($(grep -c -E '^  [^ ]+ [0-9]' "${bundled}") crates and libraries named)"

encryption="$(value "${app}/Info.plist" ITSAppUsesNonExemptEncryption || echo "not set")"
# The app declares itself exempt (RELEASING.md, "Export compliance"); without the entry every
# build would stop at Missing Compliance in App Store Connect.
[[ "${encryption}" == "false" ]] || die "ITSAppUsesNonExemptEncryption must be false (NO), but it is ${encryption}"

[[ "${signed}" == true ]] || exit 0

codesign --verify --deep --strict "${app}" || die "the signature of the app does not verify"
info="$(codesign -d --verbose=2 "${app}" 2>&1)"
authority="$(sed -n 's/^Authority=//p' <<<"${info}" | head -n 1)"
[[ "${authority}" == "Apple Distribution: "*"(${team})" ]] ||
  die "the app is signed by '${authority}', expected an Apple Distribution certificate of the team ${team}"
[[ "$(sed -n 's/^TeamIdentifier=//p' <<<"${info}")" == "${team}" ]] || die "the signature is not of the team ${team}"
bridge_authority="$(codesign -d --verbose=2 "${bridge}" 2>&1 | sed -n 's/^Authority=//p' | head -n 1)"
[[ "${bridge_authority}" == "${authority}" ]] || die "the bridge is signed by '${bridge_authority}', not '${authority}'"
ok "signed by ${authority}"

security cms -D -i "${app}/embedded.mobileprovision" >"${tmp}/profile.plist" 2>/dev/null ||
  die "the app has no embedded provisioning profile"
[[ "$(value "${tmp}/profile.plist" UUID)" == "${profile_uuid}" ]] ||
  die "the embedded profile is $(value "${tmp}/profile.plist" UUID), expected ${profile_uuid}"
if value "${tmp}/profile.plist" ProvisionedDevices >/dev/null; then
  die "the embedded profile lists devices: it is no App Store profile"
fi
expires="$(value "${tmp}/profile.plist" ExpirationDate)"
[[ "${expires}" > "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ]] || die "the embedded profile expired on ${expires}"
ok "embedded profile '$(value "${tmp}/profile.plist" Name)' (${profile_uuid}), valid until ${expires}"

codesign -d --entitlements "${tmp}/entitlements.plist" --xml "${app}" 2>/dev/null
entitlement() { value "${tmp}/entitlements.plist" "$1" || echo missing; }
[[ "$(entitlement application-identifier)" == "${team}.${BUNDLE_ID}" ]] ||
  die "the entitlement application-identifier is $(entitlement application-identifier)"
[[ "$(entitlement com\\.apple\\.developer\\.team-identifier)" == "${team}" ]] ||
  die "the entitlement com.apple.developer.team-identifier is $(entitlement com\\.apple\\.developer\\.team-identifier)"
[[ "$(entitlement get-task-allow)" == false ]] || die "the app allows a debugger (get-task-allow)"
[[ "$(entitlement beta-reports-active)" == true ]] || die "the app is not allowed in TestFlight (beta-reports-active)"
ok "entitlements for the App Store and TestFlight"
