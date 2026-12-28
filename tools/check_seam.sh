#!/usr/bin/env bash
# check_seam.sh — the library's one architectural invariant, enforced.
#
# smalt is portable because the operating system is confined to the port
# directories `axle.toml` declares: `src/<area>/<port-dir>/`. Everything
# else compiles for every target. That sentence is worth nothing as prose
# — a single `extern "C" from "user32"` in a file above the seam makes
# the Linux build fail at the linker, a hundred files away from the
# cause, and nothing before this script would have said so.
#
# Three rules, each of which has a way of being violated by accident:
#
#   1. No OS import outside a port directory. A `native fn` /
#      `@link(symbol = …)` / `extern "C" from` is a symbol some libc, DLL or
#      shared object has to provide, so the file that writes one belongs
#      to a port.
#   2. No `use` path crosses into a port that is not the file's own.
#      The port is chosen by the target and the features, so a portable
#      file that spells `win32` compiles for one platform, and a
#      backend that names another backend's module is the same mistake
#      pointing the other way. A port naming its own module is how a
#      port is written.
#   3. `src/gpu/device/` is the GPU without a window. It may `use` only
#      itself, the handle table, and the layers below `core`: a program
#      that computes must not pull in — or wait for — a window system.
#
# A rule this script used to carry — every seam implemented for
# every platform — is the compiler's now, and better held there: a port
# is *several* directories, so "every directory has every seam" was never
# the right shape (`posix/` holds the clock both Linux ports share and no
# window at all). `axle ports` prints the table with a tick per seam per
# port, and a build refuses an incomplete one.
#
# `--selftest` plants each violation in a scratch copy and fails if the
# check passes on it: a gate nobody has watched reject something is a
# gate that may be looking for nothing.
#
# Usage:  tools/check_seam.sh [<repo-root>]
#         tools/check_seam.sh --selftest

set -uo pipefail

# The directory names that make a directory a port's. Read out of
# `axle.toml`, which is where the compiler reads them: a list kept here
# as well would be a second place to forget, and the failure would be
# this script silently checking nothing.
port_dirs() {
    local root=$1
    sed -n 's/^dirs *= *\[\(.*\)\]/\1/p' "$root/axle.toml" \
        | tr -d ' "' | tr ',' '\n' | grep -v '^$' | sort -u | paste -sd'|'
}

note() { printf '%s\n' "$*" >&2; }
# Every `.axle` under `src/` that is NOT inside a port directory — the
# portable half of the library, which is what both rules are about.

portable_files() {
    local root=$1
    find "$root/src" -name '*.axle' \
        | grep -Ev "/($(port_dirs "$root"))/" \
        | sort
}

# Rule 1 — an OS import outside a port directory.
check_no_os_import() {
    local root=$1 hits
    # A bare `extern "C" fn` is an import too — the symbol is found by name at link
    # time — while `extern "C" struct` and the function-pointer type `extern "C" (`
    # only describe a layout. Comment lines are not code.
    hits=$(portable_files "$root" | xargs grep -nE 'extern[[:space:]]+"C"[[:space:]]+(from|fn)|@link[[:space:]]*\(|native[[:space:]]+fn' 2>/dev/null \
        | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//')
    if [ -n "$hits" ]; then
        note "FAIL: an OS import outside a port directory:"
        note "$hits"
        return 1
    fi
    return 0
}

# Rule 2 — a `use` path that crosses into a port that is not the
# file's own. Checked over the whole tree, ports included: a backend
# reaching into another backend is the same mistake pointing the other way.
check_no_platform_in_use() {
    local root=$1 dirs hits
    dirs=$(port_dirs "$root")
    # One grep over the tree, then the lines whose port is the file's own are dropped. A
    # backend naming its *own* private module is how a port is written; what this rule is
    # about is a path that crosses — a portable file reaching into a port, or one port
    # reaching into another.
    hits=$(grep -rnE --include='*.axle' "^use .*::($dirs)::" "$root/src" \
        | awk -v dirs="$dirs" '
            {
                text = $0
                sub(/:[0-9]+:use .*/, "", text)
                count = split(dirs, port, "|")
                own = ""
                for (i = 1; i <= count; i++)
                    if (index(text, "/" port[i] "/")) own = port[i]
                for (i = 1; i <= count; i++)
                    if (port[i] != own && index($0, "::" port[i] "::")) { print; next }
            }')
    if [ -n "$hits" ]; then
        note "FAIL: a use path names a port directory that is not the file's own:"
        note "$hits"
        return 1
    fi
    return 0
}

# Rule 3 — the window-free half of the GPU layer stays window-free. A list of what is
# allowed, not of what is not: a new module above it is refused without being named here.
check_device_is_windowless() {
    local root=$1 hits
    [ -d "$root/src/gpu/device" ] || return 0
    hits=$(grep -rnE --include='*.axle' '^use (crate|smalt)::' "$root/src/gpu/device" \
        | grep -vE ':use crate::(kernel|sys|platform|core::error|gpu::handle|gpu::device)(::|;)')
    if [ -n "$hits" ]; then
        note "FAIL: gpu/device reaches above itself:"
        note "$hits"
        return 1
    fi
    return 0
}

run_checks() {
    local root=$1 rc=0
    check_no_os_import "$root"       || rc=1
    check_no_platform_in_use "$root" || rc=1
    check_device_is_windowless "$root" || rc=1
    return $rc
}

# Scratch tree the selftest plants its violations in. File-scope rather
# than local to the function, because the EXIT trap that removes it runs
# after the function has returned — and under `set -u` a trap naming a
# dead local is an error printed on a successful run.
SELFTEST_DIR=""

cleanup_selftest() {
    if [ -n "$SELFTEST_DIR" ]; then
        rm -rf "$SELFTEST_DIR"
    fi
}

selftest() {
    local root=$1 rc=0 tmp
    SELFTEST_DIR=$(mktemp -d)
    tmp="$SELFTEST_DIR"
    trap cleanup_selftest EXIT

    # It must accept the tree as it stands.
    cp -r "$root/src" "$tmp/src"
    cp "$root/axle.toml" "$tmp/axle.toml"
    if ! run_checks "$tmp" >/dev/null 2>&1; then
        note "SELFTEST FAIL: the unmodified tree must pass"
        rc=1
    fi

    # Rule 1: an OS import in a portable file.
    printf '\nextern "C" from "user32" {\n    fn Beep(a : i32, b : i32) : i32;\n}\n' \
        >> "$tmp/src/core/timer.axle"
    if run_checks "$tmp" >/dev/null 2>&1; then
        note "SELFTEST FAIL: rule 1 accepted an OS import in a portable file"
        rc=1
    fi
    rm -rf "$tmp/src"; cp -r "$root/src" "$tmp/src"

    # Rule 1, the declaration with no library named: still a symbol to link.
    printf '\npub extern "C" fn getpid() : i32;\n' >> "$tmp/src/core/timer.axle"
    if run_checks "$tmp" >/dev/null 2>&1; then
        note "SELFTEST FAIL: rule 1 accepted a bare extern \"C\" fn in a portable file"
        rc=1
    fi
    rm -rf "$tmp/src"; cp -r "$root/src" "$tmp/src"

    # Rule 2: a portable file naming a port directory.
    printf '\nuse crate::platform::win32::sys_app::SysApp;\n' >> "$tmp/src/core/timer.axle"
    if run_checks "$tmp" >/dev/null 2>&1; then
        note "SELFTEST FAIL: rule 2 accepted a use path naming a platform"
        rc=1
    fi
    rm -rf "$tmp/src"; cp -r "$root/src" "$tmp/src"

    # Rule 2, the other direction: one port reaching into another. The
    # half a rule that only tested portable files would have missed, and
    # the half that is easiest to write by accident when a second
    # backend is being written beside a first.
    printf '\nuse crate::video::x11::x_keymap::XKeymap;\n' \
        >> "$tmp/src/video/wayland/wl_input.axle"
    if run_checks "$tmp" >/dev/null 2>&1; then
        note "SELFTEST FAIL: rule 2 accepted one port reaching into another"
        rc=1
    fi
    rm -rf "$tmp/src"; cp -r "$root/src" "$tmp/src"

    # Rule 3: the device layer asking for the window.
    printf '\nuse crate::video::window::Window;\n' >> "$tmp/src/gpu/device/vk_context.axle"
    if run_checks "$tmp" >/dev/null 2>&1; then
        note "SELFTEST FAIL: rule 3 accepted a window in gpu/device"
        rc=1
    fi
    rm -rf "$tmp/src"; cp -r "$root/src" "$tmp/src"

    if [ $rc -eq 0 ]; then
        echo "check_seam selftest OK — every rule rejects what it is for"
    fi
    return $rc
}

main() {
    if [ "${1:-}" = "--selftest" ]; then
        selftest "$(cd "$(dirname "$0")/.." && pwd)"
        exit $?
    fi
    local root="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
    if run_checks "$root"; then
        echo "check_seam OK — the OS is confined to the port directories, gpu/device has no window"
        exit 0
    fi
    exit 1
}

main "$@"
