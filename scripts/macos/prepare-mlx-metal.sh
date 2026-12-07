#!/bin/bash
set -euo pipefail

if [[ "$#" != 2 ]]; then
    printf 'Usage: %s <mlx-swift checkout> <output mlx.metallib>\n' "$0" >&2
    exit 64
fi

shaders="$1/Source/Cmlx/mlx-generated/metal"
output="$2"
[[ -d "$shaders" ]] || { printf 'MLX Swift shader sources are missing. Resolve the package first.\n' >&2; exit 1; }
if ! xcrun --sdk macosx metal --version >/dev/null 2>&1; then
    printf 'Building the DMG requires Xcode with the Metal Toolchain component.\n' >&2
    exit 1
fi

stage="$(mktemp -d "${TMPDIR:-/tmp}/aides-mlx-metal.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
objects=()
index=0
# These are the Swift package's generated, flattened kernels. Its other kernels are JIT-compiled.
while IFS= read -r -d '' source; do
    object="$stage/$index.air"
    xcrun --sdk macosx metal -x metal -fno-fast-math -Wno-c++17-extensions -Wno-c++20-extensions \
        -mmacosx-version-min=15.0 -I "$shaders" -c "$source" -o "$object"
    objects+=("$object")
    index=$((index + 1))
done < <(find "$shaders" -type f -name '*.metal' -print0)

[[ "$index" -gt 0 ]] || { printf 'No MLX Swift shaders were found.\n' >&2; exit 1; }
xcrun --sdk macosx metal -mmacosx-version-min=15.0 "${objects[@]}" -o "$stage/mlx.metallib"
install -m 644 "$stage/mlx.metallib" "$output"
