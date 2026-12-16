#!/bin/sh
set -eu
here="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
# FEX builds in the Autorun checkout around this repository (or $AUTORUN), whose
# fex/ holds the Horizon patch and the ABI the runtime shares with it.
autorun="${AUTORUN:-$(git -C "$here" rev-parse --show-superproject-working-tree)}"
[ -n "$autorun" ] || { echo "Not inside an Autorun checkout; set AUTORUN." >&2; exit 1; }
horizon_wine="$autorun/horizon-wine"
source_dir="${WINE_NX_FEX_DIR:-$horizon_wine/toolchains/fex-2612.1}"
build="${WINE_NX_FEX_BUILD_DIR:-$horizon_wine/toolchains/build-fex-2612.1-horizon}"
wow64_build="$build-wow64"
revision=89de358992ff7d14a789010f320d067866d9697d
patch="$horizon_wine/fex/horizon.patch"

if [ -n "${WINE_NX_LLVM_MINGW:-}" ]; then
    export PATH="$WINE_NX_LLVM_MINGW/bin:$PATH"
fi
for tool in git cmake ninja python3 llvm-readobj llvm-strip arm64ec-w64-mingw32-clang arm64ec-w64-mingw32-clang++ aarch64-w64-mingw32-clang aarch64-w64-mingw32-clang++; do
    command -v "$tool" >/dev/null || { echo "Missing $tool; set WINE_NX_LLVM_MINGW." >&2; exit 1; }
done
if [ ! -d "$source_dir/.git" ]; then
    if [ -e "$source_dir" ]; then
        echo "Refusing to overwrite $source_dir" >&2
        exit 1
    fi
    mkdir -p "$source_dir"
    git -C "$source_dir" init -q
    git -C "$source_dir" remote add origin https://github.com/FEX-Emu/FEX.git
    git -C "$source_dir" fetch --depth=1 origin "$revision"
    git -C "$source_dir" checkout -q --detach FETCH_HEAD
fi
if [ "$(git -C "$source_dir" rev-parse HEAD)" != "$revision" ]; then
    echo "FEX must be at $revision; no files were reset." >&2
    exit 1
fi
# The patch last applied is kept beside the checkout, so a changed patch
# replaces it; any other change to FEX is left alone.
applied="$source_dir/.git/horizon-applied.patch"
if git -C "$source_dir" apply --reverse --check "$patch" 2>/dev/null; then
    :
else
    if [ -n "$(git -C "$source_dir" status --porcelain)" ]; then
        if [ -f "$applied" ] && git -C "$source_dir" apply --reverse --check "$applied" 2>/dev/null; then
            git -C "$source_dir" apply --reverse "$applied"
        fi
        if [ -n "$(git -C "$source_dir" status --porcelain)" ]; then
            echo "FEX has unexpected changes; no files were reset." >&2
            exit 1
        fi
    fi
    git -C "$source_dir" apply --check "$patch"
    git -C "$source_dir" apply "$patch"
fi
cp "$patch" "$applied"
git -C "$source_dir" submodule update --init --depth=1 \
    External/fmt External/xxhash External/range-v3 External/unordered_dense \
    External/rpmalloc Source/Common/cpp-optparse
source_dir="$(CDPATH= cd -- "$source_dir" && pwd)"

build_module()
{
    cmake -S "$source_dir" -B "$1" -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE="$source_dir/Data/CMake/toolchain_mingw.cmake" \
        -DMINGW_TRIPLE="$2" -DCMAKE_BUILD_TYPE=Release \
        -DOVERRIDE_VERSION=FEX-2612.1 -DOVERRIDE_HASH="$revision" \
        -DENABLE_LTO=OFF -DBUILD_TESTING=OFF -DBUILD_FEXCONFIG=OFF \
        -DENABLE_JEMALLOC_GLIBC_ALLOC=OFF -DENABLE_OFFLINE_TELEMETRY=OFF -DTUNE_CPU=none \
        -DFEX_HORIZON=ON -DFEX_HORIZON_ABI_DIR="$horizon_wine/fex"
    cmake --build "$1" --target "$3" -j "${WINE_NX_JOBS:-4}"
}
build_module "$build" arm64ec-w64-mingw32 arm64ecfex
build_module "$wow64_build" aarch64-w64-mingw32 wow64fex
AUTORUN="$autorun" python3 "$here/fex_payload.py" "$source_dir" "$build/Bin/libarm64ecfex.dll" \
    "$wow64_build/Bin/libwow64fex.dll" "$build/payload"
