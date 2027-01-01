# Limitations

What smalt does not do, what Axle does not let it do, and — for each —
whether it is a decision, a gap, or something waiting on the compiler.

Three sections, because the three have different answers:

- [**The library's own scope**](#1-the-librarys-own-scope) — what is
  deliberately not here.
- [**What the language costs**](#2-what-the-language-costs) — shapes that
  are awkward, or impossible, in Axle today. **Every one has been run
  against the compiler.** Three entries in the first draft of this file
  were taken from prose instead, and all three were wrong; they now say
  what actually happens, and say that they used to say otherwise.
- [**What is verified, and how far**](#3-what-is-verified-and-how-far) —
  which claims are tested, which are only type-checked, and which are
  neither.

A line marked **★** is one where the limitation has a workaround that is
already in the source; follow the reference and you will find it.

---

## 1. The library's own scope

### 1.1 The GPU backend

There is one, and it is Vulkan 1.0. [`doc/GPU.md`](doc/GPU.md) is the design; this is the
account of what it does not do.

**It runs on Windows on a GPU, and on Linux on a software one.** With axle 0.25.0, on Windows,
`gpu_cube --smoke`, `gpu_shaders` and `bc_check` run on one AMD discrete GPU under the Khronos
validation layer, synchronization checks included, without one message; with 0.26.1 they pass there
too, run without the layer. The first two do the same
on Linux through X11 and through Wayland, on lavapipe, a Vulkan that runs on the CPU; CI repeats
the X11 run on every push (`tools/vulkan_check.sh`). Not established: any NVIDIA or Intel driver,
or a real GPU on Linux; that the built-in shading's picture is right (its pixels are compared between versions, not
against a reference); and that the committed SPIR-V is what the GLSL compiles to
(`tools/build_shaders.sh` regenerates it).

What the GPU path does *not* have:

| | |
|---|---|
| **Other APIs** | OpenGL, Direct3D and Metal are not written. The costs recorded when this entry was "no GPU backend" still stand for them: GL 3.3 Core is the cheapest (no creation structs, no unions); D3D12 is ~100 vtable slots per interface by hand; WebGPU reintroduces a shared library. `GpuBackend` (`src/gpu/backend.axle`) is the seam one would implement. |
| **Program shaders** | SPIR-V the program compiles itself (`tools/spirv_tables.py`); the CPU fallback runs none of it. A full-screen pass reads the frame before it, one kept frame and the scene's depth — not its own output, nor arbitrary targets of the program's. At most `Scene::MAX_PASSES` (12) a frame. |
| **Shadows, instancing** | No shadows in `Renderer`; `GpuDevice` has what they are made of. Draws that follow each other and differ only in their matrix are instanced, with the built-in shading only. **MSAA** is opt-in (`RendererDesc.samples`, `RendererDesc.reverseDepth`; `vk_msaa`), run with 4 samples on one AMD GPU under the validation layer and covered by no example; with it `sceneDepth` is the far value, and alpha-to-coverage and depth bias are not there. A program bakes its shadows into its vertices, as voxel does, or has none. |
| **HDR** | The passes' targets are 16-bit float where the device has them; the window is 8-bit, and the last pass's output is clamped to it. |
| **Mesh memory** | The GPU's own, written in place where the CPU can reach it and through a staging buffer elsewhere. When it is full, a mesh stays in the computer's memory and is read across the bus at every draw; it is not moved later. |
| **Texture upload** | Nothing waits for an upload, but its mip chain is built on the CPU by the thread that asks for it. A texture made without one can be rewritten every frame with `Renderer::updateTexture`, recorded into the next frame without waiting. |
| **Compressed textures** | BC1, BC2 and BC3 (`Renderer::uploadCompressedTexture`, `BcImage`; see [`doc/GPU.md`](doc/GPU.md#compressed-textures)) are uploaded as they are when the device has `textureCompressionBC`, which is requested at device creation, and each format passes a sampled-image and linear-filter check. Otherwise — and on the CPU rasteriser, which keeps layer 0, level 0 only — they are decoded to RGBA8 on the CPU and the data's own mip levels are dropped (a chain is built from level 0 on a GPU). **Not supported:** BC4, BC5, BC6H and BC7; mip generation for compressed data; `updateTexture` on a native compressed texture; `SamplerDesc.cutout` (the levels are the data, and their alpha is not recomputed). Checked on one discrete GPU on Windows only. |
| **Point lights** | Eight per frame, per-pixel, no shadows. |
| **Device name** | `Renderer` reports only the *kind* of device (discrete, integrated, software); `GpuDevice::list` gives names. |
| **Lost devices** | Permanent: `render` answers false from then on and `Renderer::isLost()` turns true (device lost, surface lost, or out of memory); the program drops the renderer and makes a `Backend::Software` one. No attempt to rebuild a device that was reset or removed. |
| **Threads** | Everything a `Renderer` does belongs to the window's thread, the `GpuDevice` it lends excepted; Vulkan would allow more, the window system does not. |
| **Compute** | `GpuDevice` ([`doc/COMPUTE.md`](doc/COMPUTE.md)) works without a window, on a `Renderer`'s GPU (`Renderer::device`), or in a window of its own (`GpuPresenter`, which shows an image over the whole window, in the range 0 to 1). A draw has at most four colours and four streams of vertices, one blend for all its colours, no stencil, no lines wider than a texel, and `firstInstance` has to be 0 in counts read by the GPU. That a target loaded with `Load::Keep` is kept is only as proven as the drivers tried are strict: they keep it even when told they need not. One queue, no bindless buffers, no subgroups. Compiled pipelines are kept between runs only in the file a program names (`GpuDesc.pipelineFile`), and a batch is recorded again each time it is sent. Tried on two AMD GPUs and on lavapipe. |
| **High-DPI, several monitors** | Not handled; the swapchain is the window's pixel size. |
| **Wayland** | The window already carries a shared-memory buffer from its CPU blit. Vulkan's swapchain attaches its own to the same surface; a program must present through one path only. `Renderer` does; `Window::show` re-attaches the CPU's buffer, so it belongs to the CPU path. |
| **One window** | A `Renderer` draws to the window it was made on; `render` refuses another. |
| **Translucency** | Blended draws are sorted per draw (by box centre or model origin), not per triangle: intersecting translucent meshes can sort wrong. Lighting and mip averaging run on gamma-encoded values, like the CPU path's. |

What it costs in the *language*, since the old entry blamed the language and was wrong, and the
correction is worth keeping: the C function-pointer cast (`GetProcAddress(…) as extern "C" (…) => R`)
is all the loader needs, so nothing is linked. No unions: `VkClearValue` is a record of four floats.
One `extern` declaration per symbol per program (§2.14): `dlsym` moved to `sys/posix/posix_dl`, shared
by both Linux ports, because the Wayland port already declared it. A struct field named after a
reserved word is renamed (`type` is `type_`). And ~85 commands and ~60 records were written from
`vk.xml` with every size and offset measured against the C headers; the script that did it is not
in the tree, so the bindings are maintained by hand now, and `vk_layout_check` — run by
`gpu_check` and again by the renderer before it touches a driver — is what holds them to C. A
division by zero traps rather than producing an infinity, so `gpu_check` makes its NaN and
infinity from their bits.

On the CPU fallback (`gpu/soft/backend_soft.axle`): vertex colour is dropped, there is no point
light, fog, alpha test or blending, a texture array shows layer 0, and sampling is nearest. The list is
in the file's header and in `doc/GPU.md`.

### 1.2 Platforms

Windows (Win32) and Linux (X11, or Wayland behind a feature). **No
macOS.** Cocoa is Objective-C, reached through `objc_msgSend` with
selectors — possible through the same FFI, and not written.

### 1.3 Input and desktop integration

No gamepads, no touch, no clipboard formats other than text, no file dialogs, no IME, no
drag-and-drop, no multi-window input routing. Display enumeration covers
the **primary monitor only** (`src/video/display.axle` says which calls
the rest would need).

### 1.4 Wayland, specifically

**Status: it builds and runs, on one compositor.** With Axle 0.25.0, on Weston under WSLg:
`proc_check` passes, `ui_panel --snap` drew its frame, `hello_window` and `spinning_cube` ran until
they were stopped, and `gpu_shaders`, `gpu_cube --smoke` and `compute_draw --smoke` drew on a
software Vulkan under the validation layer without one message. CI links the port and starts it,
with no compositor. Input from a real device, the clipboard, resizing and closing from the
compositor have not been exercised, nor has any other compositor.

### 1.4b Ports that write their window differently — settled in 0.24

`showCursor`, `setShape`, `setText` and `drain` write the window in the X11 port (`pointerHidden`,
`shape`, the cursor caches, the clipboard text, the event latches), which keeps its state in typed
fields. Win32 and Wayland do the same work through a raw record or the OS, which 0.24's checker
cannot see. 0.24 makes a write part of the call (E0798 without `mut` where the callee writes, E0795
with it where it does not, E0281 on a declaration that never writes), and a function shared by three
ports could not be spelled for all three. They are therefore methods of `SysWindow` (`showCursor`,
`setCursorShape`, `setClipboardText`, `drain`): a method call carries no marker, X11 takes
`mut self` and the other two `self`, and `Window` and `Events` call them once. No cost at run time:
a direct call. `SysCursor::showCursor` and the others remain as the ports' own helpers.
Checked: Windows runs `self_check` (0 failures) and `proc_check`; X11 and Wayland pass
`axle check --deep` for Linux, and have run there (§3.2).

The Wayland port is thinner than the X11 one, and each gap is an
extension rather than a bug:

| Missing | Needs |
|---|---|
| Pointer warping (so relative mouse-look does not run out of screen) | `zwp_pointer_constraints_v1` + `zwp_relative_pointer_v1` |
| Key repeat | The client synthesising it from `repeat_info` |
| Text input (`EventKind::TextInput`) | `xkbcommon` for the keymap |
| Cursor restoration after a hide | A `wl_cursor` theme |
| Fractional scaling | `wp_fractional_scale_v1` |
| A smooth wheel or a touchpad: every scroll event counts as a whole notch | Adding up `axis_value120`, or the distance `axis` gives |
| Window placement, window position | Nothing — the protocol refuses both by design |

`SysCursor::recentre` does nothing on Wayland and says so.

### 1.5 Text

`BitmapFont` is **bitmap** text and nothing more.

- **Two baked faces** — a 14 px UI face and a 22 px headline face, both
  through `BitmapFont::baked(Face::…)`. `BitmapFont::fromTables` takes
  your own arrays, so a game whose pixel font is part of its look keeps
  it and still gets every draw method. What there is no such thing as
  here is a font **loader**: a TrueType rasteriser is a different
  project.
- **The headline face carries a subset of ASCII** — digits, `.`, `,`,
  `%`, `/` and the unit letters a figure uses. It is for figures. A word
  handed to it silently loses the letters it does not have. Use
  `Face::Ui` for prose. ★ `examples/ui_panel` shows the split.
- **ASCII only.** Codes above 127 draw nothing. There is no shaping, no
  kerning, no bidirectional text, no combining marks.
- **Scaling is an integer multiple** (`drawScaled`). There is no hinting
  and no sub-pixel positioning.

### 1.6 Images

`Bmp` reads and writes **uncompressed BMP** — 24- and 32-bit in, 24-bit
out. No PNG (an inflate implementation), no JPEG (a DCT). A file that
cannot be decoded yields the magenta checker rather than an error, on
purpose.

### 1.7 Audio

- A device that goes away while the program runs is asked for again every second, and the
  sound that would have played meanwhile is lost. A machine that had none at the start is
  not asked again. Either way sounds go on unheard, and end, as long as `pump` is called.
- 32 simultaneous voices, fixed. A 33rd cuts the least of them — one that was stopped, then a
  positional one, then the quietest — or does not start when it is the least itself. A sound that
  is cut stops at once, which may click.
- Everything is normalised at load to **mono 16-bit** at the device rate.
  A stereo file is downmixed by averaging; a positional source has no
  stereo to preserve anyway. Only a stream (`Mixer::openStream`) is stereo.
- Resampling is **linear**, done once at load. A stream is not resampled: the program feeds it at
  the device rate, and decodes it itself.
- A positional sound is louder in one ear only once the program says where the listener's right
  is (`setListenerRight`). No delay between the ears, no Doppler, no occlusion.
- WAV only, PCM only, 16-bit only. Any other file is silence, not an
  error.
- No effects, no filters, no reverb, no per-voice pitch.
- The distance curve is **linear to zero at `range`**, not inverse-square:
  physics never reaches zero, and a game needs a distance past which a
  sound is gone.

### 1.8 The software renderer

`SoftDevice` is a complete pipeline, not a fast one. One directional
light, no shadows, no transparency sorting, no mipmaps, no anisotropy,
no multi-threading of the raster. A non-uniform scale is transformed
wrongly (the normal matrix would need the inverse transpose, which
nothing here produces).

**The library's own 3-D layer had no user.** Three programs built on
smalt — a voxel game, a task manager, a network audit — all take the
window, the event queue, the clock and the pixels, and none of them uses
`Mesh`, `Camera`, `Material` or `drawMesh`. Treat `render/soft/` as a
worked example rather than as the renderer you are meant to grow into.
The GPU layer (`gpu/`, [`doc/GPU.md`](doc/GPU.md)) is aimed at the first
of them: it has what a voxel renderer needs — baked per-vertex light, texture
arrays, alpha test, a 2-D overlay — and a section on what a port would still
have to write. It has no user yet either.

### 1.9 The containers in `kernel::store`

Deliberately not general-purpose. `std::collections` has those.

- `BytePool` is **append-only and never compacted**. `reset` forgets
  everything at once, which is safe only when whatever held the offsets is
  rebuilt with it. Correct for stable identities (a path, an address, a
  name); wrong for a set that churns.
- `SlotIndex` **never resizes and has no `remove`**. Removal under linear
  probing needs tombstones; `clear` and rebuild is the shape it is for.
  Build it at twice the entries you will insert — a full table drops the
  insert and answers `false`.

### 1.10 `Frame` lifetime

A `Frame` carries the **address** of a plane somebody else owns. It is
void after that surface is resized or closed. Take it again:
`Surface::frame` is one call and no allocation, so taking it at the top
of every repaint is both the cheap shape and the correct one.

This is the one hazard the type removes rather than adds: the shape it
replaces — a getter handing back the colour buffer as an `i32[]` — gives
the buffer two owners, and the second release is a fault on exit after
everything has been drawn.

**Those getters are still there**, and saying otherwise would be the
comfortable half of the truth. `Surface::pixels`, `RenderTarget::pixels`
and `SoftDevice::pixels` remain, because a program with a renderer of its
own wants the array and not a drawing API — `examples/donut3d` and
`examples/mario3d` are exactly that. The rule is unchanged and is now
written on each of them: **passing what they return is safe; storing it
in a field is the double free.** `frame()` is the door for everything
else, and cannot be that mistake.

### 1.11 Threading

`Mixer` takes its own lock and is safe to `play` from one thread while
`mixerLoop` pumps it from another. `GpuDevice` takes one too, and any thread
may call it. A task cannot borrow a renderer's device (E0509 since 0.26): hold the renderer as
`Shared<Renderer>` and let the task call `device()`. **Nothing else here is.** A `Window`,
an `Events`, a `Surface`, a `SoftDevice` belong to one thread — the one
that created the window — and the OS event path on both platforms
requires it.

`close()` ordering is still yours: stop the pump, join the task, *then*
close the mixer.

---

## 2. What the language costs

Every item here has been **run against the compiler**, not read off the
documentation. **They were re-run against Axle 0.24.0**, with throwaway programs for each, except
§2.4, §2.8, §2.10, §2.11 and §2.14, which were not re-run and still describe 0.22. Six entries
(§2.1, §2.2, §2.5, §2.7, §2.15, §2.16) no longer hold and now say what 0.24 does; two others
changed in part (the `free` row of §2.3 and the float → int bullet of §2.13). Three entries in the first draft of this file were taken
from prose — one from another program's comment — and all three were
wrong; §2.7, §2.8 and §2.9 now say what actually happens, and say that
they used to say otherwise. The probes are throwaway single-file programs;
none is checked in, because what is worth keeping is the answer.

### 2.1 A method used before it is declared, inside a `struct` — gone in 0.24

On 0.22 a `struct` method calling a sibling declared **later in the same body** was rejected
(E0006, naming neither the cause nor the method). On 0.24.0 it compiles and runs. The body of
`src/render/frame.axle` is still ordered with `fillRect` above `fill` from that time; the order is
no longer required.

### 2.2 An empty struct literal — gone in 0.24

On 0.22 `Mat4d { }` was a parse error even when every field had a default, and one field had to be
named. On 0.24.0 a struct whose fields all have defaults is built with `M { }`, checked and run.
The code that names a field to dodge the old rule (`Mat4d { m00: 1.0 }`) is still valid.

### 2.3 Some ordinary names are reserved

`drop` (the statement that releases a value by hand) and `of` (the `for … of` keyword) are reserved, so neither
can name a method. Both were found the same way — by writing the obvious
name and reading a parse error that points at the name rather than
saying it is taken:

| Wanted | Is | Named instead |
|---|---|---|
| `BytePool::free()` | the old deallocator's name — **no longer reserved on 0.24.0** (a method called `free` parses); the library keeps `spare` | `BytePool::spare()` |
| `drop : extern "C" (…)` | the release statement | `drop_` |
| `BitmapFont::of(face)` | `for (x **of** xs)` | `BitmapFont::baked(face)` |

### 2.4 No operator overloading

`a.add(b)` on calx's types and `a.plus(b)` on `Color`, not `a + b`. More verbose
to write; unambiguous to read. It is also why `Color` has both a struct
form and a set of packed-integer statics rather than one type that could
be used arithmetically in both.

### 2.5 Custom iteration — available in 0.24

On 0.22 `for (x of thing)` accepted a range or an array and nothing else (E0517). On 0.24.0 a class
that declares `hasNext() : bool` and `next() : T` is iterable (an `Iterator<T>`, checked and run
with a three-element counter), and so is one with `nextSlot` / `elementAt`. The event loop is
still written

```rs
while (events.hasNext()) { let e = events.next(); … }
```

and not `for (e of events)`; whether `Events` should take the protocol has not been tried.

### 2.6 No default parameter values, and one constructor per class

Which is why the ergonomic shape is an **options record with field
defaults** rather than overloads:

```rs
platform.open(WindowDesc { title: "game", w: 1280, h: 720, resizable: true })
```

A struct field default must be a **constant** (E0760) — a literal, an
operator over literals, a `::` path, or a literal of another struct built
from those. A class field's default runs in the constructor and keeps the
freedom.

★ "One constructor" is the sharper half. A class that can be built two
ways has to pick which one the constructor is and make the other a
factory — and the right pick is the **primitive** one, or the factory
ends up passing arguments the other path ignores. `BitmapFont` takes
tables in its constructor; `BitmapFont::baked(Face::Ui)` and
`BitmapFont::fromTables(…)` are the two doors. The first draft had it the
other way round and every call site grew three arguments it did not
mean.

### 2.7 `@derive` on a `struct` — works in 0.24

On 0.22 `@derive(Eq)` on a `struct` compiled and synthesised nothing (E0015 at the call site). On
0.24.0 `a.equals(b)` exists on a struct deriving `Eq`: two structs differing in one field compare
unequal and two equal ones compare equal, run. `@derive` on a generic class was not re-tried. The
value types here (`Vec3d`, `Mat4d`, `Rect`) belong to calx or predate the fix, and were not
changed.

### 2.8 A `Task<T>` in a field — what is actually true

A `Task<i32>` field, spawned in a constructor and joined in a method,
**compiles and runs**, as long as the same thread does both. An earlier
draft of this file said it could not be done; that was taken from a
comment in another program rather than from the compiler, and it is
wrong.

What the shape does cost is where the *join* has to happen: the handle is
minted on one thread and consumed on one thread, so an object holding one
has to be reached by that thread and by no other, which an object is
exactly the wrong shape for advertising.

★ So `mixerLoop` is still a free function and `Mixer` still has
`requestStop` / `isRunning` — but as a **choice**, not a workaround. The
three lines say who stops the pump, who waits for it, and who releases
the device, in that order, which is an order a `Mixer::startPump()`
hiding the handle could not have made visible:

```rs
let audio : Future<i32> = spawn mixerLoop(mut mixer);   // the pump runs on its own task
…
mixer.requestStop();   // 1. who stops the pump
await audio;           // 2. who waits for it
mixer.close();         // 3. who releases the device
```

### 2.9 Address-of a local aggregate — this works

An earlier draft of this file said it did not, and named it as the one
thing standing between Axle and a readable Vulkan binding. That was read
off the FFI chapter, which only demonstrates `&arr[0]`, instead of being
asked of the compiler. Both of these run:

```rs
extern "C" struct QueueInfo { pub family : i32; pub count : i32; }

let one : QueueInfo = QueueInfo { family: 11, count: 13 };
unsafe { cmemcpy((&copy) as ptr, (&one) as ptr, sizeof<QueueInfo>()); }

let infos : QueueInfo[2];              // and an array of them,
unsafe { vkThing((&infos[0]) as ptr, 2); }   // handed over as one pointer
```

So the shape Vulkan is built out of — a creation record filled as a
literal and passed by pointer, and an array of them passed as one — is
**writable directly**, with no `Blob` and no field-by-field fill.

`Blob` is still what this library uses for OS records, and still for a
reason: a `MSG` or a `WNDCLASSEXW` has to keep an address the OS reads
*after* the call that took it, which is a lifetime guarantee, not an
addressing one.

### 2.10 No unions

`VkClearValue` is a union of unions. Workable as a `@layout(packed) extern "C"
struct` of the right width with the offsets computed by hand — which is
exactly the class of error `@layout(packed)` plus `offsetof` exists to eliminate
everywhere else.

### 2.11 A payload-bearing `enum` cannot carry another one

A variant payload takes a scalar, a **payload-free** enum, a `string`, an
owning object, a `Shared`/`Weak` handle or a dynamic array.

Worth stating precisely, because it is often read as ruling out more than
it does: `Scancode` and `MouseButton` are payload-free, so
`Event::KeyDown(Scancode, bool)` is writable today. `core::event` is a
flat struct with a `kind` tag because that is what the two decode tables
were written against, not because the language refuses the tagged union.

### 2.12 A top-level initialiser must be a literal

E0720. A baked table is therefore a function returning an array, called
once and held — ★ `src/render/glyphs.axle`.

### 2.13 The arithmetic guard rails

Each of these is a deliberate language decision that shapes code here:

- **Division by zero traps.** It does not produce an infinity. Calx's
  plain constructors answer the IEEE consequence (NaN) and its `…Checked` forms answer `null`; smalt's `Camera` uses the checked ones and
  falls back to the identity, and uses `Vec3d::normalizeOrZero` where a zero length must answer the zero vector.
- **Float → int: name the rounding.** On 0.22 `as` was rejected. On 0.24.0 `2.7 as i32` compiles
  and gives 2, so `as` truncates; the library still writes `.round()`, `.floorToInt()`,
  `.truncToInt()` or `.ceilToInt()`, because the call says which rounding is meant.
- **A lossy numeric conversion is never implicit** (0.24), and a float literal beside an `f32`
  takes its width.
- **Signed and unsigned do not mix**, and `-x` on an unsigned value is an
  error. Hence `Mem::udwordAt` beside `Mem::dwordAt`: the two readings of
  the same 32 bits are separate calls rather than a cast the caller has to
  remember.

### 2.14 One `extern "C"` declaration per symbol per program

Two declarations of one libc symbol in a compilation unit are two
distinct declarations of the same name, and the linker is handed
`malloc.1`. ★ `poll` and `PollFd` are declared once in the X11 port
(`sys/x11/x11_lib.axle`) and once in the Wayland port
(`sys/wayland/wl_libc.axle`), and never both — only one port is active in
a build.

### 2.15 An array literal in argument position — accepted in 0.24

On 0.22 a `[…]` literal was a fixed `i32[N]` that did not become a dynamic `i32[]` when passed
(E0001). On 0.24.0 `takes([1, 2, 3])` for `fn takes(t : i32[])` compiles and runs. `render::glyphs`
still publishes its tables as functions returning `i32[]`, and `self_check` still binds a custom
face's tables before `fromTables`; neither is required any more.

### 2.16 A `static` field initialised from a named constant — accepted in 0.24

On 0.22 `static HEADROOM : i32 = FIGURE_BYTES;` was E0720 ("a literal, optionally negated"). On
0.24.0 it compiles. `AudioFormat::frameBytes()` and the module-level `const` in `io::fmt` stay as
they are. A **top-level** initialiser is still limited to constants (§2.12, E0720 again on a
function call), and so is a **struct** field default (§2.6, E0760).

---

## 3. What is verified, and how far

### 3.1 Verified by running it

`examples/self_check` is headless and exits with the failure count. It
covers the maths (quaternion against matrix, frustum, AABB, degenerate
inputs), the frame pacer against the wall clock, and — since the 2-D
surface landed — the clip nesting and the fact that it can only narrow,
the span fillers' exclusive far edge, the blend midpoint, `disc`, a
partly-clipped `blit` taking the right source column, `spark` on a flat
run, the packed colour statics, glyph rendering and metrics, the headline
face's subset, a face built from a caller's own tables, `drawScaled` at
×2, all nine formatters, a `literal` truncated rather than run past the
end of its block, the byte pool, the slot index including its zero-key
sentinel, the fixed-timestep accumulator including its catch-up ceiling,
and the UTF-8 to UTF-16 transcode including a surrogate pair.

**Every assertion added there has been negative-controlled** — broken on
purpose once, to check it fails — because a test that cannot fail is
worse than no test: it reports coverage it does not have.

`examples/ui_panel --snap` draws one frame and writes it to a BMP.
`examples/audio_check` and `examples/proc_check` exercise the device and
the window procedure.

### 3.2 Type-checked on every port, and how far each has run

`axle check --target …` and `axle ports` verify all three ports from any
machine. All three are clean (§1.4b). **The graphical paths were run on Windows, and on Linux
through X11 (Xwayland) and through Wayland on Weston (§1.4), both under WSLg; `self_check`,
`gpu_check` and `proc_check` pass on all three. The GPU's runs are §1.1's. `audio_check` passes on
Windows and on Linux, through ALSA; nobody has listened to it there.**

The one addition where that gap matters is `Events::wait`:

| Port | Mechanism | State |
|---|---|---|
| Win32 | `MsgWaitForMultipleObjects` with `QS_ALLINPUT` | type-checked **and run** |
| X11 | `XPending`, then `XFlush`, then `poll` on `XConnectionNumber` | **type-checked only** |
| Wayland | libwayland's prepare/flush/poll/read with a deadline | **type-checked only** |

The X11 and Wayland implementations follow the sequence each library
documents, and the Wayland one is the existing non-blocking read with the
timeout threaded through rather than a second copy of the ordering rules.
Neither has been observed waking on a real event.

### 3.3 Held by a tool rather than by a test

- `tools/check_seam.sh` — no `use` in the portable half names a port
  directory, and none in `gpu/device/` reaches a window.
- `axle ports` — every seam is implemented for every promised target,
  with the same surface. It is what caught `waitReady` existing on Win32
  and nowhere else, at the moment it was added.
- `Bmp::verifyLayout()` and the two `*_layout_check` files — the OS
  records this build fills are the ones the OS reads.

### 3.3b The GPU layer

Held by the Axle programs below, by `device_check`, `compute_draw` and `fluid` for `GpuDevice`
([`doc/COMPUTE.md`](doc/COMPUTE.md)), by the seam script and by `tools/vulkan_check.sh` (§1.1).
`examples/gpu_check` is the headless self-test —
the mesh builder's vertex layout and what a vertex refuses, handles (and two tables seeded
apart), images and their mip chains (an sRGB one averaged in linear light), scene ordering (3 000
blended draws) and culling, the shader and draw vector a draw takes, every member of both shader
blocks, the facts written in two places agreeing, `Mat4d::inverseChecked`, the Vulkan and surface record
layouts, the SPIR-V modules' headers and sizes, the memory sub-allocator's free list under random traffic —
and passes. `examples/gpu_cube --smoke` is the run
on a device: frames, a release and re-upload in flight, a frame read back, a double close, a
closed renderer refusing to draw. `examples/gpu_shaders` runs a program's background, mesh
shader, passes and texture updates, and checks the frame it reads back pixel by pixel.
`tools/check_seam.sh --selftest` plants each violation it looks for.
The assertions in `gpu_check` have not been negative-controlled one by one.

### 3.4 Not verified

- Long-running behaviour. Nothing here has been left up for hours.
- Multi-monitor, high-DPI, and display hot-plug.
- In the GPU layer: any real GPU but two AMD ones on Windows, only one of which has run a `Renderer`,
  and any real GPU on Linux.
- Wayland against more than one compositor.
- `BytePool` and `SlotIndex` at their capacity limits under real load —
  the refusal paths are tested, the pressure is not.
- Memory over a long session. There is no leak check beyond the
  compiler's own `Closeable` enforcement and `--alloc-stats`.
