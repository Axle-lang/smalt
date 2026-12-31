#!/usr/bin/env bash
# build_shaders.sh — regenerate src/gpu/shaders.axle from shaders/.
#
# Usage:  ./build_shaders.sh <path to glslang>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
glslang="${1:?usage: ./build_shaders.sh <path to glslang>}"
# PYTHON overrides the interpreter; otherwise python3, or python where that is all there is.
python="${PYTHON:-$(command -v python3 || command -v python)}"
cd "$here"
"$python" ../../tools/spirv_tables.py --glslang "$glslang" --include shaders \
    --out src/gpu/shaders.axle --class Shaders --visibility "pub(crate)" \
    --header shaders/spirv_header.txt --doc "fluid's compiled kernels and stages." \
    "water/count.comp:count:Counts the particles of each cell" \
    "sums/sum_up.comp:sumUp:Sums blocks of numbers" \
    "sums/sum_down.comp:sumDown:Adds up the sums of the level above" \
    "water/sort.comp:sort:Puts the particles in the order of their cells" \
    "water/sort16.comp:sort16:The same, with 16-bit floats" \
    "water/density.comp:density:Densities, and who is within reach" \
    "water/density16.comp:density16:The same, with 16-bit floats" \
    "water/force.comp:force:Pushes, moves and counts the particles" \
    "water/force16.comp:force16:The same, with 16-bit floats" \
    "view/drop.vert:dropVertex:A triangle around each particle" \
    "view/drop.frag:dropFragment:The sphere on it" \
    "view/tank.vert:tankVertex:The edges of the tank" \
    "view/tank.frag:tankFragment:Their colour" \
    "view/show.frag:show:The picture of the water behind the frame"
