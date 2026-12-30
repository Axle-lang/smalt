#!/usr/bin/env bash
# vulkan_check.sh — the GPU examples on a software Vulkan, under the validation layer.
#
# A CI runner has no GPU, but Mesa's lavapipe is a complete Vulkan on the CPU: it proves
# the calls are valid and the pictures right, not that they are fast or that a vendor's
# driver agrees. Each program is run with the Khronos validation layer, synchronization
# checks included, and fails on its exit code or on a single message from the layer.
#
# The layer is a debugging aid smalt runs without when it is not installed, so a run
# without it would pass having checked nothing: the loader is asked first.
#
# Needs a display (Xvfb will do), lavapipe, and the validation layer; the examples built.
#
# Usage:  xvfb-run tools/vulkan_check.sh

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"

# Synchronization checks have two switches: a setting of their own, and an older list that
# recent layers warn about — a warning this script would take for a failure. So the older one
# is for the older layers only (Ubuntu 24.04 packages 1.3.275).
manifest="$(find ${VK_LAYER_PATH:-/usr/share/vulkan /etc/vulkan} -name '*khronos_validation.json' 2>/dev/null | head -1)"
version="$(sed -n 's/.*"api_version": *"\([0-9.]*\)".*/\1/p' "$manifest" 2>/dev/null | head -1)"
if [ "$(printf '1.3.280\n%s\n' "${version:-0}" | sort -V | head -1)" = 1.3.280 ]; then
    export VK_KHRONOS_VALIDATION_VALIDATE_SYNC=1
    # What shaders read through descriptors is left out of those checks unless asked for.
    export VK_KHRONOS_VALIDATION_SYNCVAL_SHADER_ACCESSES_HEURISTIC=1
else
    export VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT
fi
echo "validation layer ${version:-not found}"

VK_LOADER_DEBUG=layer timeout 120 "$root/examples/gpu_shaders/target/gpu_shaders" \
    --software-vulkan --validate > loader.txt 2>&1
if ! grep -q 'Loading layer library.*khronos_validation' loader.txt; then
    echo "FAIL: the validation layer was not loaded, so nothing below would be checked"
    head -c 6000 loader.txt
    exit 1
fi

rc=0
check() {
    local name=$1 code
    shift
    timeout 120 "$root/examples/$name/target/$name" "$@" > "$name.txt" 2>&1
    code=$?
    if [ $code -ne 0 ] || grep -qE 'Validation (Error|Warning)|VUID-|SYNC-HAZARD' "$name.txt"; then
        echo "FAIL $name $* (exit $code)"
        head -c 6000 "$name.txt"
        rc=1
    else
        echo "ok   $name $*"
    fi
}

check device_check --software-vulkan --validate
check device_check --software-vulkan --validate --vulkan-1.0
check gpu_shaders --software-vulkan --validate
check gpu_shaders --software-vulkan --validate --staged
check compute_draw --software-vulkan --validate --smoke
check fluid --software-vulkan --validate --smoke
check gpu_cube --software-vulkan --validate --smoke
check gpu_cube --software-vulkan --validate --smoke --staged
exit $rc
