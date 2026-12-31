#!/usr/bin/env bash
# build_shaders.sh — regenerate src/kit/kernels.axle from shaders/.
#
# Usage:  ./build_shaders.sh <path to glslang>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
glslang="${1:?usage: ./build_shaders.sh <path to glslang>}"
# PYTHON overrides the interpreter; otherwise python3, or python where that is all there is.
python="${PYTHON:-$(command -v python3 || command -v python)}"
cd "$here"
"$python" ../../tools/spirv_tables.py --glslang "$glslang" --include shaders \
    --out src/kit/kernels.axle --class Kernels --visibility "pub(crate)" \
    --header shaders/spirv_header.txt --doc "device_check's compiled kernels." \
    "work/step.comp:step:A multiplication and an addition over whole numbers" \
    "work/echo.comp:echo:The push constants, into a buffer" \
    "work/counts.comp:counts:The workgroups of an indirect dispatch, from a buffer" \
    "images/paint.comp:paint:Coordinates, into an image" \
    "images/halve.comp:halve:A level of an image, from the one before it" \
    "images/sample.comp:sample:What a sampler answers" \
    "draws/cover.vert:cover:A triangle over the whole target" \
    "draws/flat.frag:flat:The colour that was pushed" \
    "draws/tile.vert:tileVertex:A square of a grid" \
    "draws/tile.frag:tileFragment:Its colour" \
    "draws/tiles.comp:tiles:The squares of the grid, and how to draw them" \
    "draws/pair.frag:pair:Two images at once" \
    "draws/shadow.frag:shadow:What a shadow map hides" \
    "numbers/narrow.comp:narrow:A half and one, in 16-bit floats" \
    "numbers/hamming.comp:hamming:The nearest of many 256-bit words" \
    "numbers/apply.comp:apply:Conjugate gradient: the matrix times the direction" \
    "numbers/alpha.comp:alpha:Conjugate gradient: how far to go" \
    "numbers/update.comp:update:Conjugate gradient: the step" \
    "numbers/beta.comp:beta:Conjugate gradient: the next direction's weight, and whether to stop" \
    "numbers/direction.comp:direction:Conjugate gradient: the next direction"
