#!/usr/bin/env bash
# build_shaders.sh — regenerate src/kernels.axle from shaders/.
#
# Usage:  ./build_shaders.sh <path to glslang>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
glslang="${1:?usage: ./build_shaders.sh <path to glslang>}"
# PYTHON overrides the interpreter; otherwise python3, or python where that is all there is.
python="${PYTHON:-$(command -v python3 || command -v python)}"
cd "$here"
"$python" ../../tools/spirv_tables.py --glslang "$glslang" --include shaders \
    --out src/kernels.axle --class Kernels --visibility "pub(crate)" \
    --header shaders/spirv_header.txt --doc "compute_check's compiled kernels." \
    "step.comp:step:A multiplication and an addition over whole numbers" \
    "echo.comp:echo:The push constants, into a buffer" \
    "counts.comp:counts:The workgroups of an indirect dispatch, from a buffer" \
    "hamming.comp:hamming:The nearest of many 256-bit words" \
    "apply.comp:apply:Conjugate gradient: the matrix times the direction" \
    "alpha.comp:alpha:Conjugate gradient: how far to go" \
    "update.comp:update:Conjugate gradient: the step" \
    "beta.comp:beta:Conjugate gradient: the next direction's weight, and whether to stop" \
    "direction.comp:direction:Conjugate gradient: the next direction"
