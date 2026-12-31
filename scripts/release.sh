#!/bin/bash
# Run on the release owner's Mac, with the signing key unlocked in ssh-agent.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=icode100/Heady
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
tag="v$version"
case "$version" in
    0.0.0) tag=v0 ;;
    0.1.0) tag=0.1.0 ;;
esac
head=$(git rev-parse HEAD)
signers="$PWD/Resources/allowed_signers"
key=$(git config --get user.signingkey)
archive="Heady-$tag-macOS-arm64.dmg"
dir="dist/$tag"
fail() { echo "$*" >&2; exit 1; }
git_release() {
    git -c credential.helper= -c 'credential.helper=!gh auth git-credential' \
        -c gpg.ssh.allowedSignersFile="$signers" "$@"
}
check_signature() {
    ssh-keygen -Y verify -f "$signers" -I icode100 -n heady-release -s "$1.sig" < "$1"
}
verify_files() {
    check_signature "$1/$archive"
    check_signature "$1/SHA256SUMS"
    (cd "$1" && shasum -a 256 -c SHA256SUMS)
    git_release verify-tag "$tag"
    [[ "$(git rev-parse "$tag^{commit}")" == "$head" ]] || fail "Tag is not at HEAD"
    git tag -l --format='%(contents:body)' "$tag" | grep -Fx "$(cat "$1/SHA256SUMS")" >/dev/null || fail "Tag digest differs"
}

[[ "$(git branch --show-current)" == main && -z "$(git status --porcelain)" ]] || fail "Use a clean main checkout"
[[ "$(git remote get-url origin)" == "https://github.com/$repo.git" ]] || fail "Unexpected origin"
[[ "$(gh api user --jq .login)" == icode100 ]] || fail "Owner account required"
[[ "$(gh api repos/$repo/collaborators --paginate --jq '.[] | select(.permissions.push) | .login')" == icode100 ]] || fail "Unexpected write access"
[[ "$(gh api repos/$repo/immutable-releases --jq .enabled)" == true ]] || fail "Enable release immutability"
[[ "$(gh api repos/$repo/commits/main --jq 'select(.commit.verification.verified) | .sha')" == "$head" ]] || fail "Push a verified commit to main first"
[[ "$(uname -m)" == arm64 ]] || fail "Use an Apple silicon Mac for this package"
[[ "$key" == *.pub && -r "$key" ]] || fail "Set user.signingkey to your SSH public key path"
[[ "$(awk '{print $1,$2}' "$key")" == "$(awk '{print $2,$3}' "$signers")" ]] || fail "Wrong key"
git_release verify-commit "$head"

case "${1:-}" in
prepare)
    [[ -f "${2:-}" ]] || fail "Pass a release notes file"
    [[ ! -e "$dir" ]] || fail "Version already staged locally"
    swift run Checks
    ./build.sh --dmg
    scripts/verify-dmg.sh dist/Heady.dmg
    mkdir "$dir"
    cp dist/Heady.dmg "$dir/$archive"
    (cd "$dir" && shasum -a 256 "$archive" > SHA256SUMS)
    for file in "$dir/$archive" "$dir/SHA256SUMS"; do
        ssh-keygen -Y sign -f "$key" -n heady-release "$file"
    done
    git tag -s "$tag" "$head" -m "Heady $tag" -m "$(cat "$dir/SHA256SUMS")"
    verify_files "$dir"
    HEADY_TEST_ASSET="$dir/$archive" swift run Checks
    git_release push origin "refs/tags/$tag"
    gh release create "$tag" --draft --repo "$repo" --target "$head" --verify-tag \
        --title "Heady $tag" --notes-file "$2" "$dir/$archive" "$dir/$archive.sig" "$dir/SHA256SUMS" "$dir/SHA256SUMS.sig"
    ;;
publish)
    verify_files "$dir"
    tagid=$(git rev-parse "$tag")
    [[ "$(gh api "repos/$repo/git/ref/tags/$tag" --jq .object.sha)" == "$tagid" ]] || fail "Tag mismatch"
    [[ "$(gh api "repos/$repo/git/tags/$tagid" --jq .verification.verified)" == true ]] || fail "GitHub could not verify the tag"
    [[ "$(gh release view "$tag" -R "$repo" --json isDraft,assets,author --jq 'select(.isDraft and (.assets|length == 4)) | .author.login')" == icode100 ]] || fail "Check draft and asset count"
    check=$(mktemp -d .build/download.XXXXXXXX)
    gh release download "$tag" -R "$repo" --dir "$check"
    for file in "$archive" "$archive.sig" SHA256SUMS SHA256SUMS.sig; do
        cmp "$dir/$file" "$check/$file"
    done
    verify_files "$check"
    HEADY_TEST_ASSET="$check/$archive" swift run Checks
    scripts/verify-dmg.sh "$check/$archive"
    gh release edit "$tag" --repo "$repo" --draft=false --verify-tag --latest
    ;;
*) fail "Usage: scripts/release.sh prepare NOTES.md | publish" ;;
esac
