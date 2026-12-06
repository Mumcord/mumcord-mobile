#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
#
# Checks that a release app bundle (AAB, for Google Play) is the product, by the same rules as
# the release APK:
#
#   scripts/check-release-aab.sh <aab> <versionName> <versionCode> <mapping.txt> [<notices>]
#
# bundletool turns the bundle into the one APK that holds all of it (a universal APK); Google Play
# makes its APKs from the same content. scripts/check-release-apk.sh then checks that APK:
# application id, version, not debuggable, native code for arm64-v8a only, no debug-only code,
# the third-party notices. Before that, the bundle itself must hold only the app's base module
# and the R8 map of this build, so nothing outside the universal APK reaches Google Play
# unchecked.
#
# Needs bundletool (BUNDLETOOL_JAR: path of bundletool-all-<version>.jar; the release workflow
# downloads a pinned version), java (JAVA_HOME) and what check-release-apk.sh needs.
set -euo pipefail

die() {
  printf 'check-release-aab: %s\n' "$*" >&2
  exit 1
}

usage="usage: check-release-aab.sh <aab> <versionName> <versionCode> <mapping.txt> [<notices>]"
aab="${1:?${usage}}"
version_name="${2:?${usage}}"
version_code="${3:?${usage}}"
mapping="${4:?${usage}}"
notices="${5:-}"
[[ -f "${aab}" ]] || die "${aab} does not exist"
[[ -f "${mapping}" ]] || die "${mapping} does not exist"
[[ -f "${BUNDLETOOL_JAR:-}" ]] || die "BUNDLETOOL_JAR does not name bundletool's jar file"
java="${JAVA_HOME:?JAVA_HOME is not set; run: eval \"\$(scripts/setup-android.sh --env)\"}/bin/java"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

# Only the base module, the bundle's configuration and its metadata; a second module or an asset
# pack would be delivered by Google Play next to the checked APK.
unexpected="$(unzip -Z1 "${aab}" | grep -v -E '^(base/|BUNDLE-METADATA/|BundleConfig\.pb$|META-INF/)' || true)"
[[ -z "${unexpected}" ]] || die "the bundle holds more than the base module: ${unexpected//$'\n'/ }"

# The R8 map inside the bundle is what Google Play uses to read crash reports; it must be the
# map the APK check uses, i.e. the bundle and the APK come from the same R8 run.
bundled_map="BUNDLE-METADATA/com.android.tools.build.obfuscation/proguard.map"
unzip -q -o "${aab}" "${bundled_map}" -d "${tmp}" 2>/dev/null || die "the bundle has no R8 map (${bundled_map})"
cmp -s "${mapping}" "${tmp}/${bundled_map}" || die "the R8 map in the bundle is not ${mapping}"

"${java}" -jar "${BUNDLETOOL_JAR}" build-apks --mode=universal \
  --bundle="${aab}" --output="${tmp}/universal.apks" >&2
unzip -q -o "${tmp}/universal.apks" universal.apk -d "${tmp}" || die "bundletool made no universal APK"

"${REPO_ROOT}/scripts/check-release-apk.sh" "${tmp}/universal.apk" "${version_name}" "${version_code}" \
  "${mapping}" ${notices:+"${notices}"}
printf 'check-release-aab: %s is the same product\n' "$(basename "${aab}")" >&2
