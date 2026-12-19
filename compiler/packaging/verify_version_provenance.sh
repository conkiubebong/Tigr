#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 3 ]]; then
  echo 'usage: verify_version_provenance.sh BINARY VERSION SOURCE_COMMIT' >&2
  exit 2
fi
binary=$1
version=$2
source_commit=$3
output=$("$binary" --version 2>&1)
grep -Fq "$version" <<<"$output" || { echo "--version lacks $version: $output" >&2; exit 1; }
grep -Fq "$source_commit" <<<"$output" || { echo "--version lacks source commit $source_commit: $output" >&2; exit 1; }
grep -Eiq '\b(clean|dirty)\b' <<<"$output" || { echo "--version lacks clean/dirty state: $output" >&2; exit 1; }
echo "VERSION-PROVENANCE-OK version=$version commit=$source_commit"
