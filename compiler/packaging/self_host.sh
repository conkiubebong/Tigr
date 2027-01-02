#!/usr/bin/env bash
# From the repository root. CI uses the same pinned inputs but builds release
# images from a stamped export with build_release.tg.
set -euo pipefail
umask 077

fail() { echo "self-host: $*" >&2; exit 1; }
digest() {
  if command -v sha256sum >/dev/null; then
    sha256sum <"$1" | cut -d' ' -f1
  else
    shasum -a 256 <"$1" | cut -d' ' -f1
  fi
}

prepare=false
seed=
case ${1:-} in
  --prepare-only) prepare=true; shift ;;
  --seed) seed=${2:?expected a seed executable}; shift 2 ;;
esac
[[ $# == 1 ]] || fail 'usage: self_host.sh [--prepare-only | --seed EXECUTABLE] NEW_DIR'
[[ -f compiler/main.tg ]] || fail 'run from the repository root'

suffix=
case "$(uname -sm)" in
  'Darwin arm64') target=macos-arm64 ;;
  'Darwin x86_64') target=macos-x64 ;;
  'Linux x86_64') target=linux-x64 ;;
  MINGW*' x86_64'|MSYS*' x86_64') target=windows-x64; suffix=.exe ;;
  *) fail "unsupported host $(uname -sm)" ;;
esac

revision=$(git rev-parse HEAD)
echo "target=$target source=$revision"
roots=(cli compiler compiler/native compiler/runtime)
for name in tigr_pe tigr_bytesutil tigr_sha256 tigr_checksums; do
  path=compiler/modules/$name
  pin=$(git rev-parse "HEAD:$path")
  if [[ ! -e $path/.git || $(git -C "$path" rev-parse HEAD) != "$pin" ]] ||
      ! git diff --quiet HEAD -- "$path"; then
    fail "checkout required: git submodule update --init -- $path ($pin)"
  fi
  echo "$path=$pin"
  roots+=("$path")
done

mkdir -- "$1"
out=$(cd "$1" && pwd -P)
if [[ -z $seed ]]; then
  archive_suffix=$target.tar.gz
  if [[ $target == windows-x64 ]]; then archive_suffix=$target-embeddable.zip; fi
  lock=compiler/packaging/seed.SHA256SUMS
  record=$(awk -v suffix="-$archive_suffix" 'index($2,suffix) { sub(/\r$/, ""); print }' "$lock")
  [[ $record =~ ^([0-9a-f]{64})"  tigr-"(v[0-9]+\.[0-9]+\.[0-9]+)"-$archive_suffix"$ ]] ||
    fail "expected one pinned $target archive in $lock"
  expected=${BASH_REMATCH[1]}
  tag=${BASH_REMATCH[2]}
  archive=tigr-$tag-$archive_suffix
  url=https://github.com/conkiubebong/Tigr/releases/download/$tag
  for file in SHA256SUMS "$archive"; do
    curl -fsSL --retry 3 "$url/$file" -o "$out/$file"
  done
  grep -Fxq "$record" "$out/SHA256SUMS" || fail "release checksum differs from $lock"
  actual=$(digest "$out/$archive")
  [[ $actual == "$expected" ]] || fail "checksum mismatch for $archive"
  echo "archive=$archive sha256=$actual"
  mkdir "$out/home"
  if [[ $target == windows-x64 ]]; then
    "$(cygpath -u "$SYSTEMROOT")/System32/tar.exe" -xf "$out/$archive" -C "$out/home"
  else
    tar -xzf "$out/$archive" --strip-components=1 -C "$out/home"
  fi
  seed=$out/home/daomai$suffix
fi
if [[ $seed != */* ]]; then seed=./$seed; fi
[[ -f $seed && -x $seed ]] || fail "seed is not executable: $seed"
seed_hash=$(digest "$seed")
echo "seed=$seed sha256=$seed_hash"
"$seed" --version
if "$prepare"; then exit 0; fi

# Match build_images in build_release.tg. Darwin's bootstrap parser takes
# --path=DIR and two positional operands, with no build/cache switches.
if [[ $target == macos-* ]]; then
  args=("__bootstrap-$target" --host-compiler)
  for path in "${roots[@]}"; do args+=("--path=$path"); done
  args+=(compiler/main.tg)
else
  args=(build compiler/main.tg)
  for path in "${roots[@]}"; do args+=(--path "$path"); done
  args+=(--no-cache -o)
fi
for i in 1 2 3; do
  stage=$out/stage$i$suffix
  "$seed" "${args[@]}" "$stage"
  stage_hash=$(digest "$stage")
  echo "stage$i sha256=$stage_hash"
  seed=$stage
done
cmp "$out/stage2$suffix" "$out/stage3$suffix" || fail 'stage2 and stage3 differ'
echo "NATIVE-FIXEDPOINT-OK target=$target"

runtime=$PWD/compiler/runtime
cd "$out"
cat > average.tg <<'TG'
def average(a: float, b: float) -> float:
    return (a + b) / 2.0

print(average(1.5, 2.5))
TG
vm=$("$seed" run --interpret --no-cache --path "$runtime" average.tg)
"$seed" build average.tg --path "$runtime" --release --no-cache -o "average$suffix"
native=$("./average$suffix")
[[ ${vm%$'\r'} == 2.0 && ${native%$'\r'} == 2.0 ]] || fail "average: VM=$vm native=$native"
echo 'AVERAGE-OK VM=2.0 native=2.0'
