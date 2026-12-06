#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
#
# Writes the SBOM (CycloneDX 1.6, JSON) of a release:
#
#   scripts/generate-sbom.sh <version> <android-sbom> <out-file>     Android
#   scripts/generate-sbom.sh --ios <version> <out-file>              iOS
#
# <android-sbom> is the SBOM of the Android libraries in the APK, written by
#   ./gradlew :app:cyclonedxDirectBom   (android/app/build/reports/cyclonedx-direct/bom.json)
# This script adds the Rust crates compiled into the engine library for the platform's phone
# target (cargo-cyclonedx, target aarch64-linux-android or aarch64-apple-ios, without build-only
# crates) and the C libraries built into it: libvpx and dav1d (scripts/build-codecs.sh) and
# libopus (vendored by the opusic-sys crate). The iOS app has no Swift packages or other vendored
# code, so its SBOM is the app, the bridge framework and these. scripts/sbom-merge.py puts them
# into one document. The release workflows run it; it also works locally. Needs cargo-cyclonedx
# at the version in scripts/license-tools.env, jq and python3.
set -euo pipefail

die() {
  printf 'generate-sbom: %s\n' "$*" >&2
  exit 1
}

usage="usage: generate-sbom.sh <version> <android-sbom> <out-file> | --ios <version> <out-file>"
if [[ "${1:-}" == --ios ]]; then
  [[ $# -eq 3 ]] || die "${usage}"
  target=aarch64-apple-ios version="$2" platform_args=(--platform ios)
  out="$3"
else
  [[ $# -eq 3 ]] || die "${usage}"
  target=aarch64-linux-android version="$1"
  platform_args=(--platform android --android "$(realpath "$2")")
  out="$3"
fi
# The output file does not exist yet, which the realpath of macOS refuses.
out="$(cd "$(dirname "${out}")" && pwd)/$(basename "${out}")"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"
# shellcheck source=scripts/license-tools.env
source scripts/license-tools.env

cargo cyclonedx --version >/dev/null 2>&1 \
  || die "cargo-cyclonedx is missing; install: cargo install cargo-cyclonedx --version ${CARGO_CYCLONEDX_VERSION} --locked"

name="sbom-$$"
tmp="$(mktemp -d)"
cleanup() {
  rm -rf "${tmp}"
  # cargo-cyclonedx writes a file next to the Cargo.toml of every workspace member.
  find "${REPO_ROOT}" -maxdepth 3 -name "${name}.json" -delete
}
trap cleanup EXIT

cargo cyclonedx --manifest-path bridge/Cargo.toml --format json --target "${target}" \
  --no-build-deps --spec-version 1.5 --override-filename "${name}" --quiet
mv "bridge/${name}.json" "${tmp}/rust.json"
# cargo-cyclonedx resolves the features of the whole workspace, so it also lists crates that only
# the binding generator or the end-to-end helpers use. cargo tree names exactly the crates of the
# library as the phone build compiles it (the same list as the notices); the SBOM keeps only those.
cargo tree --locked --manifest-path bridge/Cargo.toml --package mumcord-mobile-bridge --target "${target}" \
  --edges normal --prefix none --format '{p}' \
  | awk '{ sub(/^v/, "", $2); print $1 "@" $2 }' | sort -u > "${tmp}/crates.txt"
[[ -s "${tmp}/crates.txt" ]] || die "cargo tree listed no crates"

codec_version() {
  sed -n "s/^${1}_VERSION=\"\(.*\)\"/\1/p" scripts/build-codecs.sh
}
libvpx="$(codec_version LIBVPX)"
dav1d="$(codec_version DAV1D)"
[[ -n "${libvpx}" && -n "${dav1d}" ]] || die "codec versions not found in scripts/build-codecs.sh"

opus_manifest="$(cargo metadata --locked --format-version 1 --filter-platform "${target}" \
  | jq -r '.packages[] | select(.name == "opusic-sys") | .manifest_path')"
[[ -n "${opus_manifest}" ]] || die "opusic-sys not found in the dependency graph"
opus="$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' "$(dirname "${opus_manifest}")/opus/package_version")"
[[ -n "${opus}" ]] || die "libopus version not found in opusic-sys"

python3 -I scripts/sbom-merge.py --version "${version}" "${platform_args[@]}" \
  --rust "${tmp}/rust.json" --crates "${tmp}/crates.txt" --repo-root "${REPO_ROOT}" \
  --native "libvpx|${libvpx}|BSD-3-Clause|pkg:github/webmproject/libvpx@v${libvpx}|VP9 video codec, built by scripts/build-codecs.sh" \
  --native "dav1d|${dav1d}|BSD-2-Clause|pkg:generic/dav1d@${dav1d}?vcs_url=git%2Bhttps://code.videolan.org/videolan/dav1d.git|AV1 video decoder, built by scripts/build-codecs.sh" \
  --native "libopus|${opus}|BSD-3-Clause|pkg:generic/libopus@${opus}?vcs_url=git%2Bhttps://gitlab.xiph.org/xiph/opus.git|Opus audio codec, vendored by the opusic-sys crate" \
  --out "${out}"
printf 'generate-sbom: wrote %s (%s components)\n' "${out}" "$(jq '.components | length' "${out}")" >&2
