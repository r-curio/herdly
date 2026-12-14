# Releasing Herdly

For the maintainer. [ADR 0029](adr/0029-update-herdly-through-sparkle.md) explains how updates are hosted and signed. Nothing here has been used for a public release yet.

A release has three steps, and only the first runs in CI:

1. **Tag.** Pushing `v<version>` runs the [Release workflow](../.github/workflows/release.yml). It tests, builds, signs with Developer ID, notarizes the app and the disk image, and drafts GitHub release `v<version>`. A draft is invisible to users and to the update feed.
2. **Sign the feed on your Mac.** `scripts/sign-release.sh` downloads the draft's disk image, checks it, makes `appcast.xml` with the Sparkle key in your login Keychain, and attaches it to the draft. The Sparkle key never goes to CI (ADR 0029).
3. **Publish.** `scripts/publish-release.sh` publishes the draft, checks that `https://getherdly.app/appcast.xml` now serves exactly that feed and that the disk image downloads, and updates the Homebrew cask.

The feed address redirects to the newest published release's `appcast.xml` (the `herdly-site` route `src/app/appcast.xml/route.ts`), so publishing the release is what offers the update. No site deploy is needed per release.

## Once, before the first release

1. **Back up the update signing key.** It is in the login Keychain as "Private key for signing Sparkle updates", account `dev.rcurio.herdly`. Export it, save the file's contents in a password manager, then delete the file. Anyone with this key can sign a Herdly update.

   ```sh
   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account dev.rcurio.herdly -x ~/Desktop/herdly-update-key.txt
   ```

   ```sh
   rm ~/Desktop/herdly-update-key.txt
   ```

2. **Add the CI secrets** ([below](#ci-secrets)).
3. **Deploy the feedback relay** with `diagnostics` support ([runbook](feedback-relay.md)). An older relay accepts the note and silently drops the diagnostics.
4. **Run the [update test](#test-an-update).**

### CI secrets

The Release workflow runs in the GitHub environment `release`. Add these as secrets there (Settings › Environments › release), or as repository secrets. In the environment you can also require your approval before each release job runs.

| Secret | What it is | How to make it |
| --- | --- | --- |
| `DEVELOPER_ID_P12_BASE64` | Your Developer ID Application certificate and its private key, base64 | In Keychain Access, select "Developer ID Application: …" under My Certificates, File › Export Items…, save as `.p12` with a password, then `base64 -i DeveloperID.p12 \| pbcopy` |
| `DEVELOPER_ID_P12_PASSWORD` | The password you gave the `.p12` | |
| `NOTARY_API_KEY_BASE64` | An App Store Connect API key (`AuthKey_<id>.p8`), base64 | App Store Connect › Users and Access › Integrations › App Store Connect API, Team Keys, role **Developer**. Download the `.p8` once, then `base64 -i AuthKey_<id>.p8 \| pbcopy` |
| `NOTARY_API_KEY_ID` | That key's Key ID | Shown beside the key |
| `NOTARY_API_ISSUER_ID` | Your team's Issuer ID | Shown above the keys list |

Delete the `.p12` and `.p8` files once the secrets are saved. The workflow imports them into a temporary keychain, which it deletes at the end of every run. Without them, the workflow stops with "missing release secret" before building anything. There is **no** secret for the Sparkle key.

The Homebrew tap is [r-curio/homebrew-tap](https://github.com/r-curio/homebrew-tap). `publish-release.sh` pushes to it with your own `gh` sign-in, so it needs no secret either.

## Each release

1. **Prepare.** On an up-to-date `main`, set the version in `HERDLY_VERSION` in both `scripts/build-app.sh` and `scripts/package-app.sh`. In `CHANGELOG.md`, give that version's section its date: `## 0.1.0 (2026-12-20)`. Merge that. The build number is the commit count, so it grows with every merge; Sparkle compares build numbers, not versions.
2. **Dry-run it (optional).** In GitHub, Actions › Release › Run workflow, on `main`, with the version. It runs the tag checks, the tests and an unsigned package, and attaches the release files and notes to the run, with no secrets and no release. Or: `gh workflow run release.yml --repo r-curio/herdly --ref main -f version=0.1.0`.
3. **Tag** that commit on `main` and push the tag:

   ```sh
   git tag -s v0.1.0 -m "Herdly 0.1.0" && git push origin v0.1.0
   ```

   The workflow refuses a tag whose version doesn't match both scripts, whose changelog section is missing or undated, or that isn't on `main`. Notarization takes from a few minutes to about an hour. If a run fails, fix the cause and rerun the job; it replaces the draft's files and never touches a published release. Use `git tag -a` if you don't sign tags.
4. **Check the draft.** Download `Herdly-<version>.dmg` from the draft and run the packaged checks in [MVP acceptance](mvp-acceptance.md) on it.
5. **Sign the feed.** macOS may ask to let Sparkle's tools use the signing key; choose Allow.

   ```sh
   sh scripts/sign-release.sh 0.1.0
   ```

   It refuses an image that doesn't match its checksum or manifest, isn't notarized, or wasn't built from the commit the tag names. Don't edit `appcast.xml` afterwards: its signature would no longer match.
6. **Publish.** This is the step that offers the update to every copy:

   ```sh
   sh scripts/publish-release.sh 0.1.0
   ```

   It stops and says so if the feed address doesn't serve the new feed within two minutes; the release stays published, so fix the site's redirect and run it again. It is safe to rerun.

**For the first release, publish before you announce it or link to the download.** Until a release is published, Check for Updates shows an error. The daily check stays quiet, but a copy whose check failed waits a day before the next one. Once the feed is live, a copy of that same release reads as up to date.

To stop offering a bad release, mark it as a draft or pre-release again (`gh release edit v<version> --draft`); the feed then redirects to the previous release. Copies that already updated stay on the bad build, because Sparkle never goes back to a lower build number; ship a fixed, newer build.

### Update the cask by hand

If `publish-release.sh` couldn't push the cask, render it from `packaging/homebrew/herdly.rb.template` with the version and the disk image's SHA-256 (`shasum -a 256 output/release/v<version>/Herdly-<version>.dmg`) and commit it to `Casks/herdly.rb` in the tap.

### Release from your Mac instead of CI

If CI is unavailable, the local route still works: package and notarize as [Install](install.md#labels) describes, then `sh scripts/make-appcast.sh output/dist/Herdly-<version>+<build>-notarized.dmg`, then create the GitHub release `v<version>` with `output/release/v<version>/Herdly-<version>.dmg` and `appcast.xml` attached, and finish with `sh scripts/publish-release.sh <version>`.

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

3. Make the test feed, then upload both files from `output/release/v0.1.0/` to the test folder (in `herdly-site`, under `public/herdly-update-test/`, deployed on a preview or for the test only):

   ```sh
   HERDLY_DOWNLOAD_PREFIX=https://getherdly.app/herdly-update-test/ sh scripts/make-appcast.sh output/dist/Herdly-0.1.0+<build>-notarized.dmg
   ```

4. Go through [section 3h of MVP acceptance](mvp-acceptance.md#3h-update) and record each result there.
5. Remove the test folder, and replace the test copy with a real build: it keeps asking the test address. Package that real build in a new terminal window, so the test `HERDLY_FEED_URL` isn't still set.
