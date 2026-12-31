#!/usr/bin/env bash
# build_shaders.sh — regenerate src/scene/shaders.axle from shaders/.
#
# Usage:  ./build_shaders.sh <path to glslang>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
glslang="${1:?usage: ./build_shaders.sh <path to glslang>}"
# PYTHON overrides the interpreter; otherwise python3, or python where that is all there is.
python="${PYTHON:-$(command -v python3 || command -v python)}"
cd "$here"
"$python" ../../tools/spirv_tables.py --glslang "$glslang" --include shaders -I ../../shaders \
    --out src/scene/shaders.axle --class Shaders --visibility "pub(crate)" \
    --header shaders/spirv_header.txt --doc "compute_draw's compiled stages." \
    "kernels/waves.comp:waves:The kernel that makes the heights" \
    "kernels/paint.comp:paint:The kernel that paints the picture" \
    "stages/relief.vert:reliefVertex:The grid, raised by the heights" \
    "stages/relief.frag:reliefFragment:The picture on it" \
    "stages/veil.frag:veil:The pass that covers the frame with the picture"
