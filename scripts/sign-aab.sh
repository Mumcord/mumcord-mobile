#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
#
# Signs the unsigned release app bundle (AAB, for Google Play) and checks the result:
#
#   scripts/sign-aab.sh <unsigned.aab> <signed.aab>
#
# An app bundle is signed like a JAR file, with jarsigner; apksigner only signs APKs. Google Play
# checks this signature to know that the upload comes from us (the upload key) and then signs the
# APKs it makes with the app signing key. Both are our release key (RELEASING.md, "Upload to
# Google Play"), so APKs from Google Play and from the GitHub release can update each other.
#
# The key comes from the environment, as for scripts/sign-apk.sh:
#   SIGNING_KEYSTORE           path of the keystore file (PKCS12)
#   SIGNING_KEYSTORE_PASSWORD  its password
#   SIGNING_KEY_ALIAS          the key's alias in it
#   SIGNING_KEY_PASSWORD       the key's password (for PKCS12 usually the keystore password)
# The passwords are handed to jarsigner through the environment, so they never appear in a
# command line or the log.
#
# Needs jarsigner of the project's JDK (JAVA_HOME from scripts/setup-android.sh).
set -euo pipefail

die() {
  printf 'sign-aab: %s\n' "$*" >&2
  exit 1
}

unsigned="${1:?usage: sign-aab.sh <unsigned.aab> <signed.aab>}"
signed="${2:?usage: sign-aab.sh <unsigned.aab> <signed.aab>}"
[[ -f "${unsigned}" ]] || die "${unsigned} does not exist"
for var in SIGNING_KEYSTORE SIGNING_KEYSTORE_PASSWORD SIGNING_KEY_ALIAS SIGNING_KEY_PASSWORD; do
  [[ -n "${!var:-}" ]] || die "${var} is not set"
done
[[ -f "${SIGNING_KEYSTORE}" ]] || die "the keystore ${SIGNING_KEYSTORE} does not exist"
jarsigner="${JAVA_HOME:?JAVA_HOME is not set; run: eval \"\$(scripts/setup-android.sh --env)\"}/bin/jarsigner"
[[ -x "${jarsigner}" ]] || die "jarsigner is missing in ${JAVA_HOME}/bin"

# SHA-256 with RSA, as Google Play documents it for upload keys.
"${jarsigner}" -J-Duser.language=en -keystore "${SIGNING_KEYSTORE}" -storetype PKCS12 \
  -storepass:env SIGNING_KEYSTORE_PASSWORD -keypass:env SIGNING_KEY_PASSWORD \
  -sigalg SHA256withRSA -digestalg SHA-256 \
  -signedjar "${signed}" "${unsigned}" "${SIGNING_KEY_ALIAS}" >&2

# Verifying against the keystore and the alias proves that every entry is signed, and signed by
# exactly this key. -strict turns problems of the signature into a failure; what remains are
# warnings that do not apply to an upload (no timestamp, a self-signed certificate). English
# output, so the check below does not depend on the machine's language.
report="$("${jarsigner}" -J-Duser.language=en -verify -strict -keystore "${SIGNING_KEYSTORE}" -storetype PKCS12 \
  -storepass:env SIGNING_KEYSTORE_PASSWORD "${signed}" "${SIGNING_KEY_ALIAS}")" \
  || die "the signature of ${signed} does not verify: ${report:-}"
grep -q '^jar verified\.' <<<"${report}" || die "the signature of ${signed} does not verify: ${report}"
# Captured first: piping keytool straight into `grep -m 1` could fail under pipefail when grep
# stops reading early.
certificate="$("${JAVA_HOME}/bin/keytool" -J-Duser.language=en -printcert -jarfile "${signed}")"
printf 'sign-aab: %s is signed by %s\n' "$(basename "${signed}")" \
  "$(grep -m 1 'SHA256:' <<<"${certificate}" | sed 's/^[[:space:]]*//')" >&2
