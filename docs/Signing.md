# Verify a Heady release

Starting with v0.0.2 build 7, the same disk image serves manual installations and Sparkle 2 updates. The maintainer signs the disk image, update feed (`appcast.xml`) and their two SHA-256 manifests with SSH. The signed Git tag includes both manifest entries. Sparkle verifies its own Ed25519 signatures on the feed and image using the [public update key](../Resources/UpdatePublicEDKey.txt) embedded in Heady.

**Release signer** · `icode100`
**Ed25519 fingerprint** · `SHA256:X4jN1kP6aYAuzrhJ+LfsMJ8caYSpRajmSaqY4pujv+g`

## Check the app

Download all eight assets from the release page and the [public allowed signers file](../Resources/allowed_signers) into one folder. Compare the public key with the owner's [GitHub signing keys](https://api.github.com/users/icode100/ssh_signing_keys) through a trusted channel. Run these commands in the download folder, adjusting the version for later releases.

```sh
set -e
dmg=Heady-v0.0.2-build.7-macOS-arm64.dmg
update=appcast.xml
ssh-keygen -Y verify -f allowed_signers -I icode100 -n heady-release -s "$dmg.sig" < "$dmg"
ssh-keygen -Y verify -f allowed_signers -I icode100 -n heady-release -s SHA256SUMS.sig < SHA256SUMS
ssh-keygen -Y verify -f allowed_signers -I icode100 -n heady-release -s "$update.sig" < "$update"
ssh-keygen -Y verify -f allowed_signers -I icode100 -n heady-release -s UPDATE-SHA256SUMS.sig < UPDATE-SHA256SUMS
shasum -a 256 -c SHA256SUMS
shasum -a 256 -c UPDATE-SHA256SUMS
```

You can also check the immutable release attestation with a recent GitHub CLI.

```sh
gh release verify-asset v0.0.2-build.7 Heady-v0.0.2-build.7-macOS-arm64.dmg -R icode100/Heady
gh release verify-asset v0.0.2-build.7 appcast.xml -R icode100/Heady
```

These checks authenticate the disk image and feed. Apple Developer ID signing and notarization are separate. To verify the older ZIP-based updater, follow the [v0.0.2 instructions](https://github.com/icode100/Heady/blob/v0.0.2/docs/Signing.md).

## Release process for the owner

Keep this personal repository owner-only for write access. Contributors submit pull requests from forks. GitHub rules require signed commits on main and block force pushes and deletion. Only repository admins can bypass the separate update and PR rule or create tags. The owner is the sole admin. [GitHub grants release management to people with write access](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases), so adding write collaborators changes this guarantee.

Use the release script for each version. The script requires the pinned SSH signature on HEAD and its annotated tag. It checks that GitHub recognizes both signatures and compares all eight draft assets before publishing. GitHub’s manual release UI does not enforce this specific SSH key. Published assets and tags use [GitHub release immutability](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases).

The release Mac needs the dedicated Sparkle signing key in Keychain under account `app.heady.Headphones.sparkle`. The release script selects this account explicitly. Keep a secure backup of the private key outside the repository. Losing it can prevent existing clients from authenticating later releases. Local tests use disposable keys.

1. Set the version and increment the build number in `Resources/Info.plist`. Add UTF-8 plain-text notes in `docs/<tag>.txt` (up to 16 KiB). The script embeds these in the signed feed. Use a separate Markdown file for the GitHub release. Review and sign the final commit on main, then push main.
2. Unlock the signing key in the local SSH agent. Use a public key path for the repository’s `user.signingkey` with Git’s SSH format and enable commit and tag signing. Keep the private key outside the repository.
3. With a clean checkout on an Apple silicon Mac, run `scripts/release.sh prepare path/to/notes.md` with the relevant notes file. For a rebuild such as v0.0.2 build 7, use the `REBUILD=1` prefix described below. The script builds, signs and verifies the image and feed, pushes the signed tag and uploads a draft.
4. Review the draft, then run `scripts/release.sh publish` from the same checkout, using the same prefix for a rebuild. Each latest release must contain `appcast.xml` because Heady checks `https://github.com/icode100/Heady/releases/latest/download/appcast.xml`.

The initial bundle version `0.0.0` maps to tag `v0`. Use `0.1.0` without a prefix for the next version with that number. GitHub reserves `v0.1.0` for the previous repository's immutable release. Other versions use `v` followed by the three-part version. The update checker accepts either format. Increment the build number for every release.

Version `0.0.1` build 4 uses `v0.0.1`. Build 5 uses `0.0.1`. For subsequent rebuilds of an already published version set `REBUILD=1` for both prepare and publish. This appends `-build.<number>` to the tag. Use the full tag for the notes filename. Sparkle compares build numbers in the signed feed, including when the marketing version stays the same.
