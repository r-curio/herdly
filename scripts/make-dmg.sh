#!/bin/sh
# Wrap a packaged Herdly.app in a drag-to-Applications disk image.
#
#   sh scripts/make-dmg.sh output/Herdly.app output/dist/Herdly-<version>+<build>-<label>.dmg
#
# HERDLY_SIGNING_IDENTITY signs the image; with HERDLY_NOTARY_PROFILE as well, the image is
# notarized and stapled. Notarizing needs a Developer ID Application identity. Without an identity
# the image is unsigned, which suits only the machine that built it. The app is copied as it is:
# sign and notarize it first (package-app.sh does) so a stapled app ticket travels inside.
set -eu

fail() { printf 'make-dmg: %s\n' "$*" >&2; exit 1; }

[ $# -eq 2 ] || fail "usage: make-dmg.sh <Herdly.app> <output.dmg>"
app="$1"
dmg="$2"
identity="${HERDLY_SIGNING_IDENTITY:-}"
notary_profile="${HERDLY_NOTARY_PROFILE:-}"

[ -x "$app/Contents/MacOS/Herdly" ] || fail "not a Herdly app bundle: $app"
case "$dmg" in *.dmg) ;; *) fail "output must end in .dmg: $dmg" ;; esac
if [ -n "$notary_profile" ]; then
    case "$identity" in
        "Developer ID Application"*) ;;
        *) fail "notarizing the image needs a Developer ID Application identity" ;;
    esac
fi

staging=$(mktemp -d "${TMPDIR:-/tmp}/herdly-dmg.XXXXXX")
trap 'rm -rf "$staging"' EXIT INT TERM
ditto "$app" "$staging/Herdly.app"
ln -s /Applications "$staging/Applications"

mkdir -p "$(dirname "$dmg")"
rm -f "$dmg"
# `diskutil image create from` replaces `hdiutil create -srcfolder`, which on macOS 27 fails with
# "Resource busy" even for a tiny folder. macOS 15 has the command without --volumeName, so look
# for the option itself; hosts that lack it keep using hdiutil.
if diskutil image create from --help 2>/dev/null | grep -q -e '--volumeName'; then
    diskutil image create from --format UDZO --volumeName Herdly "$staging" "$dmg" >/dev/null \
        || fail "diskutil could not create the image"
else
    hdiutil create -volname Herdly -srcfolder "$staging" -fs HFS+ -format UDZO "$dmg" >/dev/null \
        || fail "hdiutil could not create the image"
fi
[ -s "$dmg" ] || fail "no image was written to $dmg"

if [ -n "$identity" ]; then
    codesign --force --timestamp --sign "$identity" "$dmg"
    codesign --verify --strict "$dmg" || fail "image signature does not verify"
fi

if [ -n "$notary_profile" ]; then
    xcrun notarytool submit "$dmg" --keychain-profile "$notary_profile" --wait \
        || fail "image notarization was not accepted"
    xcrun stapler staple "$dmg" || fail "stapling the image failed"
fi

printf 'Disk image %s\n' "$dmg"
