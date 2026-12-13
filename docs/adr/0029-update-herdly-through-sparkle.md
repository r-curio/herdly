# Update Herdly through Sparkle

The maintainer chose Sparkle on 2026-12-10 ([issue #424](https://github.com/r-curio/herdly/issues/424)), and the same day agreed the feed host, the signing key, the daily check and its place in the menu and Settings. The update itself, from one notarized build to the next, has not been run yet ([steps](../releasing.md#test-an-update)).

## Why a dependency

Herdly uses macOS and the standard library first, and [Sparkle](https://sparkle-project.org) is its only third-party dependency. macOS has no updater for apps outside the App Store. Replacing a running app safely means checking signatures, extracting, swapping the bundle, asking for permission when the folder needs it, and relaunching. A mistake there runs someone else's code on every user's Mac, so Herdly uses code that many Mac apps already rely on.

- It is pinned to an exact version, 2.10.1, in `Package.swift` and `Package.resolved`. A new version is a reviewed change.
- Only `HerdlyApp` links it, and only `AppUpdater.swift` uses it. `HerdlyCore` and `HerdlyHook` stay free of it; `package-app.sh` fails if the helper links it.
- Its XPC services are for sandboxed apps. Herdly isn't one, so `scripts/embed-sparkle.sh` removes them, then signs what remains from the inside out.

## Which builds may update

Only a copy that macOS confirms is Herdly, signed with a Developer ID Application certificate and notarized, with an https feed address and a valid public key in its `Info.plist` (`UpdatePolicy`). The app checks its own signature at launch, from disk, without the network. In any other copy Sparkle is never created, nothing is contacted, and the menu item and the Updates card are hidden. That covers source builds, CI artifacts, and `signed` packages that were not notarized.

## Where updates come from

- **Feed:** `https://getherdly.app/appcast.xml`, on the maintainer's own domain (chosen 2026-12-10). The address is built into every copy, so it has to outlive any one host. `HERDLY_FEED_URL` in `scripts/build-app.sh` holds it, and `package-app.sh` refuses to notarize a build without a feed. Since 2026-12-14 (maintainer decision) the site answers that address with a redirect to the `appcast.xml` attached to the newest published GitHub release, so publishing a release is what offers it and the site needs no deploy per release. The domain still owns the address: a later host only has to keep answering it. Nothing is published there yet.
- **Downloads:** the notarized disk image on the GitHub release. The feed only links to it.
- **What the hosts see:** an ordinary download request with the Mac's IP address and the Herdly and Sparkle versions. Sparkle's system profile is off.

If the feed can't be reached or is missing, a daily check shows nothing and Herdly tries again the next day. A manual check says "An error occurred in retrieving update information. Please try again later." Checked on 2026-12-10 with Sparkle 2.10.1 in a small test app against the feed address while it answered 404; not yet in a notarized Herdly.

## How updates are signed

- **Apple:** Developer ID and notarization, as for any release.
- **Sparkle:** an EdDSA key used only for Herdly. The public half is in `scripts/build-app.sh`. The private half is in the maintainer's login Keychain (account `dev.rcurio.herdly`), never in the repository or CI. Since 2026-12-14 (maintainer decision) CI builds, signs with Developer ID and notarizes each release from its version tag and leaves it as a draft; the maintainer signs the feed on their own Mac with `scripts/sign-release.sh` and publishes with `scripts/publish-release.sh` ([Releasing](../releasing.md)). Keeping the key out of CI was chosen over a fully automated release. An offline backup is required before the first release ([steps](../releasing.md#once-before-the-first-release)).
- **Checked before anything is opened:** `SUVerifyUpdateBeforeExtraction` checks the image before extracting it. `SURequireSignedFeed` checks the feed and its release notes, so someone who takes over the website or the GitHub release can't offer an update of their own.

If the private key is lost, Sparkle accepts a new key only from a disk image signed with the same Developer ID, and only after the signed feed has failed for 20 days. That is why updates ship as a disk image. Losing the key and the Developer ID certificate together would strand every installed copy.

## What an update may never do

- **Install by itself.** Herdly checks once a day, on by default. A daily check opens no window: the menu item changes to "Update to <version>". Nothing is downloaded or installed until the user chooses Install. `SUAllowsAutomaticUpdates` is off, so Sparkle doesn't offer silent updates.
- **Change an agent's configuration.** An update replaces the app bundle. The new version then does only what every launch already does: it refreshes Herdly's own unchanged helper and applies the existing [always-on Claude usage rule](0027-turn-on-claude-usage-for-set-up-folders-without-a-click.md). A release that needs other hooks or settings goes through the previewed setup.
- **Answer a request.** Relaunching is like quitting: a live request goes back to its agent with no decision.
- **Undo an uninstall.** No check starts once Uninstall is running.

## Considered options

- **Only tell the user about a new version:** no dependency, but every fix depends on the user downloading and replacing the app. Not chosen by the maintainer.
- **The App Store:** requires the sandbox, which rules out reading agent files and installing hooks.
- **The feed on GitHub Releases or Pages:** nothing to host, but the address would belong to GitHub and the repository's name.
- **Silent installs:** Herdly may be holding a live approval, so the user picks the moment.
