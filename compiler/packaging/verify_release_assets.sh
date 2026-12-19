#!/usr/bin/env bash
# Verify the exact release contract before an asset is uploaded or published.
set -euo pipefail

if [[ $# -lt 2 || $# -gt 4 ]]; then
  echo "usage: verify_release_assets.sh DIST VERSION [EXPECTED_COMMIT] [REPOSITORY]" >&2
  exit 2
fi

dist=$1
version=$2
expected_commit=${3:-}
repository=${4:-${GITHUB_WORKSPACE:-}}
prefix="tigr-v${version}/"

fail() { echo "release asset verification: $*" >&2; exit 1; }
[[ -d $dist ]] || fail "asset directory does not exist: $dist"

expected=$(mktemp)
actual=$(mktemp)
gz_listing=$(mktemp)
xz_listing=$(mktemp)
trap 'rm -f "$expected" "$actual" "$gz_listing" "$xz_listing"' EXIT
cat >"$expected" <<EOF
SHA256SUMS
daomai-v${version}-linux-x64
setup-tigr-v${version}.exe
tigr-v${version}-android-arm64.tar.gz
tigr-v${version}-android-armv7.tar.gz
tigr-v${version}-linux-x64.tar.gz
tigr-v${version}-macos-arm64.tar.gz
tigr-v${version}-macos-x64.tar.gz
tigr-v${version}-source.tar.gz
tigr-v${version}-source.tar.xz
tigr-v${version}-windows-x64-embeddable.zip
EOF

find "$dist" -maxdepth 1 -type f -printf '%f\n' | LC_ALL=C sort >"$actual"
if ! cmp -s "$expected" "$actual"; then
  echo 'expected assets:' >&2; cat "$expected" >&2
  echo 'actual assets:' >&2; cat "$actual" >&2
  fail 'asset manifest differs from the required 11-file set'
fi

sum_lines=$(wc -l <"$dist/SHA256SUMS" | tr -d ' ')
[[ $sum_lines == 10 ]] || fail "SHA256SUMS has $sum_lines entries; expected 10"
if command -v sha256sum >/dev/null 2>&1; then
  (cd "$dist" && sha256sum -c SHA256SUMS)
else
  (cd "$dist" && shasum -a 256 -c SHA256SUMS)
fi

check_tar() {
  archive=$1
  listing=$2
  [[ -s $listing ]] || fail "empty source archive listing: $archive"
  while IFS= read -r entry; do
    entry=${entry%/}
    [[ $entry == "$prefix"* ]] || fail "$archive contains entry outside $prefix: $entry"
  done <"$listing"
  grep -Fxq "${prefix}cli/tool_update.tg" "$listing" || fail "$archive lacks cli/tool_update.tg under $prefix"
  grep -Fxq "${prefix}compiler/packaging/build_release.tg" "$listing" || fail "$archive lacks build_release.tg under $prefix"
  version_text=$(tar -xOf "$archive" "${prefix}cli/tool_update.tg")
  grep -Fqx "DAOMAI_VERSION = \"$version\"" <<<"$version_text" || fail "$archive has the wrong DAOMAI_VERSION"
}

tar -tzf "$dist/tigr-v${version}-source.tar.gz" >"$gz_listing"
tar -tJf "$dist/tigr-v${version}-source.tar.xz" >"$xz_listing"
check_tar "$dist/tigr-v${version}-source.tar.gz" "$gz_listing"
check_tar "$dist/tigr-v${version}-source.tar.xz" "$xz_listing"

if [[ -n $expected_commit ]]; then
  [[ $expected_commit =~ ^[0-9a-fA-F]{40}$ ]] || fail "expected commit is not a full SHA: $expected_commit"
  if [[ -n $repository ]]; then
    [[ -d $repository/.git ]] || fail "repository is not a Git checkout: $repository"
    actual_commit=$(git -C "$repository" rev-parse HEAD)
    [[ $actual_commit == "$expected_commit" ]] || fail "checkout $actual_commit does not match source commit $expected_commit"
    if [[ -n ${GITHUB_REF_NAME:-} && ${GITHUB_REF_TYPE:-} == tag ]]; then
      tag_commit=$(git -C "$repository" rev-parse "${GITHUB_REF_NAME}^{commit}")
      [[ $tag_commit == "$expected_commit" ]] || fail "tag ${GITHUB_REF_NAME} points to $tag_commit, expected $expected_commit"
    fi
  fi
fi

echo "RELEASE-ASSETS-OK version=$version files=11 source_archives=2"
