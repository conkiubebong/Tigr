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
root="tigr-v${version}"
prefix="$root/"

fail() { echo "release asset verification: $*" >&2; exit 1; }
[[ -d $dist ]] || fail "asset directory does not exist: $dist"
if [[ -n $expected_commit ]]; then
  [[ $expected_commit =~ ^[0-9a-fA-F]{40}$ ]] || fail "expected commit is not a full SHA: $expected_commit"
  expected_commit=${expected_commit,,}
fi

scratch=$(mktemp -d)
expected=$scratch/expected
actual=$scratch/actual
listing=$scratch/listing
gz_tar=$scratch/source-gz.tar
xz_tar=$scratch/source-xz.tar
trap 'rm -f "$expected" "$actual" "$listing" "$gz_tar" "$xz_tar"; rmdir "$scratch"' EXIT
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

# Require one checksum for each release payload before opening any listed paths.
checksum_line='^[0-9a-fA-F]{64} [ *]([^/]+)$'
while IFS= read -r line || [[ -n $line ]]; do
  [[ $line =~ $checksum_line ]] || fail 'invalid SHA256SUMS entry'
  printf '%s\n' "${BASH_REMATCH[1]}"
done <"$dist/SHA256SUMS" >"$actual"
if ! sed '/^SHA256SUMS$/d' "$expected" | cmp -s - <(LC_ALL=C sort "$actual"); then
  fail 'SHA256SUMS must list each release payload exactly once'
fi
if command -v sha256sum >/dev/null 2>&1; then
  (cd "$dist" && sha256sum -c SHA256SUMS)
else
  (cd "$dist" && shasum -a 256 -c SHA256SUMS)
fi

check_tar() {
  local archive=$1 decoder=$2 raw=$3
  local mode _owner _size _date _time entry archive_commit version_text
  local -A members=()
  "$decoder" -dc -- "$archive" >"$raw" || fail "cannot decompress $archive"
  # List names as stored so absolute paths and traversal are visible to the check.
  LC_ALL=C tar --absolute-names --numeric-owner --full-time --quoting-style=escape -tvf "$raw" >"$listing" ||
    fail "cannot list $archive"
  [[ -s $listing ]] || fail "empty source archive listing: $archive"
  while read -r mode _owner _size _date _time entry; do
    case $mode in
      d*|-*) ;;
      *) fail "$archive contains an unsupported member type: $entry" ;;
    esac
    entry=${entry%/}
    if [[ $entry != "$prefix"* && ! ( $entry == "$root" && $mode == d* ) ]]; then
      fail "$archive contains entry outside $prefix: $entry"
    fi
    case "/$entry/" in
      *'/../'*|*'/./'*|*'//'*|*\\*) fail "$archive contains an unsafe member path: $entry" ;;
    esac
    [[ -z ${members[$entry]+present} ]] || fail "$archive contains a duplicate member: $entry"
    members[$entry]=${mode:0:1}
  done <"$listing"
  [[ ${members[${prefix}cli/tool_update.tg]:-} == - ]] || fail "$archive lacks cli/tool_update.tg under $prefix"
  [[ ${members[${prefix}compiler/packaging/build_release.tg]:-} == - ]] || fail "$archive lacks build_release.tg under $prefix"
  [[ ${members[${prefix}compiler/modules/tigr_daomaiui/daomaiui/__init__.tg]:-} == - ]] || fail "$archive lacks the tigr_daomaiui submodule files under $prefix"
  version_text=$(tar -xOf "$raw" "${prefix}cli/tool_update.tg" | grep '^DAOMAI_VERSION[[:space:]]*=') ||
    fail "$archive lacks DAOMAI_VERSION"
  [[ $version_text == "DAOMAI_VERSION = \"$version\"" ]] || fail "$archive has the wrong DAOMAI_VERSION"
  archive_commit=$(git get-tar-commit-id <"$raw") || fail "$archive lacks a Git archive commit"
  [[ $archive_commit =~ ^[0-9a-f]{40}$ ]] || fail "$archive has an invalid Git archive commit: $archive_commit"
  [[ -z $expected_commit || $archive_commit == "$expected_commit" ]] ||
    fail "$archive has Git archive commit $archive_commit, expected $expected_commit"
}

check_tar "$dist/$root-source.tar.gz" gzip "$gz_tar"
check_tar "$dist/$root-source.tar.xz" xz "$xz_tar"
cmp -s "$gz_tar" "$xz_tar" || fail 'gzip and xz source archives differ after decompression'

if [[ -n $expected_commit ]]; then
  if [[ -n $repository ]]; then
    # Git reports "true" with an empty prefix at the root of either checkout layout.
    if ! checkout=$(git -C "$repository" rev-parse --is-inside-work-tree --show-prefix 2>/dev/null) ||
       [[ $checkout != true ]]; then
      fail "repository is not a Git checkout: $repository"
    fi
    actual_commit=$(git -C "$repository" rev-parse --verify 'HEAD^{commit}') ||
      fail "cannot resolve the checkout commit: $repository"
    [[ $actual_commit == "$expected_commit" ]] || fail "checkout $actual_commit does not match source commit $expected_commit"
    if [[ -n ${GITHUB_REF_NAME:-} && ${GITHUB_REF_TYPE:-} == tag ]]; then
      tag_commit=$(git -C "$repository" rev-parse "${GITHUB_REF_NAME}^{commit}")
      [[ $tag_commit == "$expected_commit" ]] || fail "tag ${GITHUB_REF_NAME} points to $tag_commit, expected $expected_commit"
    fi
  fi
fi

echo "RELEASE-ASSETS-OK version=$version files=11 source_archives=2"
