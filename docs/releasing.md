# Releasing Herdly

For the maintainer. [ADR 0029](adr/0029-update-herdly-through-sparkle.md) explains how updates are hosted and signed. Nothing here has been used for a public release yet.

## Once, before the first release

1. **Back up the update signing key.** It is in the login Keychain as "Private key for signing Sparkle updates", account `dev.rcurio.herdly`. Export it, save the file's contents in a password manager, then delete the file. Anyone with this key can sign a Herdly update.

   ```sh
   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account dev.rcurio.herdly -x ~/Desktop/herdly-update-key.txt
   ```

   ```sh
   rm ~/Desktop/herdly-update-key.txt
   ```

2. **Get the website ready for the feed.** Every copy you ship asks `https://getherdly.app/appcast.xml` (`HERDLY_FEED_URL` in `scripts/build-app.sh`), so keep the domain. The site has to serve that file unchanged, and every later deploy of the site has to keep it. Don't upload a feed until the first release is published.
3. **Deploy the feedback relay** with `diagnostics` support ([runbook](feedback-relay.md)). An older relay accepts the note and silently drops the diagnostics.
4. **Run the [update test](#test-an-update).**

## Each release

1. On an up-to-date `main`, set the version in `HERDLY_VERSION` in both `scripts/build-app.sh` and `scripts/package-app.sh`. In `CHANGELOG.md`, give that version's section its date: `## 0.1.0 (2026-12-20)`. Merge that. The build number is the commit count, so it grows with every merge; Sparkle compares build numbers, not versions.
2. From a clean checkout of that commit, package and notarize as [Install](install.md#labels) describes.
3. Run the packaged checks in [MVP acceptance](mvp-acceptance.md).
4. Make the feed. macOS may ask to let Sparkle's tools use the signing key.

   ```sh
   sh scripts/make-appcast.sh output/dist/Herdly-<version>+<build>-notarized.dmg
   ```

   This writes `Herdly-<version>.dmg` and `appcast.xml` to `output/release/v<version>/`. It refuses a package that isn't notarized, was built with uncommitted changes, or has no changelog section. Don't edit `appcast.xml` afterwards: its signature would no longer match.
5. Publish the GitHub release `v<version>` with `Herdly-<version>.dmg` attached. Open its download link to check it.
6. Only then upload `appcast.xml` to the feed address. That offers the update to everyone. Check that the published file is the one you made; this prints nothing when they match:

   ```sh
   curl -fsS https://getherdly.app/appcast.xml | cmp - output/release/v<version>/appcast.xml
   ```

**For the first release, do steps 5 and 6 in one sitting, before you announce it or link to the download.** Until the feed is live, Check for Updates shows an error. The daily check stays quiet, but a copy whose check failed waits a day before the next one. Once the feed is live, a copy of that same release reads as up to date.

To stop offering a bad release, put the previous `appcast.xml` back. Copies that already updated stay on the bad build, because Sparkle never goes back to a lower build number; ship a fixed, newer build.

## Test an update

This needs two notarized builds, a Mac where replacing Herdly is fine, and a test folder on the feed's domain that is not the real feed address. It is **not yet run**. Use one clean commit with a 0.1.0 section in the changelog, and set these first:

```sh
export HERDLY_SIGNING_IDENTITY="Developer ID Application: Name (TEAMID)" HERDLY_NOTARY_PROFILE=<profile>
export HERDLY_FEED_URL=https://getherdly.app/herdly-update-test/appcast.xml
```

1. Package the old build:

   ```sh
   HERDLY_VERSION=0.0.9 HERDLY_BUILD=1 sh scripts/package-app.sh
   ```

2. Package the new one:

   ```sh
   sh scripts/package-app.sh
   ```

3. Make the test feed, then upload both files from `output/release/v0.1.0/` to the test folder:

   ```sh
   HERDLY_DOWNLOAD_PREFIX=https://getherdly.app/herdly-update-test/ sh scripts/make-appcast.sh output/dist/Herdly-0.1.0+<build>-notarized.dmg
   ```

4. Go through [section 3h of MVP acceptance](mvp-acceptance.md#3h-update) and record each result there.
5. Remove the test folder, and replace the test copy with a real build: it keeps asking the test address. Package that real build in a new terminal window, so the test `HERDLY_FEED_URL` isn't still set.
