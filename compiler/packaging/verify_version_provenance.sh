#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 3 ]]; then
  echo 'usage: verify_version_provenance.sh BINARY VERSION SOURCE_COMMIT' >&2
  exit 2
fi
binary=$1
version=$2
source_commit=$3
if [[ ! $source_commit =~ ^[0-9a-f]{40}$ ]]; then
  echo 'Expected a full lowercase source SHA' >&2
  exit 1
fi
output=$("$binary" --version 2>&1)
reported_version=$(sed -n '/^DaoMai /p' <<<"$output")
reported_commit=$(sed -n '/^Build commit: /p' <<<"$output")
reported_state=$(sed -n '/^Build source: /p' <<<"$output")
if [[ $reported_version != "DaoMai $version" || $reported_commit != "Build commit: $source_commit" ||
      ( $reported_state != 'Build source: clean' && $reported_state != 'Build source: dirty' ) ]]; then
  printf 'Expected DaoMai %s, commit %s and a single clean/dirty state; got:\n%s\n' "$version" "$source_commit" "$output" >&2
  exit 1
fi
echo "VERSION-PROVENANCE-OK version=$version commit=$source_commit"
