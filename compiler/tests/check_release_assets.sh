#!/usr/bin/env bash
set -euo pipefail

verifier=$(cd "$(dirname "${BASH_SOURCE[0]}")/../packaging" && pwd)/verify_release_assets.sh
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
unset GITHUB_REF_NAME GITHUB_REF_TYPE

version=0.0.1
root=tigr-v$version
dist=$work/dist
repo=$work/repo
mkdir -p "$dist" "$repo/cli" "$repo/compiler/packaging" "$repo/compiler/modules/tigr_daomaiui/daomaiui"
printf '# fixture\n' >"$repo/compiler/modules/tigr_daomaiui/daomaiui/__init__.tg"
git init -q "$repo"
git -C "$repo" config core.autocrlf false
printf 'DAOMAI_VERSION = "%s"\n' "$version" >"$repo/cli/tool_update.tg"
printf '# fixture\n' >"$repo/compiler/packaging/build_release.tg"
git -C "$repo" add .
git -C "$repo" -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false commit -qm original
commit=$(git -C "$repo" rev-parse HEAD)
git -C "$repo" archive --prefix="$root/" HEAD >"$work/source.tar"

(
  cd "$dist"
  touch "daomai-v$version-linux-x64" "setup-tigr-v$version.exe" "$root-windows-x64-embeddable.zip"
  for target in android-arm64 android-armv7 linux-x64 macos-arm64 macos-x64; do
    touch "$root-$target.tar.gz"
  done
)

install_sources() {
  gzip -c "$1" >"$dist/$root-source.tar.gz"
  xz -c "$2" >"$dist/$root-source.tar.xz"
  (cd "$dist" && sha256sum ./*.exe ./*.zip ./*.tar.gz ./*.tar.xz "daomai-v$version-linux-x64" |
    sed 's/  \.\//  /' >SHA256SUMS)
}

expect_rejected() {
  local reason=$1
  local checkout=${2:-$repo}
  if bash "$verifier" "$dist" "$version" "$commit" "$checkout" >"$work/verifier.log" 2>&1; then
    echo "expected failure: $reason" >&2
    exit 1
  fi
  grep -F -- "$reason" "$work/verifier.log" || { cat "$work/verifier.log" >&2; exit 1; }
}

install_sources "$work/source.tar" "$work/source.tar"
bash "$verifier" "$dist" "$version" "$commit" "$repo"
linked=$work/linked
git -C "$repo" worktree add -q --detach "$linked" "$commit"
[[ -f $linked/.git ]]
bash "$verifier" "$dist" "$version" "$commit" "$linked"
git -C "$linked" -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false commit -qm unrelated --allow-empty
expect_rejected 'does not match source commit' "$linked"

git -C "$repo" archive --prefix="$root-other/" HEAD >"$work/wrong-root.tar"
install_sources "$work/wrong-root.tar" "$work/source.tar"
expect_rejected 'contains entry outside'

printf 'fixture\n' >"$work/probe"
cp "$work/source.tar" "$work/traversal.tar"
tar -rf "$work/traversal.tar" --transform "s|^probe$|$root/../probe|" -C "$work" probe
install_sources "$work/source.tar" "$work/traversal.tar"
expect_rejected 'contains an unsafe member path'

ln -s ../probe "$work/link"
cp "$work/source.tar" "$work/link.tar"
tar -rf "$work/link.tar" --transform "flags=r;s|^link$|$root/link|" -C "$work" link
install_sources "$work/link.tar" "$work/source.tar"
expect_rejected 'contains an unsupported member type'

cp "$work/source.tar" "$work/different.tar"
tar -rf "$work/different.tar" --transform "s|^probe$|$root/probe|" -C "$work" probe
install_sources "$work/source.tar" "$work/different.tar"
expect_rejected 'gzip and xz source archives differ'

git -C "$repo" -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false commit -qm different --allow-empty
git -C "$repo" archive --prefix="$root/" HEAD >"$work/wrong-commit.tar"
git -C "$repo" checkout -q --detach "$commit"
install_sources "$work/wrong-commit.tar" "$work/wrong-commit.tar"
expect_rejected 'has Git archive commit'

install_sources "$work/source.tar" "$work/source.tar"
sed -i '2d' "$dist/SHA256SUMS"
head -1 "$dist/SHA256SUMS" >>"$dist/SHA256SUMS"
expect_rejected 'SHA256SUMS must list each release payload exactly once'

echo 'RELEASE-ASSET-FIXTURES-OK'
