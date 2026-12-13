#!/bin/sh
# Sign the update feed for a release that CI drafted, and attach it to the draft. Publishes nothing.
#
#   sh scripts/sign-release.sh 0.1.0
#
# The Release workflow (.github/workflows/release.yml) drafts GitHub release v<version> with a
# notarized disk image. This downloads that image and its manifest, checks the image is the one
# the manifest describes, is notarized, and was built from the commit the tag names, then makes
# appcast.xml with scripts/make-appcast.sh using the update key in the login Keychain, and uploads
# it to the draft. The key never leaves this Mac (ADR 0029). Run scripts/publish-release.sh next.
set -eu
cd "$(dirname "$0")/.."

fail() { printf 'sign-release: %s\n' "$*" >&2; exit 1; }

[ $# -eq 1 ] || fail "usage: sign-release.sh <version>, for example 0.1.0"
version="${1#v}"
tag="v$version"
repo=r-curio/herdly

command -v gh >/dev/null || fail "needs the GitHub CLI (gh), signed in"
git fetch -q origin "refs/tags/$tag:refs/tags/$tag" 2>/dev/null || true
commit=$(git rev-parse -q --verify "$tag^{commit}") || fail "no tag $tag; push it first"
[ "$(gh release view "$tag" --repo "$repo" --json isDraft -q .isDraft 2>/dev/null)" = true ] \
    || fail "$tag is not a draft release; wait for the Release workflow, or it is already published"

work="$PWD/output/release-download/$tag"
rm -rf "$work"
mkdir -p "$work"
gh release download "$tag" --repo "$repo" --dir "$work" \
    --pattern "Herdly-$version.dmg" --pattern "Herdly-$version.manifest.json" --pattern "Herdly-$version.sha256"
(cd "$work" && shasum -a 256 -c --ignore-missing "Herdly-$version.sha256") || fail "the download does not match its checksum"

manifest="$work/Herdly-$version.manifest.json"
built=$(plutil -extract commit raw -o - "$manifest") || fail "the manifest has no commit"
case "$commit" in "$built"*) ;; *) fail "the package was built from $built, but $tag is $commit" ;; esac
[ "$(plutil -extract version raw -o - "$manifest")" = "$version" ] || fail "the package is not version $version"
spctl --assess --type open --context context:primary-signature "$work/Herdly-$version.dmg" 2>/dev/null \
    || fail "Gatekeeper does not accept the disk image"

# Sparkle's signing tools come with the package; the release notes come from the tagged changelog.
[ -x .build/artifacts/sparkle/Sparkle/bin/generate_appcast ] || swift package resolve >/dev/null
[ -x .build/artifacts/sparkle/Sparkle/bin/generate_appcast ] || swift build --product Herdly >/dev/null
git show "$tag:CHANGELOG.md" > "$work/CHANGELOG.md"
HERDLY_CHANGELOG="$work/CHANGELOG.md" sh scripts/make-appcast.sh "$work/Herdly-$version.dmg"

feed="$PWD/output/release/$tag/appcast.xml"
cmp -s "$PWD/output/release/$tag/Herdly-$version.dmg" "$work/Herdly-$version.dmg" || fail "the feed was made for a different image"
gh release upload "$tag" --repo "$repo" --clobber "$feed"
printf '\nSigned the feed and attached it to the draft %s.\nNext: sh scripts/publish-release.sh %s\n' "$tag" "$version"
