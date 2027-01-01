# Computing and drawing on the GPU

`GpuDevice` is a GPU without a window: buffers, images, kernels, draws, and lists of work to run on them. It
needs no `Platform`, no display and no renderer, and a program that uses only this imports nothing
of the window system. What is built from it — a solver, a matcher, a sort — is the program's; smalt
provides the parts and knows none of the uses.

> **Status.** Computing, images and drawing work on Vulkan 1.0 and later, on a device of their own, on
> a `Renderer`'s, or shown in a window by a `GpuPresenter`.

## A whole program

```rs
let gpu = new GpuDevice(GpuDesc { need: [Cap::Float64] });
defer gpu.close();

let kernel = gpu.kernel(KernelDesc {
    code: Kernels::scale(),                       // SPIR-V words
    bytes: Kernels::scaleBytes(),
    access: [Access::ReadWrite],                  // what it does with binding 0, 1, 2...
    pushBytes: 4,
});
let values = gpu.buffer(BufferDesc { bytes: size });
let result = gpu.buffer(BufferDesc { bytes: size, memory: BufferMemory::Readback });
let bound  = gpu.bind([values]);

let work = new GpuBatch();
work.upload(values, 0, address, size);            // the bytes are copied now
work.pushI32(0, count);
work.dispatch(kernel, bound, groups, 1, 1);
work.copy(values, 0, result, 0, size);

let ticket = gpu.submit(work);                    // does not wait
if (gpu.wait(ticket, 1000)) {
    gpu.read(result, 0, address, size);
}
```

A kernel is a GLSL compute shader compiled to SPIR-V with `tools/spirv_tables.py`. Its storage
buffers are `set = 0, binding = 0, 1, 2…`, in the order of `KernelDesc.access` and of the list given
to `bind`. `examples/device_check` has a dozen of them.

## Batches

**A batch is a list.** Adding to it calls no Vulkan and takes no lock, so any thread can fill its own.
It can be sent again and again, and changed right after it was sent.

| Command | |
|---|---|
| `upload`, `copy`, `fill` | Bytes from memory, from a buffer, or one word repeated. |
| `pushI32`, `pushF32`, `pushI64`, `pushF64` | Push constants for the dispatches and draws added after. |
| `dispatch` | A kernel over a number of workgroups. |
| `dispatchIndirect` | The same, the number read from a buffer when the GPU gets there. |
| `uploadImage`, `copyToImage`, `copyFromImage`, `copyImage` | One level of one layer of an image, from memory, to and from a buffer, or to another. |
| `clearImage` | A colour over every level and layer. |
| `shrinkImage` | Each level from the one before it. Needs `Cap::Draw`. |
| `beginTarget`, `draw`, `endTarget` | Drawing, below. |
| `mark` | A time stamp, read with `times`. |
| `barrier` | For `BarrierMode::Manual`. |

`dispatchIndirect` is how the GPU decides. An iterative solver can be sent as one batch of hundreds of
iterations, whose kernels zero the counts once the residual is small: what is left costs almost
nothing, and the CPU is never asked. `examples/device_check/src/numbers/gradient.axle` does this.

## Images

```rs
let picture = gpu.image(ImageDesc { format: ImageFormat::Rgba16Float, width: 1024, height: 1024,
                                    mips: 11, storage: true });
let mixed   = gpu.sampler(SamplingDesc { repeat: true });
let bound   = gpu.bindAll([Bound::sampledAt(picture, mixed, 0), Bound::stored(picture, 1)]);
```

An image is flat, a volume or a cube, with levels and layers. Any can be sampled and copied; being written by
kernels (`storage`) and drawn into (`target`) is asked for. Not every GPU takes every format for every use:
`gpu.takes(format, storage, target)` says.

`bindAll` gives a kernel buffers and images together, and `KernelDesc.access` says what it does with each:

| `Access` | In GLSL | Given as |
|---|---|---|
| `Read`, `Write`, `ReadWrite` | `buffer` | `Bound::whole(buffer)` |
| `Sampled` | `sampler2D` and its like | `Bound::sampled(image, sampler)`, or one level with `sampledAt` |
| `ImageRead`, `ImageWrite`, `ImageReadWrite` | `image2D` and its like | `Bound::stored(image, level)` |

A level cannot be sampled and stored by the same kernel: the GPU arranges its texels for one or the other.
To make a level from another, name both, as above. An image of whole numbers, or of any format the GPU does
not mix, needs a sampler made with `nearest`.

In a buffer, the texels of a level are its rows one after the other with nothing between them
(`ImageDesc::bytesAt`).

## Drawing

Drawing goes into images. A *raster* is two shaders and the fixed state of a draw; it is made once, for
targets of given formats.

```rs
let color  = gpu.image(ImageDesc { format: ImageFormat::Rgba8, width: 640, height: 480, target: true });
let depth  = gpu.image(ImageDesc { format: ImageFormat::Depth32, width: 640, height: 480, target: true });
let raster = gpu.raster(RasterDesc {
    vertex: ShaderCode { code: Shaders::vertex(), bytes: Shaders::vertexBytes() },
    fragment: ShaderCode { code: Shaders::fragment(), bytes: Shaders::fragmentBytes() },
    streams: [VertexStream { stride: 12 }],
    fields: [VertexField { location: 0, format: VertexFormat::Float3 }],
    access: [Access::Sampled],
    colors: [ImageFormat::Rgba8],
    depth: DepthTest { on: true },
});

work.beginTarget(TargetDesc {
    color: ColorTarget { part: ImagePart::first(color) },
    depth: DepthTarget { part: ImagePart::first(depth) },
});
work.draw(DrawDesc { raster: raster, bindings: bound, count: 36,
                     vertices: VertexSpans { first: BufferSpan::whole(corners) } });
work.endTarget();
```

* **A target** is up to four colours and a depth, each a level of a layer: `color`, `second`, `third`,
  `fourth`, `depth`. Each is kept, cleared or discarded first (`Load`). With several samples a texel,
  `resolve` is where their mean goes. A target with only a depth makes a shadow map; read it with a
  sampler made with `shadow`.
* **A draw** reads up to four streams of vertices, each going forward with the vertices or with the
  instances, or none at all: a vertex shader can read buffers through its bindings instead. `indices` are
  32 bits, or 16.
* **`counts`** has the GPU read the numbers of the draw from a buffer when it gets there, so a kernel can
  decide what is drawn, in the same batch.
* **`area`** keeps a draw inside a rectangle of the target, which is how several maps share an image.
* **Vulkan's corners are not OpenGL's:** (-1, -1) is the top left, and depth goes from 0 to 1.
* **Shaders that draw only read:** `Access::Read` for buffers, declared `readonly` in GLSL, and
  `Access::Sampled` for images.

Between `beginTarget` and `endTarget` only draws and marks can come: the GPU waits before a target for
everything its draws read, and never inside.

## Order, and who keeps it

Commands behave as if they ran one after the other, and batches in the order they were sent. In
fact a GPU overlaps whatever it is not told to keep apart, so between two commands that share a
buffer, one of them writing it, there must be a barrier. smalt works out where from
`KernelDesc.access`, and puts none between commands that only read the same thing or share nothing.

That makes a false `access` a race. **When a result is wrong, try `BarrierMode::Full` first**: it waits
between all commands, and if the result changes, a kernel does something it does not declare.
`BarrierMode::Manual` leaves the waits within a batch to the program.

The planner (`barrier_plan`) is a pure function of the declared uses. `gpu_check` runs random batches
through it and has `barrier_check`, which shares none of its reasoning, look for a hazard left open.

## Memory

| `BufferMemory` | Who reaches it |
|---|---|
| `Device` | The GPU, at full speed. The CPU goes through `upload` and `copy`. |
| `Upload` | The CPU writes it with `write`, the GPU reads it. |
| `Readback` | The GPU writes it, the CPU reads it with `read`. |

`write` and `read` refuse a buffer that unfinished work uses, rather than race with it. Anything may be
released while it is in use: it goes away when the work sent so far is over.

Running out of memory is an error like another. The device stays usable: release something and try
again. Before giving up, `buffer` and `submit` wait for the GPU and free what was already released.

The bytes of an `upload` pass through memory smalt keeps for the next ones: one block for a program that
waits for each batch, as many as upload at the same time for one that does not. `upload` copies them
twice, into the batch and out of it; for a lot of data, `write` them to an `Upload` buffer and `copy` that.

## Capabilities

The base is Vulkan 1.0. The rest is asked for by name, never by version:

| `Cap` | What it gives |
|---|---|
| `Float64`, `Int64`, `Int16` | Those types in kernels. |
| `Timestamps` | `mark` and `times`. |
| `FloatControls` | A kernel can fix rounding, denormals and NaN; `floats()` says which. |
| `MemoryBudget` | `space().free`. |
| `Draw` | `raster`, and `shrinkImage`. A GPU made only to compute lacks it. |
| `Float16` | 16-bit floats in kernels: half the size, three decimal digits. |
| `Storage16` | Buffers of 16-bit floats and integers. Without it a kernel packs them two to a word (`packHalf2x16`). |
| `StorageFormats` | Kernels store images of any format; without it, those of four channels and the 32-bit ones of one. |

`GpuDesc.need` lists what the program cannot do without: a GPU lacking one is passed over, and when none
is left the error (`GpuFault::Missing`) names it. For the others, `gpu.has(cap)`. A capability the GPU
has is always on. A kernel that declares any other SPIR-V capability — 8-bit integers, subgroups — is
refused, since the device was not made with it.

In GLSL, 16-bit values take `GL_EXT_shader_explicit_arithmetic_types_float16` and
`GL_EXT_shader_16bit_storage`. Compiled for Vulkan 1.0, as `tools/spirv_tables.py` does, add
`#pragma use_storage_buffer`: without it some validation layers take the buffers for uniform ones, and complain.

`GpuDevice::list()` shows every GPU with its identity, limits and capabilities, and `GpuDesc.index` picks
one. Otherwise the best is taken: discrete before integrated, never a software Vulkan unless
`GpuDesc.software` is set. `GpuDesc.maxVersion` lowers the version, to test what an older driver would do.

Kernels and rasters are compiled by the driver when they are made. What it compiled is shared by
everything the device makes, and with `GpuDesc.pipelineFile` it is kept in that file for the next
start. The file is written when the device closes, if something new was compiled; a missing, damaged or
foreign one is an empty cache, never an error. It holds one GPU's pipelines: a program that may run on
two names a file for each.

## On a renderer's GPU

A program that draws with `Renderer` has a device already, and `renderer.device()` is it: same GPU, same
memory, same queue. It is used like any other, with two differences.

* **What it can do is asked of the renderer**: `RendererDesc.need` is `GpuDesc.need`, and `robust`,
  `softwareVulkan` and `validation` have their namesakes there too.
* **It goes with the renderer.** Closing it does nothing; close the renderer. When the CPU draws there is no
  device, and `device()` throws `GpuFault::Unavailable`; `isGpu()` says it beforehand.

Work and frames run in the order they are sent, so what is submitted before a `render` is over when that
frame is drawn, with no wait on the CPU. The frame reads it without a copy: buffers and images through
`scene.useBindings`, in shaders of the program's; images as textures, after `renderer.textureFrom`
([`GPU.md`](GPU.md#a-programs-own-shading)). `examples/compute_draw` does both.

## In a window, without a renderer

A program that makes its whole picture itself needs a window and nothing else of `Renderer`:

```rs
let screen = new GpuPresenter(win, GpuDesc { need: [Cap::Draw] }, true);   // true: at the display's pace
defer screen.close();
let gpu = screen.device();

gpu.submit(work);                                 // draws or computes `picture`
screen.show(picture, win);
```

`show` copies the first level and layer of the image over all of the window, stretched to fit, after
the work sent before it. It follows the window's size, and answers false when there is nothing to
show in: a minimised window, or one between two sizes. Texels are shown as they are, 0 black and 1
white; an sRGB image goes through a window that encodes the same way. Depths, whole numbers, volumes
and images of several samples are refused.

`captureNext` and `captured` read back what was shown, as a `Renderer`'s do. A window has one
presenter or one renderer at a time, on the window's thread; the device is for any thread, and is
closed by the presenter. `examples/compute_draw --picture` is one.

## Errors

Everything raises `GpuError`, and its `kind` says what can be done:

| `GpuFault` | |
|---|---|
| `Unavailable` | No Vulkan, or no GPU that will do. |
| `Missing` | A capability is. |
| `OutOfMemory` | Release something, and try again. |
| `Invalid` | A mistake in the program: a released buffer, a range past the end, push constants never set. The message names the command. Nothing was sent. |
| `Lost` | The driver took the GPU back. Only a new device will do. |

`Lost` is most often a dispatch that ran too long: Windows allows about two seconds. Cut long work into
several dispatches; `times` tells how long each takes.

What is **not** checked: what a kernel does. It can run past the end of a buffer (kept inside it by
`GpuDesc.robust`, which is on), write one it declared `Read`, use a binding it was not given, have
workgroups larger than `limits()` says, or read indirect counts above the limit. Nor is it checked that the
vertices a draw reaches are inside their buffers (`robust` keeps them there too), or that a fragment shader
writes the colours its raster lists. `GpuDesc.validation`
turns on the Khronos layer, where it is installed.

## Threads

Any thread may call any method of a `GpuDevice`: each takes the device's lock, but `wait` does not
keep it while the GPU works. To share one, hold it as `Shared<GpuDevice>` (`share new GpuDevice(…)`).
The device of a renderer is lent, and a task may not borrow it: hold the renderer as `Shared<Renderer>`,
give the task that, and call `device()` there. The functions it is passed to take a `Shared<Renderer>` too
(`examples/compute_draw`).

`submit` waits when 32 batches are unfinished, holding the lock until the oldest is over.

## Fast kernels

`examples/fluid` is a kernel program that was measured rather than guessed at: neighbours found among
millions of particles that move, sixty times a second and more. What made the difference there, on an
RX 6700 XT, is likely to elsewhere:

* **Memory is what a kernel waits for.** Sort so that what is read together is stored together, and keep
  what the inner loop reads small: 8 bytes a particle there, in 16-bit floats, beside the exact 16.
* **Read several, then work on several.** The loops take four particles at a time.
* **Write once all is read.** Nine words written one by one between the reads, rather than together at the
  end, made a pass take up to twice as long.
* **No read inside a `?:`.** It becomes a branch: read first, then choose.
* **A GPU with little to do slows down.** Time it at work, with `mark` and `times`, not after a pause.

## The same result twice

On one GPU, with one driver and one SPIR-V, a kernel whose own order is fixed gives the same bits every
time. `gpu.identity()` is what to store beside a result that has to be reproduced. Between two GPUs, or a GPU
and the CPU, floats may differ. A sum is only reproducible if the kernel adds in a fixed order;
`device_check`'s does.

## How it is built

```
gpu_device          the public face: the lock, the checks
device_core         what is behind the lock, which a Renderer draws on too: sending, waiting, sweeping
  gpu_opening         instance -> gpu_survey (every GPU, what each can do) -> device
  device_objects      device_buffers, device_images, device_samplers, device_bindings
    device_kernels, device_rasters      both keep their pipelines in a pipeline_table
    binding_layouts, device_passes      Vulkan objects that depend on a shape, made once each
  batch_review        is this batch one that can run? with image_work_review, target_review, draw_review
  batch_uses          what each command touches, as barrier_plan is told it
  batch_encoder       a batch as Vulkan commands, each after its barrier
    image_encoder, raster_encoder       those on images, and those that draw
  batch_slots         what each batch in flight has of its own; gpu_clock reads its times
  staging_shelf       the memory uploads go through
  vk_submissions      which work is over; fence_ring lends a waiting thread what tells it
  vk_graveyard, vk_heap      described in doc/GPU.md
```

Some choices worth knowing:

* **Barriers are global.** Drivers do the same work for a barrier on one buffer as on all of them, and one
  barrier then serves several results.
* **An image is as many resources as it has levels and layers.** Each is in a layout of its own, which the
  planner changes in the same barrier as the wait.
* **Every wait is direct.** Vulkan also orders a stage after what the stage it waits for had waited for. The
  planner does not use that: recent validation layers lose track of it and report hazards that are not.
* **Tables start empty and double.** What is read together is stored together, one record an object.
* **Bindings belong to no kernel.** A set's layout depends only on how many things there are and the kind of
  each, so one set serves all the kernels and rasters that want the same.
* **A pass waits for nothing.** All barriers are recorded before it, so a render pass depends on its formats,
  samples and loads alone: 64 bits tell one from another (`pass_shape`).
* **A draw is plain values.** Batches keep them side by side, and no draw allocates.
* **Descriptor sets are never freed**, only used again once the GPU is done with them.
* **A batch is recorded again each time it is sent.** Nothing is cached between two submissions, nor are
  compiled kernels between two runs of the program.

## How it is checked

`examples/gpu_check`, without a GPU: the barrier planner against its judge, exact barrier counts, the reading
of SPIR-V, and the layout of every record against the C headers.

`examples/device_check`, with one: every command; images of every shape and format against the bytes they
were made from; draws read back texel by texel — instances and counts written by a kernel, depth, a shadow
map, two targets, four samples a texel; dependent dispatches in all three barrier modes; forty
random batches equal to the CPU doing one thing after the other; a hundred batches in flight; 16-bit floats
known to the last bit, or their kernel refused; the nearest of 2 048 words of 256 bits for 2 048 others, equal to the CPU's; a conjugate gradient in 64-bit floats that stops
by itself, its residual computed by the CPU and two runs identical; mistakes refused; 5 000 buffers released
while in use, 300 alive at once; four threads on one device; waits that end
with the work, or on time beside a longer one. `--validate` turns the Khronos layer on,
`--vulkan-1.0` holds the version down, `--gpu=N` picks the GPU. CI runs it on a software Vulkan, both ways.

It has run on an AMD discrete GPU and an AMD integrated one on Windows, and on lavapipe on Linux. NVIDIA and
Intel drivers, and a real GPU on Linux, have not been tried.
