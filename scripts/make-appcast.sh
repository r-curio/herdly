#!/bin/sh
# Make the signed update feed for one notarized disk image. Publishes nothing.
#
#   sh scripts/make-appcast.sh output/dist/Herdly-<version>+<build>-notarized.dmg
#
# Writes output/release/v<version>/ with Herdly-<version>.dmg, the file to attach to the GitHub
# release v<version>, and appcast.xml, the file to put at the feed address. The feed holds this one
# version; every older copy updates straight to it. Release notes come from the version's section of
# CHANGELOG.md, or the file HERDLY_CHANGELOG names. Both signatures use the private key in the login
# Keychain, which macOS may ask about. Editing appcast.xml afterwards breaks its signature.
# HERDLY_DOWNLOAD_PREFIX replaces the GitHub release's address for an update test (docs/releasing.md).
set -eu
cd "$(dirname "$0")/.."

fail() { printf 'make-appcast: %s\n' "$*" >&2; exit 1; }

[ $# -eq 1 ] || fail "usage: make-appcast.sh <notarized disk image>"
dmg="$1"
manifest="${dmg%.dmg}.manifest.json"
[ -f "$dmg" ] && [ -f "$manifest" ] || fail "need the disk image and its manifest from package-app.sh"
field() { plutil -extract "$1" raw -o - "$manifest" || fail "the manifest has no $1"; }

version=$(field version)
build=$(field build)
[ "$(field notarized)" = true ] || fail "not a notarized package"
[ "$(field dirty_worktree)" = false ] || fail "packaged with uncommitted changes"
[ "$(shasum -a 256 "$dmg" | cut -d' ' -f1)" = "$(field disk_image_sha256)" ] || fail "the disk image is not the one in its manifest"
xcrun stapler validate "$dmg" >/dev/null || fail "the disk image has no notarization ticket"

tools=.build/artifacts/sparkle/Sparkle/bin
[ -x "$tools/generate_appcast" ] || fail "run swift build first, to fetch Sparkle's tools"

prefix="${HERDLY_DOWNLOAD_PREFIX:-https://github.com/r-curio/herdly/releases/download/v$version/}"
case "$prefix" in https://*/) ;; *) fail "HERDLY_DOWNLOAD_PREFIX must start with https:// and end with /" ;; esac

out="$PWD/output/release/v$version"
rm -rf "$out"
mkdir -p "$out"
cp "$dmg" "$out/Herdly-$version.dmg"
awk -v heading="## $version" 'index($0, "## ") == 1 { inside = ($0 == heading || index($0, heading " ") == 1); next } inside' \
    "${HERDLY_CHANGELOG:-CHANGELOG.md}" > "$out/Herdly-$version.md"
grep -q '[^[:space:]]' "$out/Herdly-$version.md" || fail "CHANGELOG.md has no section for $version"

"$tools/generate_appcast" --account dev.rcurio.herdly --maximum-deltas 0 --embed-release-notes \
    --download-url-prefix "$prefix" \
    --link https://github.com/r-curio/herdly -o "$out/appcast.xml" "$out"
rm -f "$out/Herdly-$version.md"

grep -Fq "<sparkle:version>$build</sparkle:version>" "$out/appcast.xml" || fail "the feed does not offer build $build"
grep -Fq "\"${prefix}Herdly-$version.dmg\"" "$out/appcast.xml" || fail "the feed has the wrong download address"
grep -q 'sparkle:edSignature=' "$out/appcast.xml" || fail "the update is not signed"
"$tools/sign_update" --account dev.rcurio.herdly --verify "$out/appcast.xml" || fail "the feed's own signature does not verify"

printf 'Release  v%s (build %s)\nUpload   %s\nFeed     %s -> %s\n' \
    "$version" "$build" "$out/Herdly-$version.dmg" "$out/appcast.xml" "$(field update_feed)"
