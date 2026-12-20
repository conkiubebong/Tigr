#!/usr/bin/env bash
# Windows can run this from WSL with the Windows package and scratch on /mnt/c.
# Allow room for the generated directory inside the 100-unit short path.
# Pipe stdout and stderr to tee for a compact log outside the scratch directory.
set -euo pipefail
export LC_ALL=C

keep_scratch=false
if [[ ${1:-} == --keep-scratch ]]; then
  keep_scratch=true
  shift
fi
if [[ $# != 4 || ( ${1:-} != windows && ${1:-} != linux ) ]]; then
  echo "usage: $0 [--keep-scratch] windows|linux DAOMAI DAOMAIUI_ZIP SCRATCH_PARENT" >&2
  exit 2
fi
host=$1
daomai=$(realpath "$2")
official_zip=$(realpath "$3")
scratch_parent=$(realpath -e "$4")
scratch=$(mktemp -d "${scratch_parent%/}/install-matrix.XXXXXXXX")
lock=$scratch/official.lock
official=tigr_daomaiui
package=tigr_matrix_fixture

fail() { echo "install reliability: $*" >&2; exit 1; }
hash() { sha256sum "$1" | cut -d ' ' -f 1; }

cleanup() {
  local status=$?
  if [[ $keep_scratch == true ]]; then
    echo "install reliability: kept scratch=$scratch (exit $status)"
    return
  fi
  local resolved
  if [[ $scratch == "${scratch_parent%/}"/install-matrix.???????? ]] &&
      resolved=$(realpath -e "$scratch") && [[ $resolved == "$scratch" ]]; then
    rm -rf -- "$scratch" || fail "cannot remove matrix scratch: $scratch"
    echo "install reliability: cleaned scratch=$scratch (exit $status)"
  else
    fail "cannot verify matrix scratch for cleanup: $scratch"
  fi
}
trap cleanup EXIT

source_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
sed 's/\r$//' "$source_root/tigr.modules.lock" >"$lock"
# Read one canonical package record, regardless of the order of its fields.
pin=$(awk -v package="$official" '
  function emit() {
    if (fields["name"] != package) return
    matches++
    if (seen["name"] != 1 || seen["version"] != 1 ||
        seen["url"] != 1 || seen["sha256"] != 1) invalid = 1
    print fields["version"], fields["url"], fields["sha256"]
  }
  /^\[/ {
    if (in_package) emit()
    delete fields
    delete seen
    in_package = ($0 == "[[package]]")
  }
  in_package && /^[[:space:]]*(name|version|url|sha256)[[:space:]]*=[[:space:]]*"[^"]*"[[:space:]]*$/ {
    key = $0
    sub(/^[[:space:]]*/, "", key)
    sub(/[[:space:]]*=.*/, "", key)
    value = $0
    sub(/^[^"]*"/, "", value)
    sub(/"[[:space:]]*$/, "", value)
    fields[key] = value
    seen[key]++
  }
  END { if (in_package) emit(); if (matches != 1 || invalid) exit 1 }
' "$lock") || fail "expected exactly one complete $official lock record"
read -r tag url digest <<<"$pin"
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && $digest =~ ^[0-9a-f]{64}$ ]] ||
  fail "invalid version or digest for $official"
[[ $url =~ ^https://api\.github\.com/repos/conkiubebong/tigr_daomaiui/releases/assets/[0-9]+$ ||
   $url == "https://github.com/conkiubebong/$official/releases/download/$tag/$official-$tag.zip" ]] ||
  fail "invalid release URL for $official $tag"
[[ $(hash "$official_zip") == "$digest" ]] || fail 'official ZIP digest mismatch'
echo "install reliability host=$host pin=$official $tag sha256=$digest"
"$daomai" --version

hex=$(printf '%s\n%s' "$tag" "$digest" | sha256sum | cut -d ' ' -f 1)
legacy_receipt=.tigr-installed-$hex
if [[ $host == windows ]]; then
  # Encode all 32 digest bytes independently of the installer.
  compact_receipt=.r-$(
    for ((i = 0; i < ${#hex}; i += 2)); do
      printf '%b' "\\x${hex:i:2}"
    done | base32 | tr 'A-Z' 'a-z' | tr -d '=\n'
  )
fi

host_path() {
  if [[ $host == linux ]]; then
    printf '%s\n' "$1"
  elif command -v wslpath >/dev/null; then
    wslpath -m "$1"
  else
    cygpath -m "$1"
  fi
}

check_run() {
  local wanted=$1 expected=$2 actual=0
  shift 2
  timeout 180 "$@" >"$scratch/command.log" 2>&1 || actual=$?
  if [[ $actual != "$wanted" ]] || ! grep -Fq -- "$expected" "$scratch/command.log"; then
    tail -n 12 "$scratch/command.log" >&2
    fail "expected exit $wanted and '$expected' from $* in $PWD, got $actual"
  fi
}

check_stages() {
  local installed=$1
  local -a paths=(modules/* modules/.[!.]* tigr.modules.lock.tmp-* modules-replaced/*)
  local path
  for path in "${paths[@]}"; do
    if [[ -e $path && $path != "modules/$installed" ]]; then
      fail "transaction left $path in $PWD"
    fi
  done
}

for width in 100 158; do
  base=$(host_path "$scratch")
  [[ ${#base} -lt $((width - 1)) ]] || fail "scratch parent is too deep for $width units"
  printf -v suffix '%*s' "$((width - ${#base} - 1))" ''
  project=$scratch/${suffix// /a}
  mkdir "$project"
  (
    cd "$project"
    cp "$lock" tigr.modules.lock
    cp tigr.modules.lock lock.expected
    check_run 0 "Installed $official $tag" "$daomai" install "$official-${tag#v}"
    receipt=$legacy_receipt
    if [[ $host == windows && $width == 158 ]]; then
      receipt=$compact_receipt
    fi
    test -d "modules/$official/$receipt"
    for file in bridge.tg ws_codec.tg; do
      entry=examples/web_mcp_project/$file
      unzip -p "$official_zip" "$entry" | cmp - "modules/$official/$entry"
    done
    cmp lock.expected tigr.modules.lock
    check_stages "$official"
    for repeat in 01 02 03; do
      check_run 0 "$official $tag is already installed" "$daomai" install "$official-${tag#v}"
      cmp lock.expected tigr.modules.lock
      test -d "modules/$official/$receipt"
      check_stages "$official"
      echo "PASS official path=$width repeat=$repeat receipt=$receipt"
    done
  )
done

# Compile a fixture-only CLI against the same installer, with its fetch
# implementation replaced in a scratch overlay. No test errors use the network.
overlay=$scratch/overlay
mkdir "$overlay"
cp "$source_root"/cli/*.tg "$overlay"
sed '/^def install_fetch(/,/^def install_json_space(/{ /^def install_json_space(/!d; }' \
  "$source_root/cli/install_release.tg" >"$overlay/install_release.tg"
cat "$source_root/compiler/tests/install_matrix_transport.tg" >>"$overlay/install_release.tg"
[[ $(grep -c '^def install_fetch(' "$overlay/install_release.tg") == 1 ]]
if grep -q 'host_curl_spawn(' "$overlay/install_release.tg"; then
  fail 'scratch installer still contains the network transport'
fi
fixture=$scratch/install-fixture
features=()
target=linux-x64
if [[ $host == windows ]]; then
  fixture+=.exe
  target=windows-x64
  features=(--features matrix-windows)
fi
paths=(--path "$(host_path "$overlay")")
for folder in compiler compiler/native compiler/pipeline compiler/interp compiler/wasm \
  vendor/tigr_pe vendor/tigr_bytesutil vendor/tigr_sha256 vendor/tigr_checksums; do
  paths+=(--path "$folder")
done
(
  cd "$source_root"
  timeout 180 "$daomai" build compiler/tests/install_matrix_cli.tg \
    --target "$target" --no-cache "${features[@]}" "${paths[@]}" -o "$(host_path "$fixture")"
)

mkdir "$scratch/payload"
printf 'print("fixture")\n' >"$scratch/payload/matrix_fixture.tg"
git -C "$scratch/payload" init -q
git -C "$scratch/payload" add -- matrix_fixture.tg
git -C "$scratch/payload" -c user.name=Fixture -c user.email=fixture@example.invalid \
  -c commit.gpgsign=false commit -qm 'Benign package payload'
git -C "$scratch/payload" archive --format=zip -0 HEAD >"$scratch/valid.zip"
printf 'ordinary text, not a ZIP\n' >"$scratch/malformed.zip"
valid=$(hash "$scratch/valid.zip")
malformed=$(hash "$scratch/malformed.zip")

fixture_manifest() {
  local version=$1 checksum=$2
  printf '{"name":"%s","imports":["matrix_fixture"],"versions":{"%s":{"url":"https://github.com/conkiubebong/%s/releases/download/%s/%s-%s.zip","sha256":"%s"}}}\n' \
    "$package" "$version" "$package" "$version" "$package" "$version" "$checksum" >fixture-update.json
}

mkdir "$scratch/tag-fallback"
(
  cd "$scratch/tag-fallback"
  cp "$scratch/valid.zip" fixture.zip
  fixture_manifest v0.0.1 "$valid"
  check_run 1 'cannot read update.json for v0.0.2' "$fixture" "$package-0.0.2"
  check_stages ''
  test ! -e tigr.modules.lock

  fixture_manifest v0.0.2 "$malformed"
  mv fixture-update.json fixture-registry.json
  fixture_manifest v0.0.1 "$valid"
  check_run 1 'release ZIP SHA-256 mismatch' "$fixture" "$package-0.0.2"
  check_stages ''
  test ! -e tigr.modules.lock

  fixture_manifest v0.0.2 "$valid"
  mv fixture-update.json fixture-registry.json
  printf '{"name":"wrong_module","versions":{}}\n' >fixture-update.json
  touch fixture-disallow-registry
  check_run 1 'check the version and repository access' "$fixture" "$package-0.0.2"
  check_stages ''
  test ! -e tigr.modules.lock
  rm fixture-disallow-registry

  fixture_manifest v0.0.1 "$valid"
  check_run 0 "Installed $package v0.0.2" "$fixture" "$package-0.0.2"
  grep -Fxq 'version = "v0.0.2"' tigr.modules.lock
  grep -Fxq "sha256 = \"$valid\"" tigr.modules.lock
  check_stages "$package"
  echo 'PASS tagged registry fallback, digest and module identity'
)

for round in 01 02 03; do
  mkdir "$scratch/round-$round"
  (
    cd "$scratch/round-$round"
    fixture_manifest v0.0.1 "$valid"
    cp "$scratch/valid.zip" fixture.zip
    check_run 0 "Installed $package v0.0.1" "$fixture" "$package-0.0.1"
    printf 'previous package must survive\n' >"modules/$package/keep.txt"
    cp tigr.modules.lock lock.expected
    cp -R "modules/$package" previous
    check_stages "$package"

    fixture_manifest v0.0.2 "$valid"
    rm fixture.zip
    check_run 1 'cannot download the release ZIP' "$fixture" "$package-0.0.2"
    cmp lock.expected tigr.modules.lock
    diff -r previous "modules/$package"
    check_stages "$package"

    cp "$scratch/malformed.zip" fixture.zip
    check_run 1 'release ZIP SHA-256 mismatch' "$fixture" "$package-0.0.2"
    cmp lock.expected tigr.modules.lock
    diff -r previous "modules/$package"
    check_stages "$package"

    fixture_manifest v0.0.2 "$malformed"
    check_run 1 'missing ZIP central directory' "$fixture" "$package-0.0.2"
    cmp lock.expected tigr.modules.lock
    diff -r previous "modules/$package"
    check_stages "$package"

    fixture_manifest v0.0.2 "$valid"
    cp "$scratch/valid.zip" fixture.zip
    touch block-lock-publication
    check_run 1 'lockfile path is a directory' "$fixture" "$package-0.0.2"
    cmp lock.expected lock.preserved
    diff -r previous "modules/$package"
    check_stages "$package"
    rmdir tigr.modules.lock
    mv lock.preserved tigr.modules.lock
    rm block-lock-publication
    check_run 0 "$package v0.0.1 is already installed" "$fixture" "$package-0.0.1"
    cmp lock.expected tigr.modules.lock
    check_stages "$package"
    echo "PASS offline round=$round missing, digest, malformed, and lock rollback"
  )
done
