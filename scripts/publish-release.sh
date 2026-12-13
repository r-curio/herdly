#!/bin/sh
# Publish a release that scripts/sign-release.sh prepared, check what users now receive, and update
# the Homebrew cask.
#
#   sh scripts/publish-release.sh 0.1.0
#
# Publishing GitHub release v<version> is what offers the update: https://getherdly.app/appcast.xml
# redirects to the newest published release's appcast.xml. The script then checks that the address
# serves exactly the feed sign-release.sh made and that the disk image downloads, and pushes the
# cask (packaging/homebrew/herdly.rb.template) to r-curio/homebrew-tap.
set -eu
cd "$(dirname "$0")/.."

fail() { printf 'publish-release: %s\n' "$*" >&2; exit 1; }

[ $# -eq 1 ] || fail "usage: publish-release.sh <version>, for example 0.1.0"
version="${1#v}"
tag="v$version"
repo=r-curio/herdly
tap=r-curio/homebrew-tap
feed_url="${HERDLY_FEED_URL:-https://getherdly.app/appcast.xml}"
local_feed="$PWD/output/release/$tag/appcast.xml"
local_dmg="$PWD/output/release/$tag/Herdly-$version.dmg"

[ -f "$local_feed" ] && [ -f "$local_dmg" ] || fail "run scripts/sign-release.sh $version first"
assets=$(gh release view "$tag" --repo "$repo" --json assets -q '.assets[].name') || fail "no release $tag"
for name in appcast.xml "Herdly-$version.dmg"; do
    printf '%s\n' "$assets" | grep -Fxq "$name" || fail "the release has no $name; run scripts/sign-release.sh $version"
done

if [ "$(gh release view "$tag" --repo "$repo" --json isDraft -q .isDraft)" = true ]; then
    gh release edit "$tag" --repo "$repo" --draft=false --latest
    printf 'Published %s\n' "$tag"
fi

# GitHub can take a few seconds to serve a newly published release as the latest.
check="$PWD/output/release/$tag/published-appcast.xml"
i=0
until curl -fsSL --max-time 30 "$feed_url" -o "$check" && cmp -s "$check" "$local_feed"; do
    i=$((i + 1))
    [ "$i" -lt 12 ] || fail "$feed_url does not serve the feed for $tag yet. The release is published; check the site's /appcast.xml redirect, then run this again"
    sleep 10
done
printf 'Feed     %s serves the signed feed for %s\n' "$feed_url" "$tag"

download="https://github.com/$repo/releases/download/$tag/Herdly-$version.dmg"
curl -fsSL --max-time 300 "$download" -o "$PWD/output/release/$tag/published.dmg" || fail "can't download $download"
cmp -s "$PWD/output/release/$tag/published.dmg" "$local_dmg" || fail "the published disk image is not the one in the feed"
rm -f "$PWD/output/release/$tag/published.dmg" "$check"
printf 'Download %s\n' "$download"

sha=$(shasum -a 256 "$local_dmg" | cut -d' ' -f1)
tap_dir=$(mktemp -d)
trap 'rm -rf "$tap_dir"' EXIT
gh repo clone "$tap" "$tap_dir" -- -q || fail "can't clone $tap. The release is published; update the cask by hand (docs/releasing.md)"
mkdir -p "$tap_dir/Casks"
sed -e "s/@VERSION@/$version/" -e "s/@SHA256@/$sha/" packaging/homebrew/herdly.rb.template > "$tap_dir/Casks/herdly.rb"
if git -C "$tap_dir" diff --quiet -- Casks/herdly.rb && git -C "$tap_dir" ls-files --error-unmatch Casks/herdly.rb >/dev/null 2>&1; then
    printf 'Cask     already at %s\n' "$version"
else
    git -C "$tap_dir" add Casks/herdly.rb
    git -C "$tap_dir" commit -q -m "herdly $version"
    git -C "$tap_dir" push -q origin HEAD
    printf 'Cask     %s updated to %s\n' "$tap" "$version"
fi
printf '\nHerdly %s is out. Copies installed from a notarized release offer it within a day.\n' "$version"
