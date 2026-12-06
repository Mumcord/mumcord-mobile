#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
#
# Writes the third-party notices of a release (plain text):
#
#   scripts/generate-notices.sh <version> <android-sbom> <out-file>     Android
#   scripts/generate-notices.sh --ios <version> <out-file>              iOS
#
# <android-sbom> is the SBOM of the Android libraries in the APK, written by
#   ./gradlew :app:cyclonedxDirectBom   (android/app/build/reports/cyclonedx-direct/bom.json)
# The result is THIRD_PARTY_NOTICES of the repository (fonts, icons, libvpx, dav1d; written by
# hand) with the full texts of the font licences, followed by the Rust crates of the engine
# library for the platform's phone target (cargo-about, configured in about.toml:
# aarch64-linux-android, or aarch64-apple-ios for iOS) and, on Android, the Android libraries
# (scripts/notices.py). The iOS app has no Swift packages or other vendored code. It fails when a
# dependency has a licence that is not accepted in about.toml, so an incompatible dependency is
# noticed at once. The release workflows run it; it also works locally. Needs cargo-about at the
# version in scripts/license-tools.env and python3 (3.11 or later).
set -euo pipefail

die() {
  printf 'generate-notices: %s\n' "$*" >&2
  exit 1
}

usage="usage: generate-notices.sh <version> <android-sbom> <out-file> | --ios <version> <out-file>"
if [[ "${1:-}" == --ios ]]; then
  [[ $# -eq 3 ]] || die "${usage}"
  platform=ios target=aarch64-apple-ios version="$2" android_sbom=""
  out="$3"
else
  [[ $# -eq 3 ]] || die "${usage}"
  platform=android target=aarch64-linux-android version="$1"
  android_sbom="$(realpath "$2")"
  out="$3"
fi
# The output file does not exist yet, which the realpath of macOS refuses.
out="$(cd "$(dirname "${out}")" && pwd)/$(basename "${out}")"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"
# shellcheck source=scripts/license-tools.env
source scripts/license-tools.env

cargo about --version >/dev/null 2>&1 \
  || die "cargo-about is missing; install: cargo install cargo-about --version ${CARGO_ABOUT_VERSION} --locked --features cli"
installed="$(cargo about --version | awk '{print $2}')"
if [[ "${installed}" != "${CARGO_ABOUT_VERSION}" ]]; then
  printf 'generate-notices: warning: cargo-about %s is installed, CI uses %s; the output may differ\n' \
    "${installed}" "${CARGO_ABOUT_VERSION}" >&2
fi

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

# --target replaces the targets of about.toml, so only the crates of this platform's library count.
cargo about generate --locked --manifest-path bridge/Cargo.toml --format json --target "${target}" \
  --output-file "${tmp}/rust.json" \
  || die "cargo-about failed. If it reports 'failed to satisfy license requirements', a Rust dependency uses a licence that is not accepted in about.toml: replace the dependency, or add the licence only after checking that it is compatible with the AGPL-3.0"

args=(--platform "${platform}" --version "${version}" --static THIRD_PARTY_NOTICES --about-config about.toml
  --font-licence "Instrument Sans=design/fonts/instrument-sans/OFL.txt"
  --font-licence "Bricolage Grotesque=design/fonts/bricolage-grotesque/OFL.txt"
  --rust "${tmp}/rust.json" --out "${out}")
[[ -z "${android_sbom}" ]] || args+=(--android "${android_sbom}")
python3 -I scripts/notices.py "${args[@]}"
printf 'generate-notices: wrote %s\n' "${out}" >&2
