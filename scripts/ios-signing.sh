#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
#
# Makes the App Store signing of the iOS release available to Xcode for one build, and takes it
# away again (RELEASING.md, "iOS release"):
#
#   scripts/ios-signing.sh install <certificate.p12> <profile.mobileprovision>
#       creates a temporary keychain with the distribution certificate, puts it into the
#       keychain search list and installs the provisioning profile where Xcode looks for it.
#       The certificate's password comes from IOS_CERTIFICATE_PASSWORD. Prints the profile's
#       UUID, which scripts/export-ios.sh needs.
#   scripts/ios-signing.sh remove
#       deletes the keychain (which also takes it out of the search list) and the installed
#       profile. Safe to run when nothing was installed.
#
# The keychain lives at ${IOS_SIGNING_KEYCHAIN:-${TMPDIR}/mumcord-signing.keychain-db}; install and
# remove must see the same value. The login keychain and the user's own profiles are never
# changed, only added to and taken from. Never prints the password or the key.
#
# The profile must be an App Store profile of the app app.mumcord.mobile that has not expired;
# with IOS_TEAM_ID set, also one of that team.
set -euo pipefail

BUNDLE_ID="app.mumcord.mobile"
KEYCHAIN="${IOS_SIGNING_KEYCHAIN:-${TMPDIR:-/tmp}/mumcord-signing.keychain-db}"
# Xcode 16 and later read the profiles from here; older versions from
# ~/Library/MobileDevice/Provisioning Profiles. The profile goes to both.
PROFILE_DIRS=("${HOME}/Library/Developer/Xcode/UserData/Provisioning Profiles"
  "${HOME}/Library/MobileDevice/Provisioning Profiles")
# Apple's intermediate certificate that issues distribution certificates. Without it in a keychain
# the certificate is not trusted and Xcode does not offer it for signing; not every Mac (or
# runner image) has it, so it goes into the signing keychain too, checked by its SHA-256.
WWDR_URL="https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer"
WWDR_SHA256="dcf21878c77f4198e4b4614f03d696d89c66c66008d4244e1b99161aac91601f"
# Remembers which profile file install created, so remove takes away only that one.
INSTALLED_LIST="${KEYCHAIN%.keychain-db}.profiles"

log() { printf '==> %s\n' "$*" >&2; }
die() {
  printf 'ios-signing: %s\n' "$*" >&2
  exit 1
}

# Prints one value of the profile's property list; fails when it has no such key.
profile_value() {
  plutil -extract "$2" raw -o - "$1" 2>/dev/null
}

install() {
  local certificate="$1" profile="$2" plist uuid team expires app_id keychain_password
  [[ -f "${certificate}" ]] || die "${certificate} does not exist"
  [[ -f "${profile}" ]] || die "${profile} does not exist"
  [[ -n "${IOS_CERTIFICATE_PASSWORD:-}" ]] || die "IOS_CERTIFICATE_PASSWORD is not set"
  [[ ! -e "${KEYCHAIN}" ]] || die "${KEYCHAIN} already exists; run 'scripts/ios-signing.sh remove' first"

  tmp="$(mktemp -d)"
  trap 'rm -rf "${tmp}"' EXIT
  plist="${tmp}/profile.plist"
  security cms -D -i "${profile}" >"${plist}" 2>/dev/null || die "${profile} is not a provisioning profile"
  uuid="$(profile_value "${plist}" UUID)"
  team="$(profile_value "${plist}" TeamIdentifier.0)"
  app_id="$(profile_value "${plist}" Entitlements.application-identifier)"
  expires="$(profile_value "${plist}" ExpirationDate)"
  [[ "${app_id}" == "${team}.${BUNDLE_ID}" ]] || die "the profile is for ${app_id}, not ${team}.${BUNDLE_ID}"
  [[ -z "${IOS_TEAM_ID:-}" || "${team}" == "${IOS_TEAM_ID}" ]] || die "the profile belongs to the team ${team}, not ${IOS_TEAM_ID}"
  # Development and ad-hoc profiles list devices; an App Store profile lists none.
  if profile_value "${plist}" ProvisionedDevices >/dev/null || [[ "$(profile_value "${plist}" Entitlements.get-task-allow)" != false ]]; then
    die "the profile is not an App Store profile"
  fi
  # Both in UTC as 2027-12-06T12:14:21Z, so they compare as text.
  if [[ ! "${expires}" > "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ]]; then
    die "the profile expired on ${expires}; renew it (RELEASING.md)"
  fi
  log "Profile '$(profile_value "${plist}" Name)' (${uuid}), team ${team}, valid until ${expires}"

  log "Creating the signing keychain"
  # Nobody types this password: it only unlocks the keychain for this build.
  keychain_password="$(openssl rand -hex 24)"
  security create-keychain -p "${keychain_password}" "${KEYCHAIN}"
  # No automatic locking during a long build.
  security set-keychain-settings "${KEYCHAIN}"
  security unlock-keychain -p "${keychain_password}" "${KEYCHAIN}"
  curl --fail --location --silent --show-error --output "${tmp}/wwdr.cer" "${WWDR_URL}"
  echo "${WWDR_SHA256}  ${tmp}/wwdr.cer" | shasum -a 256 --check --quiet - ||
    die "Apple's intermediate certificate from ${WWDR_URL} has an unexpected checksum"
  security import "${tmp}/wwdr.cer" -k "${KEYCHAIN}" >/dev/null
  security import "${certificate}" -k "${KEYCHAIN}" -f pkcs12 -P "${IOS_CERTIFICATE_PASSWORD}" \
    -T /usr/bin/codesign -T /usr/bin/security >/dev/null
  # Lets codesign use the key without a password prompt.
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "${keychain_password}" "${KEYCHAIN}" >/dev/null
  # The keychain goes in front of the existing search list, which stays as it was.
  local search_list=()
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line#\"}"
    search_list+=("${line%\"}")
  done < <(security list-keychains -d user)
  security list-keychains -d user -s "${KEYCHAIN}" "${search_list[@]}"
  grep -q 'Apple Distribution' <<<"$(security find-identity -v -p codesigning "${KEYCHAIN}")" ||
    die "the certificate is no valid Apple Distribution identity"

  local dir
  for dir in "${PROFILE_DIRS[@]}"; do
    mkdir -p "${dir}"
    if [[ ! -e "${dir}/${uuid}.mobileprovision" ]]; then
      cp "${profile}" "${dir}/${uuid}.mobileprovision"
      printf '%s\n' "${dir}/${uuid}.mobileprovision" >>"${INSTALLED_LIST}"
    fi
  done
  printf '%s\n' "${uuid}"
}

remove() {
  local file
  if [[ -e "${KEYCHAIN}" ]]; then
    security delete-keychain "${KEYCHAIN}" || rm -f "${KEYCHAIN}"
    log "Removed the signing keychain"
  fi
  if [[ -f "${INSTALLED_LIST}" ]]; then
    while IFS= read -r file; do
      rm -f "${file}"
    done <"${INSTALLED_LIST}"
    rm -f "${INSTALLED_LIST}"
    log "Removed the provisioning profile"
  fi
}

[[ "$(uname -s)" == "Darwin" ]] || die "needs macOS"
case "${1:-}" in
  install)
    [[ $# -eq 3 ]] || die "usage: ios-signing.sh install <certificate.p12> <profile.mobileprovision>"
    install "$2" "$3" ;;
  remove) remove ;;
  *) die "usage: ios-signing.sh install <certificate.p12> <profile.mobileprovision> | remove" ;;
esac
