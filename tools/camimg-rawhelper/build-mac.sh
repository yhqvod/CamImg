#!/bin/bash
# build-mac.sh -- CamImg's spkraw-host variant, with the `cfa` command for AI denoise.
#
#   bash tools/camimg-rawhelper/build-mac.sh [libraw-dir] [output-dir]
#
# The binary is the upstream helper's source plus one added command (main.cpp). LibRaw is
# the same pinned snapshot the upstream helper uses, verified by engine/raw-helper/setup-libraw.sh.
# One architecture (the host's) is enough for local validation; CamImg's bundle needs a
# universal build before shipping, which is a separate step.
set -euo pipefail

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
eng="$root/refs/spektra/main"
helper="$eng/engine/raw-helper"

src=${1:-/tmp/camimg-ai/libraw-deps2/LibRaw-42f89c165763272a5482a254c446337f8048e0df}
out=${2:-$root/build/camimg-rawhelper}

# Refuse an unverified tree: the pin is the only thing that makes this reproducible.
manifest="$eng/engine/third_party/libraw-pin/SHA256SUMS"
( cd "$src" && shasum -a 256 -c --quiet "$manifest" ) || {
  echo "build-mac.sh: LibRaw tree at $src is not the pinned one" >&2; exit 1;
}

mkdir -p "$out"
sdk=$(xcrun --sdk macosx --show-sdk-path)
cxx=$(xcrun --sdk macosx --find clang++)
arch=$(uname -m)
common=(-arch "$arch" -isysroot "$sdk" -mmacosx-version-min=13.0 -O2
        -DLIBRAW_NODLL -DSPEKTRALAB_RAW_OPENMP=0 -I"$src")

objs=()
pids=()
while IFS= read -r f; do
  obj="$out/$(echo "${f#$src/src/}" | tr / _ | sed 's/\.cpp$/.o/')"
  objs+=("$obj")
  "$cxx" "${common[@]}" -std=c++17 -w -c "$f" -o "$obj" & pids+=($!)
done < <(find "$src/src" -name '*.cpp' ! -name '*_ph.cpp' | LC_ALL=C sort)

for f in "$helper/shared/io/raw_decoder.cpp" "$helper/shared/io/raw_headroom.cpp" \
         "$helper/shared/white_balance.cpp" "$eng/engine/src/core/json.cpp" "$here/main.cpp"; do
  obj="$out/camimg_$(basename "$f" .cpp).o"
  objs+=("$obj")
  "$cxx" "${common[@]}" -std=c++20 -Wall -Wextra -Wno-unused-private-field \
    -I"$helper/shared" -I"$eng/engine/src" -c "$f" -o "$obj" & pids+=($!)
done

for p in "${pids[@]}"; do wait "$p"; done

"$cxx" -arch "$arch" -isysroot "$sdk" -mmacosx-version-min=13.0 "${objs[@]}" \
  -o "$out/spkraw-host" -Wl,-dead_strip
"$out/spkraw-host" version >/dev/null
codesign --force --sign - "$out/spkraw-host" 2>/dev/null || true
echo "spkraw-host -> $out/spkraw-host ($arch)"
