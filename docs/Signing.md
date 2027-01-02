# Verify a Heady release

Each release prepared with the project script has a signed Git tag, a disk image for manual installation and, from build 5, a ZIP for the in-app updater. Each package has its own signed SHA-256 manifest and detached SSH signature. The signed tag includes both manifest entries. The signing key is registered with GitHub for signatures only.

**Release signer** · `icode100`
**Ed25519 fingerprint** · `SHA256:X4jN1kP6aYAuzrhJ+LfsMJ8caYSpRajmSaqY4pujv+g`

## Check the app

Download all eight assets from the release page and the [public allowed signers file](../Resources/allowed_signers) into one folder. Compare the public key with the owner's [GitHub signing keys](https://api.github.com/users/icode100/ssh_signing_keys) through a trusted channel. Run these commands in the download folder, adjusting the version for later releases.

```sh
set -e
dmg=Heady-v0.0.2-macOS-arm64.dmg
update=Heady-v0.0.2-b6-macOS-arm64.zip
ssh-keygen -Y verify -f allowed_signers -I icode100 -n heady-release -s "$dmg.sig" < "$dmg"
ssh-keygen -Y verify -f allowed_signers -I icode100 -n heady-release -s SHA256SUMS.sig < SHA256SUMS
ssh-keygen -Y verify -f allowed_signers -I icode100 -n heady-release -s "$update.sig" < "$update"
ssh-keygen -Y verify -f allowed_signers -I icode100 -n heady-release -s UPDATE-SHA256SUMS.sig < UPDATE-SHA256SUMS
shasum -a 256 -c SHA256SUMS
shasum -a 256 -c UPDATE-SHA256SUMS
```

You can also check the immutable release attestation with a recent GitHub CLI.

```sh
gh release verify-asset v0.0.2 Heady-v0.0.2-macOS-arm64.dmg -R icode100/Heady
gh release verify-asset v0.0.2 Heady-v0.0.2-b6-macOS-arm64.zip -R icode100/Heady
```

These checks authenticate both packages. Apple Developer ID signing and notarization are separate.

## Release process for the owner

Keep this personal repository owner-only for write access. Contributors submit pull requests from forks. GitHub rules require signed commits on main and block force pushes and deletion. Only repository admins can bypass the separate update and PR rule or create tags. The owner is the sole admin. [GitHub grants release management to people with write access](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases), so adding write collaborators changes this guarantee.

Use the release script for each version. The script requires the pinned SSH signature on HEAD and its annotated tag. It checks that GitHub recognizes both signatures and compares all eight draft assets before publishing. GitHub’s manual release UI does not enforce this specific SSH key. Published assets and tags use [GitHub release immutability](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases).

1. Review and sign the final commit on main. Set the marketing version and build number in Resources/Info.plist before committing. Push main.
2. Unlock the signing key in the local SSH agent. Use a public key path for the repository’s `user.signingkey` with Git’s SSH format and enable commit and tag signing. Keep the private key outside the repository.
3. With a clean checkout on an Apple silicon Mac, run `scripts/release.sh prepare path/to/notes.md`. This builds, signs and uploads a draft. The notes file should be committed or outside the working tree.
4. Review the draft, then run `scripts/release.sh publish` from the same checkout.

The initial bundle version `0.0.0` maps to tag `v0`. Use `0.1.0` without a prefix for the next version with that number. GitHub reserves `v0.1.0` for the previous repository's immutable release. Other versions use `v` followed by the three-part version. The update checker accepts either format. Increment the build number for every release.

Version `0.0.1` build 4 uses `v0.0.1`. Build 5 uses `0.0.1` so older clients can still read the tag. For subsequent rebuilds of an already published version set `REBUILD=1` for both prepare and publish. This appends `-build.<number>` to the tag. From build 5 onward, Heady compares versions first and then the build number in the signed ZIP filename. The installer checks the extracted bundle against both numbers before replacement.
