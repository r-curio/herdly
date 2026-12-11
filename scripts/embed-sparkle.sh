#!/bin/sh
# Copy Sparkle.framework into an app bundle, or sign the copy already there.
#
#   sh scripts/embed-sparkle.sh embed <Sparkle.framework> <Herdly.app>
#   sh scripts/embed-sparkle.sh sign <Herdly.app> [identity]
#
# Sparkle's XPC services exist for sandboxed apps. Herdly isn't sandboxed, so they are removed, as
# Sparkle's documentation allows. What remains is signed from the inside out, without --deep, before
# the caller signs the app. Without an identity the signature is ad-hoc.
set -eu

fail() { printf 'embed-sparkle: %s\n' "$*" >&2; exit 1; }

[ $# -ge 2 ] || fail "usage: embed-sparkle.sh embed <Sparkle.framework> <Herdly.app> | sign <Herdly.app> [identity]"
case "$1" in
    embed)
        [ $# -eq 3 ] || fail "embed needs the framework and the app"
        [ -f "$2/Versions/B/Sparkle" ] || fail "not a Sparkle 2 framework: $2"
        framework="$3/Contents/Frameworks/Sparkle.framework"
        mkdir -p "$3/Contents/Frameworks"
        rm -rf "$framework"
        # ditto keeps the framework's symlinks and executable bits.
        ditto "$2" "$framework"
        rm -rf "$framework/XPCServices" "$framework/Versions/B/XPCServices"
        ;;
    sign)
        framework="$2/Contents/Frameworks/Sparkle.framework"
        identity="${3:-}"
        for code in "$framework/Versions/B/Autoupdate" "$framework/Versions/B/Updater.app" "$framework"; do
            [ -e "$code" ] || fail "missing $code"
            if [ -n "$identity" ]; then
                codesign --force --timestamp --options runtime --sign "$identity" "$code"
            else
                codesign --force --sign - "$code"
            fi
        done
        ;;
    *) fail "unknown command: $1" ;;
esac
