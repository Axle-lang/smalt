# GPU rendering in smalt

smalt draws 3-D on the CPU (`SoftDevice`) and, now, on a GPU through Vulkan. This page is
the design: what a game writes, what is behind it, who owns what, how it is checked, and —
because it is the reason the work was done — how a CPU-rasterised game such as
[voxel-axle](https://github.com/Axle-lang/voxel-axle) moves onto it.

> **Status.** It builds with `axle` 0.26.1 on Windows, `examples/gpu_check` passes,
> `examples/gpu_cube --gpu --smoke` draws, re-uploads, reads a frame back and tears down on a
> discrete GPU through Vulkan (and `--software` on the CPU), and `examples/gpu_shaders` runs a
> program's own mesh, background and pass shaders and checks the frame it reads back.
> voxel-axle draws through it. On Linux the X11 port draws the same two examples on a software
> Vulkan, under the validation layer (CI does, on every push); the Wayland port draws them too, on
> Weston, which CI does not repeat — see
> [How it is checked](#how-it-is-checked-and-what-is-not).

Work of the program's own — kernels, draws into images — goes to a `GpuDevice`: one without a window, or
the one a `Renderer` draws with, which `renderer.device()` lends. [`COMPUTE.md`](COMPUTE.md).

## The idea

**A game should never see Vulkan.** Not a type, not a name, not a concept it has to hold in
its head. The shape every GPU API converged on — instance, device, queue, command buffer,
descriptor, barrier — is the *driver's* vocabulary, and a game that adopts it has adopted
four thousand lines of someone else's bookkeeping. What a game has is a scene: a camera, a
sun, some lamps, and a list of things (this mesh, this texture, this transform). So that is
the whole API, and the backend is a detail `Renderer` picks.

Three promises follow from that, and each is a design constraint rather than a feature:

| Promise | What it forces |
|---|---|
| **The same program runs without a GPU.** | A software backend behind the *same* contract, and Vulkan loaded at run time, never linked. |
| **A mistake is a missing mesh, not a crash.** | Handles with generations, seeded per renderer; a Vulkan failure is a code the backend acts on (rebuild the swapchain, or report itself lost), never an exception mid-frame; GPU objects are freed only when no frame in flight can name them; a closed renderer refuses everything. |
| **Nothing is shipped.** | No `[link]` section, no SDK, no redistributable: the loader is `dlopen`ed (on Windows, `LoadLibraryExW` of `vulkan-1.dll` by its full System32 path), exactly as the window system is spoken to directly. |

## What a game writes

```rs
let gfx = new Renderer(win, RendererDesc { vsync: true })?;     // GPU if there is one
defer gfx.close();

let cube  = gfx.uploadMesh(builder);                            // MeshBuilder -> handle
let atlas = gfx.uploadTexture(image, SamplerDesc { nearest: true, anisotropy: 8 });

let scene = new Scene(256);
while (running) {
    scene.reset();
    scene.setCamera(camera);
    scene.setSun(DirectionalLight::noon());
    scene.add(cube, atlas, Material::baked(), model);
    scene.addLight(PointLight::make(torch, Color::rgb(1.0, 0.6, 0.3), 8.0));

    let hud = gfx.overlay();                                    // an ordinary `Frame`
    hud.fillRect(Rect::make(8, 8, 220, 32), 0x1F252C);
    font.draw(hud, 16, 28, "hello", 0xE6EAEE);

    gfx.render(scene, win);                                     // one call per frame
}
```

`examples/gpu_cube` is that, complete. The pieces:

| | |
|---|---|
| `Renderer` | The one object. Picks a backend, owns every GPU resource, draws a `Scene`. `Backend::Auto` (default) takes a Vulkan GPU and falls back to the CPU (a software Vulkan device is skipped unless `RendererDesc.softwareVulkan`); `Gpu` refuses to fall back and raises `PlatformError`; `Software` never asks. `backendName()` and `fallbackReason()` say what happened. |
| `renderer.device()` | The `GpuDevice` it draws with, for the program's own work. `RendererDesc.need` asks for capabilities. |
| `Scene` | One frame, *described*: camera, sun, ambient, fog, clear colour, up to eight `PointLight`s, and a list of draws. Reused every frame (`reset()` keeps the storage), so a frame allocates nothing. |
| `MeshBuilder` | Triangles, assembled in the GPU's vertex format (below). `clear()` keeps capacity, so re-meshing a chunk is allocation-free after the first few. |
| `Image` / `SamplerDesc` | RGBA texels with **layers** (a texture array) and how to sample them: nearest or linear, mip chain, anisotropy, repeat or clamp, and `cutout` — the alpha-test threshold a texture is drawn with, so its mip levels keep their coverage. |
| `BcImage` | Block-compressed texels — BC1, BC2, BC3 (DXT1, DXT3, DXT5) — as a texture array with the mip levels in the data, uploaded as they are with `uploadCompressedTexture`. See [Compressed textures](#compressed-textures). |
| `MeshHandle` / `TextureHandle` | What a program holds in place of a GPU object. Index plus generation: a released handle resolves to nothing, even after its index is reused, and a handle from a renderer that was closed does not resolve in the next one (each numbers its generations from its own seed). |
| `Material` | The existing struct, five fields richer: `opacity`, `cutoff` (alpha test), `directLight` (the sun), `lampLight` (the point lights) and `skyLight`. `Material::baked()` shades from vertex colour alone; `Material::voxel()` reads the vertex colour as baked light with a sky channel (below) and is lit by point lights. |
| `renderer.overlay()` | The 2-D layer: a `Frame` over a CPU buffer composited on top of the 3-D frame, one pixel per pixel from the top-left. A HUD written for `Surface::frame()` runs on it unchanged — except that a word of zero is transparent, so black is drawn as `0x010101`. |
| `ShaderDesc` / `ShaderHandle` | A program's own shading, as SPIR-V: a mesh shader for its draws, a background behind them, passes over the finished frame. See [A program's own shading](#a-programs-own-shading). |
| `updateTexture` | New texels for a texture made without a mip chain, recorded into the next frame without waiting for the GPU — a table a program recomputes every frame. |
| `captureNext` / `captured` | The next frame's pixels, read back: `captured().frame()` is a `Frame` `Bmp::write` takes as it is. On either backend. |

### The vertex

Thirty-two bytes, a contract with `shaders/scene.vert`:

```
byte  0  position  3 x f32        byte 20  normal  4 x snorm8
byte 12  uv        2 x f32        byte 24  colour  4 x unorm8   (r, g, b, a)
                                  byte 28  layer   u32          (0 .. 255)
```

The offsets are named once, on `MeshBuilder` (`POSITION_AT` … `LAYER_AT`); the writer stores
at them and the pipeline's vertex attributes are declared from them. The colour is red first —
not the `0xAARRGGBB` of an `Image` texel nor the `0x00RRGGBB` a `Frame` draws: build it with
`MeshBuilder::rgba` / `rgbaOf`. A vertex is refused (-1) when its position is not a finite number
or its layer is past `MeshBuilder::MAX_LAYER`, the last layer an `Image` holds.

Indices are 32-bit in the builder; a mesh of at most 65 536 vertices is uploaded with 16-bit
ones, half the size (`vk_meshes`).

Two of those fields are what a voxel mesher needs and a model loader does not. The
**colour** is per vertex and multiplies the albedo and the texel — it is where a mesh's
baked light lives. The **layer** picks the tile of a texture array, so a whole world is one
texture and one bind.

## Compressed textures

`gfx.uploadCompressedTexture(image, SamplerDesc)` takes a `BcImage` and answers a `TextureHandle`
(or none, with the reason in `gfx.textureProblem()`). The handle goes to `Scene::add` like any other
and is released with `releaseTexture`. The blocks reach the GPU as they are: BC1 is 8 bytes for each
4 x 4 texels, BC2 and BC3 are 16, so a texture takes an eighth (BC1) or a quarter (BC2, BC3) of its RGBA8
size, and nothing is decoded or averaged on the CPU — the mip chain is part of the data.

```rs
let bc = BcImage::over(BcFormat::Bc1, 512, 512, 64, 10, segmentAddress, segmentBytes);
let tex = gfx.uploadCompressedTexture(bc, SamplerDesc { srgb: false });
if (tex.isNone()) { println(gfx.textureProblem()); }
```

**Layout.** One block of bytes, level-major and then layer-major, the order `Image::mipTail` uses:
all the layers of level 0, then all the layers of level 1, and so on. A layer of a level is
`max(1, (w + 3) / 4) * max(1, (h + 3) / 4)` blocks (a level is the side halved, at least 1, and a
level below 4 texels still takes one block), row of blocks 0 first, no padding. `levelBytes(m)` is one
layer of level `m`, `levelOffset(m)` where the level starts, `totalBytes()` the whole. Level-major is
what a Vulkan upload reads with one copy region per level over all the layers, so the upload is a single
`memcpy` into staging and a single `vkCmdCopyBufferToImage`; a level starts at a multiple of the block
size, which is what the copy needs (the device's `optimalBufferCopyOffsetAlignment` is a speed hint,
not a rule).

**Who owns the bytes.** Three ways in, each with one owner: `BcImage::zeroed(...)` (the image
owns a block it made; fill it with `putByte` or through `base()`), `BcImage::fromBytes(..., i8[])` (the
image holds the caller's array, not a copy, for as long as it lives), and `BcImage::over(..., address,
length)` (the caller's memory — a loader's segment — which the image neither copies nor frees). The
upload copies to staging before `uploadCompressedTexture` returns, as `uploadTexture` does, so the
caller may release a borrowed block at once.

**Refusal.** Nothing aborts on bad data. A side below 1 or above 16384, layers outside 1 to 256, more
levels than `floor(log2(max(w, h))) + 1`, an image past 1 GiB, a data length that is not exactly
`totalBytes()`, a null address: the `BcImage` is invalid (`isValid()`, `problem()`), the upload answers a
none handle, and `Renderer::textureProblem()` holds the reason.

**Sampler.** `nearest`, `anisotropy` and `repeat` are honoured. `mipmaps` means "use the levels in the
data" — nothing is built; false uploads level 0 alone. `srgb` selects the `_SRGB_BLOCK` format, so the
sampler decodes to linear light before it filters. `cutout` is **not** applied: the levels are the
data, and their alpha is not recomputed (a cut-out texture's levels must be made with the coverage
kept when they are encoded).

**Formats.** `VK_FORMAT_BC1_RGBA_UNORM_BLOCK` / `_SRGB_BLOCK` (133, 134), `BC2` (135, 136), `BC3` (137,
138). The device is asked for `textureCompressionBC` when it is created, and each format is checked
for the sampled-image and linear-filter features before it is used. BC1 here is the RGBA variant: with
`c0 <= c1` index 3 is transparent black, so a cut-out texture can use it.

**Without the feature.** When the GPU lacks `textureCompressionBC` (or the renderer was made with
`RendererDesc.compressedTextures` false) `uploadCompressedTexture` decodes level 0 of every layer to
RGBA8 on the CPU and uploads that as an ordinary texture, building a mip chain from it when the image
has more than one level — the same picture, at the memory and the decode time compressed upload avoids,
and the data's own levels are not used. `Renderer::compressedNative()` says which happened. Such a
texture is an ordinary one, so `updateTexture` accepts it; a native compressed texture refuses it.

The decoders (`BcDecode`) are the standard ones: BC1 in four-colour mode when `c0 > c1` and
three-colour with a transparent index 3 otherwise, BC2 with explicit 4-bit alpha, BC3 with its two
alpha modes; BC2 and BC3 colour blocks are always four-colour. The thirds round down. They are
covered by hand-computed answers in `examples/bc_check`.

**The CPU rasteriser** decodes layer 0, level 0 to opaque RGB and shows that, like any texture it is
given (nearest, one layer, no alpha); the other layers and levels are not decoded. A compressed
texture there refuses `updateTexture`.

**Not supported:** BC4, BC5, BC6H, BC7; building mip levels for compressed data; `updateTexture` on a
native compressed texture; recomputing `cutout` coverage.

## A program's own shading

The built-in shading is a textured mesh lit by a sun, eight lamps and an ambient, fogged. A
program whose look is its own brings its own stages instead (`gpu/shader.axle`), compiled to
SPIR-V and uploaded once — `gfx.uploadShader(ShaderDesc { kind, vert, vertBytes, frag,
fragBytes })` answers a handle, or none on the CPU fallback. A shader is one of three kinds:

| Kind | Stages | Used by | Reads |
|---|---|---|---|
| `Mesh` | vertex and fragment, over the 32-byte vertex | the draws added after `scene.useShader(h)` (until `useShader(ShaderHandle::none())` or `reset`) | set 1 binding 0: the draw's texture |
| `Background` | fragment | `scene.setBackground(h, tex)`: drawn over the whole frame before any draw, with no depth | set 1: its texture |
| `Pass` | fragment | `scene.addPass(h, tex, keep)`: drawn over the whole frame after the draws, in the order added | set 1: its texture; set 2: `shaders/post.glsl` |

Everything around the stages stays smalt's: the vertex format, the pipelines (a mesh shader gets
the same four — opaque or blended, one face or both — chosen by its draw's `Material`), the
targets, the order. A full-screen kind has no vertex stage of its own; smalt's full-screen
triangle feeds it `vUv`, (0, 0) at the top-left.

**What a shader is told** is in `shaders/frame.glsl`, which a program's GLSL includes:

* the frame block `fr` — the view-projection and its inverse (`invViewProj`: a pass turns a
  pixel and its depth back into a world point), the eye, the lights, the target's size, and
  **32 `user` vectors** whose meaning is the program's alone (`scene.setUser(i, Vec4)`);
* the draw's push block `dr` — its model matrix, its material, and **one `user` vector**
  (`scene.setDrawUser(v)`, taken by every draw, background and pass added after it).

A mesh shader also has the two vertex fields the built-in stages leave alone: the normal's
fourth component and bits 8–31 of the layer word (`MeshBuilder::vertexRaw(RawVertex { … })`
writes them; bits 0–7 stay the texture layer).

**What the program made on the device** is read as set 3. A shader says how many buffers and images
it reads (`ShaderDesc.buffers`, then `images`), its GLSL declares them at bindings 0, 1, 2…, buffers
first and `readonly`, and `scene.useBindings(h)` gives them — bindings of `renderer.device()`, taken
like `setDrawUser` by what is added after it:

```glsl
layout(std430, set = 3, binding = 0) readonly buffer Heights { float heights[]; };
```

A kernel sent before the frame can fill them, and nothing is copied (`examples/compute_draw`). A draw
whose shader is not given what it reads, or is given something that was released, is left out. The
GPU has to take that many (`GpuLimits.buffers`, and four images more than `images`), or the shader is
refused.

**An image of the device is a texture** after `renderer.textureFrom(image, sampler)`, for the built-in
shading and the program's alike, and shows what was last written to it. A flat image with one sample a
texel will do, whatever its layers and levels; `textureProblem` says why another will not.

**A pass** samples what came before it (`shaders/post.glsl`): `prevColor`, what the pass before
drew (the 3-D frame, for the first); `baseColor`, the last pass added with `keep` (or the 3-D
frame); `sceneDepth`, the 3-D frame's depth, 0 at the near plane and 1 at the far one — 1 where
only the background is. A bloom is three of them: an extract, a blur, and a composite that adds
`prevColor` (the blur) to `baseColor` (the frame the extract was kept from).

**The targets.** The 3-D frame is drawn into a colour target of the backend's own (16-bit float
where the device has one), then each pass draws from one target into another, and the last pass —
or a plain copy, when the program added none — draws into the window, with the overlay on top.
Three targets are always enough: a pass reads at most two and never the one it writes. A frame
holds at most `Scene::MAX_PASSES` (12) passes.

**Draws alike are one draw.** Those that follow each other in the draw order with the same mesh,
texture and material reach the GPU as one, of as many instances, whose matrices are a second vertex
buffer (`vk_instances`, `shaders/scene_many.vert`). The order is never changed for it, so add a
forest kind by kind. `examples/gpu_shaders` checks that not a pixel tells the two ways apart.

**Textures in linear light.** `SamplerDesc.srgb` uploads the texels as sRGB-encoded and averages
the mip chain in linear light, so a shader that lights in linear light samples linear light. The
built-in shading does not ask for it.

`examples/gpu_shaders` is all of it, small: a background, a tinting mesh shader, two passes, and
a frame read back and checked.

## Architecture

```
   your game                                  uses: Renderer Scene MeshBuilder Image Material ...
 ┌──────────────────────────────────────────────────────────────────────────────────────┐
 │ gpu/        renderer · scene · handle · mesh_builder · image · light · shader        │
 │             backend (trait GpuBackend) · frame_pixels · free_slot                    │
 │             srgb_table · mip_box                                                     │
 │   soft/     backend_soft          (the CPU rasteriser, behind the same trait)        │
 │   vk/       vk_backend · vk_frame_slots · vk_frame_reads · vk_overlay · vk_pipelines │
 │             vk_textures · vk_targets · vk_shaders · vk_uploads · vk_meshes           │
 │             vk_msaa · vk_passes · vk_frame · vk_sets · texture_shape · spirv         │
 │             layer_bands · vk_instances · vk_check (the headless test door)           │
 │   present/  window_device · window_frames · vk_surface · vk_surface_query            │
 │             vk_swapchain · vk_semaphore_rest · vk_readback · gpu_presenter           │
 │   device/   vk_context · vk_instance · vk_adapter · vk_limits · vk_features          │
 │             vk_names · vk_submissions · vk_graveyard · vk_cmd · vk_error             │
 │             vk_mem · vk_heap · heap_ranges · heap_check · image_move                 │
 │             pass_builder · pipeline_builder · vk_make · roomy_buffer · view_area     │
 │             pipeline_cache · kept_pipelines · kept_pipelines_check · fence_ring      │
 │             and what `GpuDevice` adds, in COMPUTE.md                                 │
 ├──────────────────────────────────────────────────────────────────────────────────────┤
 │ render/  video/  calx                                                                │
 │   video/<port>/sys_vk_surface    SEAM   a window -> a VkSurfaceKHR                   │
 ├──────────────────────────────────────────────────────────────────────────────────────┤
 │ platform/<port>/sys_gpu_loader   SEAM   find vkGetInstanceProcAddr                   │
 ├──────────────────────────────────────────────────────────────────────────────────────┤
 │ sys/vk/     the Vulkan ABI: constants, records, entry points, layout checks          │
 │ sys/posix/  posix_dl  (dlopen, dlsym — one declaration for both Linux ports)         │
 │ kernel/                                                                              │
 └──────────────────────────────────────────────────────────────────────────────────────┘
```

A module never reaches upward. `gpu/` is the new top layer: it reads `render/` (colours,
`Frame`, the CPU mesh), `video/` (`Window`), calx, and `sys/vk`. Nothing below imports it.
Inside it, the portable half (`renderer`, `scene`, `handle`, …) names `vk/` in one place only —
`Renderer` constructs a `VkBackend` — and `GpuCheck`, the public door a headless test uses to
look at the backend's blocks and constants, lives in `vk/` beside what it looks into.

The Vulkan code is three directories, each above the next. `device/` is the GPU with no window:
an instance, a device, memory, numbered submissions. It imports neither `video/` nor `render/`,
which `check_seam.sh` holds, so work that shows nothing can be built on it alone. `present/` is a
window as Vulkan sees one, and the only directory of the three that is handed a `Window`. `vk/` is
the renderer's backend, built on both. A device is opened in steps for that reason (`gpu_opening`):
the instance; then, once `window_device` has made its surface, the choice of a GPU, from which a
`QueueFilter` of `present/` leaves out those that cannot show it.

**There is one device.** The backend draws on the core of a `GpuDevice` (`device_core`) and has no
queue, memory or graveyard of its own, which is why it can lend that device. A program may use it from
other threads, so whatever the backend does with it is done under the device's lock.

### Why the seams are where they are

The repository's one architectural invariant is that **the operating system lives in the port
directories and nowhere else** (`tools/check_seam.sh`). Vulkan touches the OS in exactly two
places, so there are exactly two new seams, each one file per port:

* **Finding the loader.** `platform/posix/sys_gpu_loader` (X11 and Wayland share it) opens
  `libvulkan.so.1`; `platform/win32/sys_gpu_loader` opens `vulkan-1.dll`. Each yields one
  address, `vkGetInstanceProcAddr`. Everything else is asked of it by name. No library is
  linked, which is what lets a machine with no Vulkan driver build, run and fall back.
* **Making a surface.** `video/{x11,wayland,win32}/sys_vk_surface` turns the window's native
  handles into a `VkSurfaceKHR`. It is the only platform-shaped piece of Vulkan: the swapchain
  and the frame loop above it are identical on all three.

Everything else — `sys/vk` and all of `gpu/` — is portable, and `check_seam.sh` holds it.

### The fact table

Who writes each fact, when, and who reads it. A line with two writers would be a bug; there is
none.

| Fact | Carrier | Single writer | Window | Readers |
|---|---|---|---|---|
| The frame's description (camera, sun, lamps, fog, draws) | `Scene` fields | the program | between `reset()` and `render()` | `Renderer::render`, backends |
| Resolved mesh / texture / shader slot of each draw, background and pass | `DrawItem.meshSlot` / `.texSlot` / `.shaderSlot`, `PassItem` | `Renderer::render` | inside `render()`, before the backend call | the backend |
| A program shader's modules and pipelines | `VkShaders` slot | `VkShaders` (upload / release; a release buries the pipelines) | any time, single thread | `VkBackend` when recording |
| New texels for a texture | `VkUploads` queue | `Renderer::updateTexture` (copied to the CPU at once, to the slot's staging buffer once its submission is waited on) | recorded ahead of the next frame's scene pass | that frame's draws |
| A frame read back | `VkReadback`, of `WindowFrames` | `captureNext` arms it; the frame's commands copy the window's image; `present` waits for them and converts it | until the next `captureNext` | `captured()` |
| Draw order (opaque in submission order, then blended far to near) | `Scene.order` | `Scene::prepare`, called by `Renderer::render` | inside `render()` | the backend |
| Which backend slot a handle names | `HandleTable` | `Renderer` (upload / release) | any time, single thread | `Renderer` |
| A mesh's GPU buffers | `VkMeshes` slot | `VkMeshes::create` / `update` | `update` writes a *new* pair and buries the old | `VkBackend::recordDraw` |
| When a GPU object may be destroyed | `VkGraveyard` | `bury…` at release; `sweep` at frame start | `sweep` runs after the slot's submission is waited on | — |
| Which work has finished | `VkSubmissions.completed` | `VkSubmissions::wait`, under the device's lock | only grows | `VkGraveyard`, `VkBackend`, `GpuDevice` |
| What the driver compiled | `PipelineCache`, of `VkContext` | the driver, at each pipeline made | from `makeDevice` to `closeDevice`, which writes `pipelineFile` | every pipeline made |
| Device memory ranges | `HeapRanges`, one a block | `GpuHeap::alloc` / `release` | one thread at a time | `GpuHeap` |
| The `Frame` and `Draw` shader blocks | mapped uniform / push memory | `VkFrame::writeFrame` / `writeDraw` | before submit | the shaders |
| The 2-D layer's pixels | `Renderer.layer` (a block that only grows; outgrown ones kept until `close()`) | the program, through `overlay()` | cleared on first `overlay()` of a frame | the backend |
| Whether the swapchain is stale | `WindowFrames.stale` | set by `resize`, an out-of-date (or, at a moved size, suboptimal) acquire or present, `abandon`, and targets that could not be remade; cleared only by a rebuild that succeeded | read at the start of `render()` | `VkBackend::render` |
| Whether the window can show no more | `WindowFrames.lost`, or the device's own `lost` | `WindowFrames::note` (any `VkErr::isFatal` code) and the submit / wait paths | permanent once set | `isLost`, every entry point |
| Where a renderer's handle generations start | `HandleTable` seed | `Renderer`'s constructor (clock mixed with the window) | once | `HandleTable` |

## The CPU fallback, and what it cannot show

`SoftBackend` wraps `SoftDevice` behind the same `GpuBackend` trait. A program written against
`Scene` runs on it unchanged; it does not look the same, and that is stated once so a program
can predict it:

| | GPU | CPU fallback |
|---|---|---|
| Camera, sun, ambient (folded into the material), clear colour | yes | yes |
| The overlay, one pixel per pixel from the top-left, black (zero) transparent | yes | yes |
| Per-vertex colour (baked light) | yes | **dropped** — the CPU `Vertex` has none |
| Point lights (`lampLight`), fog | yes | **absent** — one directional light |
| `opacity`, `cutoff`, texture layers | yes | **ignored** — layer 0 only, always opaque |
| Mip chains, anisotropy, filter choice | yes | **ignored** — nearest |
| `Material::baked()` / `Material::voxel()`, `Scene::setSkyLight` | shades from vertex colour (and the sky colour) | switches the sun off for the draw; the sky colour is ignored — evenly lit |
| `directLight` between 0 and 1 | scales the sun, highlight included | on below 0.5, off above |
| A program's shaders (`uploadShader`) | yes | **none**: the handle is none, a mesh shader's draws take the built-in shading, a background or pass is not drawn |
| Images of the device (`textureFrom`) | yes | **none**: there is no device |
| `updateTexture`, `captureNext` | yes | yes |
| Compressed textures (`uploadCompressedTexture`) | sampled as they are (with `textureCompressionBC`), levels from the data | layer 0, level 0 decoded to opaque RGB |

Both shade in the same space: the swapchain and textures are `B8G8R8A8_UNORM` (unless a sampler
asks for `srgb`), so the built-in lighting and mip averaging run on the gamma-encoded values, as
the CPU rasteriser does — the two backends match, and neither is linear-light correct. (A surface that offers no `B8G8R8A8_UNORM` is given
its first format; if that is an sRGB one the picture comes out lighter than the CPU's.)

## The Vulkan backend

**Vulkan 1.0 plus `VK_KHR_surface` / `VK_KHR_swapchain`.** Not 1.3 with dynamic rendering: the
floor every driver, every Vulkan-over-Metal layer and the software rasteriser answers. Nothing
here needs a later feature, so the backend runs where a loader does. The device is opened with up to
1.2 where there is one, for the capabilities a program may ask of it.

**The bindings** (`src/sys/vk/`) were written from the Khronos registry — about 85 commands and
60 records — with every size and offset measured by a C compiler against the real
`<vulkan/vulkan.h>`. The script that first produced them is not part of this tree; they are
maintained by hand, a command at a time, and `vk_layout_check` holds every record to the measured
numbers: `examples/gpu_check` runs it, and so does `VkContext` before it fills its first record —
a compiler that laid one out differently sends `Auto` to the CPU instead of handing a driver
garbage. Output records the driver fills (properties, capabilities) are not declared as structs
but read at measured offsets (`vk_out`).

**One frame**, with two in flight (what it takes to show one is `window_frames`, what is drawn in it
is `vk_backend`): wait for the slot's last submission → sweep the graveyard → acquire an
image, waiting at most a tenth of a second (an out-of-date swapchain is rebuilt and the frame
skipped — that is how a resize is absorbed) → write the frame block, stage what is drawn on the
overlay (`layer_bands`: a small HUD costs what it covers, not the window) and any texture updates →
record (the uploads; one barrier for what the shaders read of the program's own work,
`vk_frame_reads`; the scene pass: background, opaque then blended draws; each program pass; the
present pass: the last pass or a copy, then the overlay; a read-back when one was asked for) →
submit → present. A steady frame allocates nothing; a swapchain rebuild
(which remakes the targets with it) and an overlay that outgrew its texture (made with room to
spare, so a drag-resize remakes it a handful of times) are the exceptions.

**Failure** has three outcomes, decided by the code and not by where it was met: out of date →
rebuild next frame; no image yet, no area → skip the frame; anything else (`VkErr::isFatal`: a
lost device or surface, a driver out of memory) → the backend is *lost*, `isLost()` says so, and
`render` answers false from then on. That includes a swapchain that cannot be rebuilt and a texture
upload that met a lost device — the cases that used to be a black window forever.

**Memory** is taken from the driver in 64 MiB blocks and sub-allocated (`vk_heap`), because a
driver promises only 4096 allocations and a voxel world has more chunk meshes than that. A request
the driver will not give a 64 MiB block for is retried with a block its own size, and a type it
refused is remembered as full until memory of it is given back. Which bytes of a
block are free is `heap_ranges`, which needs no device: `gpu_check` runs random traffic through it
and looks at every invariant — no overlap, alignment, free neighbours merged, `freeBytes` the sum
of the free ranges — at each step. The list of free ranges grows as needed, so a block that is cut
up finely loses nothing.

**Work is numbered.** Every submission gets a serial (`vk_submissions`), and since one queue
finishes them in order, one number says what is done. It is what a frame slot waits for before it
is written again, and what the graveyard dates its dead with.

**A resource is never destroyed while a frame can still name it.** `VkGraveyard` buries a
released resource with the serial of the next submission and frees it once every one before that
has finished. `Renderer::updateMesh` therefore makes a *new*
buffer pair, swaps it in and buries the old — never a write into a buffer the GPU may be
reading.

**Meshes are in the GPU's own memory.** Where the CPU can write it (an integrated GPU, a resizable
BAR) a mesh is a `memcpy`. Elsewhere it goes through a staging buffer, which the next frame copies
from ahead of its first pass (`mesh_copies`): remaking many meshes between two frames costs one
barrier and no submission. A program that uploads 64 MiB or 1024 meshes without drawing has them sent
by themselves. `RendererDesc.mappedMeshes: false` takes the staged way everywhere, to test it.

**Textures** carry their whole mip chain from the CPU: `Image::mipTail` builds each level as the
2 x 2 box of the one above, its colour weighted by alpha (a hole's black does not darken a leaf's
edge) and, with `SamplerDesc.cutout`, its alpha scaled so the share of texels that pass the alpha
test stays what level 0 has; with `SamplerDesc.srgb`, averaged in linear light. One submission of
its own (`upload_lane`) copies every level of every layer, and nothing waits for it: the draws that
sample the texture come after it on the queue. A program that uploads faster than the GPU copies is
held back past 16 uploads or 64 MiB on their way. A texture made without a chain can be rewritten every
frame (`updateTexture`, `vk_uploads`): the copy is recorded into the next frame's own commands,
ahead of its scene pass, and nothing waits.

**Shaders** are GLSL in `shaders/`, committed as SPIR-V (`src/gpu/vk/spirv.axle`), so a consumer
needs no glslang. See [Changing a shader](#changing-a-shader).

**Clip space** is one matrix, once: Camera and the frustum stay OpenGL-convention
(`ClipSpace::OpenGl`) everywhere in the library, and `VkFrame::clipFix` (`y' = -y`,
`z' = (z + w) / 2`) is applied to the view-projection when the frame block is written. Counter-clockwise stays the front face.

### Changing a shader

The SPIR-V is not rebuilt by the Axle build. After a shader edit:

1. Run `tools/build_shaders.sh <path to glslang>`. It compiles every module of `shaders/` for
   Vulkan 1.0 and rewrites `src/gpu/vk/spirv.axle` through `tools/spirv_tables.py` — which a
   program uses the same way for its own shaders, with `-I` pointing at smalt's `shaders/` for
   `frame.glsl` and `post.glsl` (`examples/gpu_shaders/build_shaders.sh` is one).
2. If `frame.glsl` changed, read the blocks' offsets back out of a module
   (`spirv-dis scene.frag.spv | grep "OpMemberDecorate.*Offset"`) and make the `FRAME_` / `DRAW_`
   constants in `vk_frame.axle` say the same; `GpuCheck::constants` then checks they still tile.

`examples/gpu_check` checks each module's header and size; that the words are what the GLSL
compiles to is as true as the last run of the script.

## How it is checked, and what is not

All of it is Axle, plus `check_seam.sh`:

| Check | What it holds |
|---|---|
| `axle build` / `axle check` (the examples; Windows, Linux X11, Linux Wayland) | The Axle compiles for every target `axle.toml` promises. |
| `examples/gpu_check` | Run in Axle, headless: the vertex layout byte by byte at the shader's offsets and what a vertex refuses; handles, including empty ones and two tables seeded apart; images, their size clamps and their mip chains (alpha-weighted colour, coverage kept for a cut-out at level 3); draw order — 3 000 blended draws sorted far to near, ties stable — and culling, with and without a camera; every member of both shader blocks at the byte the GLSL gives it, `lampLight`, the inverse view-projection and the `user` vectors included; a raw vertex's program bits; the shader and draw vector a draw takes, and the passes a scene accepts and refuses; `Mat4d::inverseChecked` both ways; an sRGB mip level averaged in linear light, and the tables for it against the formula; the facts written twice agreeing (`GpuCheck::constants`); the parts of the 2-D layer that are sent (`GpuCheck::overlayBands`); the Vulkan records' and this port's surface record's layouts; each SPIR-V module's header and size. |
| `examples/gpu_cube --gpu --smoke` / `--software --smoke` | A real device (or the CPU) opens, draws 120 frames with a mesh and a texture released and re-uploaded halfway — while the frames that drew them are in flight — reads one frame back, then the renderer is closed twice and a closed renderer is shown to refuse a frame and an upload. Exit code 0 when all held. |
| `examples/bc_check` | Block-compressed upload: the BC1, BC2 and BC3 decoders against hand-computed blocks; the layout arithmetic and every refusal a `BcImage` makes; a BC1 array of 8 x 8, two layers and four levels uploaded and read back, every level and layer (nearest and linear, UNORM and sRGB) within 3 of what the blocks decode to; BC2 and BC3 colour and alpha read back through an alpha test; the textured cube against the same texture uploaded as RGBA8 (the maximum and mean per-channel difference are printed); and, with `--bench`, the upload times, the bytes sent and a 30-cycle memory loop that must stay flat. `--nofeature` runs the decode fallback on a GPU that has the feature, `--software` the CPU rasteriser. |
| `examples/gpu_shaders` | A program's shaders on a real device: a background whose texture is rewritten each frame, a mesh shader, two passes; the frame read back has each one's mark where it should. Then the 2-D layer, drawn on somewhere else each frame and compared pixel for pixel, and a crowd drawn all at once compared with the same one drawn one by one. |
| `examples/compute_draw --smoke` | Kernels and frames on one device: a mesh raised by a buffer and coloured by an image that kernels rewrite before each frame, read back and compared with what the CPU computes; bindings remade while a frame reads them; frames read back while another thread sends work of its own to the same device; a pass skipped once the image it samples is released, a draw left out once its buffer is; an image refused as a texture. Then, with no renderer, what a `GpuPresenter` shows: an image stretched over the window and released right after, one in sRGB, one refused. |
| `examples/fluid --smoke` | A chain of kernels with a CPU version to answer to: 16 384 particles of water moved 40 steps by both, against three walls, none lost, none outside and each within 0.0007 of its other self, with 16-bit floats and without; water that goes from one to the other and back; a frame that has it where it is. |
| `gpu_cube --gpu --smoke` under the Khronos validation layer | The same run with `VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation` and `VK_KHRONOS_VALIDATION_VALIDATE_SYNC=1` (core, object-lifetime, thread-safety and synchronization checks): not one error or warning. A run, not a gate — the layer is not part of the tree. |
| `tools/vulkan_check.sh` | `device_check`, `gpu_shaders`, `compute_draw --smoke`, `fluid --smoke` and `gpu_cube --smoke` on a software Vulkan (lavapipe) under the validation layer, synchronization checks included, shader reads too where the layer can check them: their exit codes, and not one message. It fails if the layer did not load. CI runs it on every push. |
| `VkContext` at start-up | The record layouts again, on the machine that is about to use them, before any reaches a driver. |
| `check_seam.sh` (`--selftest`) | The OS stays inside the port directories — an `extern "C" from`, a bare `extern "C" fn`, a `native fn` or an `@link` outside a port is refused, and so is a `use` that crosses into another port, or one in `gpu/device/` that reaches a window. |

A smoke run steps its scene by a fixed sixtieth of a second, so the frame `gpu_cube` reads back is
the same picture every time: a change meant to leave the picture alone is checked by comparing
its `gpu_cube.bmp`, and `gpu_shaders.bmp`, with those of the version before, byte for byte.

**Not checked:** any device but one AMD discrete GPU and lavapipe; that the built-in shading's
picture is right (its pixels are compared between versions, not against a reference); that the
embedded SPIR-V is what the GLSL compiles to (see [Changing a shader](#changing-a-shader)); a
swapchain rebuilt, by a gate — a window was resized 25 times and minimised by
hand under the validation layer, on Windows, without a message, and no run in the tree does it; a
lost device or surface (the paths are written, not provoked); high-DPI; multiple monitors.

## How voxel-axle uses it

voxel-axle is the test the design was written against: 25 000 lines, an infinite streamed world,
and a CPU rasteriser with greedy meshing, smooth coloured light, ambient occlusion, soft sun
shadows, a one-bounce tint, a ray-marched cloud deck, fog toward the sky, bloom, god-rays and an
underwater haze. It now draws through `Renderer` when there is a GPU, and keeps its own
rasteriser when there is not; its `engine/render/gpu` is the whole port. What each piece became:

| voxel-axle | On `Renderer` |
|---|---|
| Chunk faces in `FaceMesh`, lit per corner per frame | Each chunk meshed into two `MeshBuilder`s (one-sided; water and partial tops two-sided) when its mesh or its light changes. A corner carries what it read of the light volumes — the light levels and occlusion in the layer word's program bits, the sun's visibility in `normal.w`, the bounce and sky access in the colour — and a `Mesh` shader does the per-frame arithmetic, the CPU's line for line. |
| The day | Thirty `user` vectors a frame: the sun, its tint, the sky's colours, the light model's constants. Day turns to night with no re-mesh. |
| World coordinates hundreds of thousands of blocks out | A render origin at the eye's chunk; chunk meshes are chunk-local and placed by whole blocks. |
| Sky, sun, moon, cloud deck | A `Background` shader; the deck is a texture rewritten each frame (`updateTexture`). |
| Fog toward the sky behind each surface, god-rays, underwater, bloom | `Pass` shaders reading `sceneDepth` and `invViewProj`; the bloom is an extract, a blur and a composite, with `keep`. |
| Mobs, torches, the selection outline | One mesh rebuilt each frame. |
| HUD and pause menu | `overlay()`, unchanged; the menu's veil is a pass, since the overlay cannot darken what is under it. |
| `--snap` | `captureNext` / `captured`. |

A pinned capture on each backend, side by side, is how the two are compared: 95–99 % of the
pixels within four levels of each other.

## Limits and next steps

* **Linux: the Vulkan path has run on a software device only**, through X11 and through Wayland.
* **A program's shaders are SPIR-V it compiles itself** (`tools/spirv_tables.py`); the CPU
  fallback cannot run them. A pass reads two colour targets and the depth, no more.
* **Only draws alike are instanced**, and with the built-in shading: a program's shader is given its
  matrix and its `user` vector one draw at a time.
* **No shadow maps**, and MSAA only when asked for (`RendererDesc.samples`). A program
  draws shadows the way voxel does — baked into its vertices — or not at all.
* **A texture with a mip chain cannot be rewritten in place** (`updateTexture`), and the chain is
  built on the CPU, by the thread that uploads it.
* **Eight point lights**, per-pixel, no shadows.
* **The device name is not shown** — only its kind (discrete, integrated, software) — because
  turning a C string into an Axle `string` has no precedent in the library yet.
* **Wayland**: the window already carries a shared-memory buffer from its CPU blit; a program must
  present through one path only. `Renderer` does; `Window::show` on Wayland attaches the CPU's
  buffer again, so it belongs to the CPU path.
* **A renderer belongs to the window it was made on.** `render` takes the window again (the
  program owns it) and refuses any other one.
* **A lost device is permanent**: `render` answers false from then on, and `Renderer::isLost()`
  says so — the program drops the renderer and makes a `Backend::Software` one (`gpu_cube` shows
  how). Handles from the old renderer resolve to nothing in the new one; re-upload.
* **Blended draws are sorted per draw, not per triangle**, by the box centre (bounded draws) or
  the model's origin: two intersecting translucent meshes can sort wrong.
* Everything the CPU renderer's own list in `LIMITATIONS.md §1.8` says still holds for the fallback.
