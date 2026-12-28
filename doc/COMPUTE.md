# Computing on the GPU

`GpuDevice` is a GPU without a window: buffers, kernels, and lists of work to run on them. It
needs no `Platform`, no display and no renderer, and a program that uses only this imports nothing
of the window system. What is built from it — a solver, a matcher, a sort — is the program's; smalt
provides the parts and knows none of the uses.

> **Status.** Compute works on Vulkan 1.0 and later. Images, drawing without a window, and sharing a
> device with `Renderer` are not there yet: today a `Renderer` and a `GpuDevice` are two devices,
> and what one makes the other cannot see.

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
to `bind`. `examples/device_check` has nine of them.

## Batches

**A batch is a list.** Adding to it calls no Vulkan and takes no lock, so any thread can fill its own.
It can be sent again and again, and changed right after it was sent.

| Command | |
|---|---|
| `upload`, `copy`, `fill` | Bytes from memory, from a buffer, or one word repeated. |
| `pushI32`, `pushF32`, `pushI64`, `pushF64` | Push constants for the dispatches added after. |
| `dispatch` | A kernel over a number of workgroups. |
| `dispatchIndirect` | The same, the number read from a buffer when the GPU gets there. |
| `mark` | A time stamp, read with `times`. |
| `barrier` | For `BarrierMode::Manual`. |

`dispatchIndirect` is how the GPU decides. An iterative solver can be sent as one batch of hundreds of
iterations, whose kernels zero the counts once the residual is small: what is left costs almost
nothing, and the CPU is never asked. `examples/device_check/src/gradient.axle` does this.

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

`GpuDesc.need` lists what the program cannot do without: a GPU lacking one is passed over, and when none
is left the error (`GpuFault::Missing`) names it. For the others, `gpu.has(cap)`. A capability the GPU
has is always on. A kernel that declares any other SPIR-V capability — 16-bit floats, subgroups — is
refused, since the device was not made with it.

`GpuDevice::list()` shows every GPU with its identity, limits and capabilities, and `GpuDesc.index` picks
one. Otherwise the best is taken: discrete before integrated, never a software Vulkan unless
`GpuDesc.software` is set. `GpuDesc.maxVersion` lowers the version, to test what an older driver would do.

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
workgroups larger than `limits()` says, or read indirect counts above the limit. `GpuDesc.validation`
turns on the Khronos layer, where it is installed.

## Threads

Any thread may call any method of a `GpuDevice`: each takes the device's lock, and `wait` lets go of it
every millisecond. To share one, hold it as `Shared<GpuDevice>` (`share new GpuDevice(…)`).

`submit` waits when 32 batches are unfinished, holding the lock until the oldest is over.

## The same result twice

On one GPU, with one driver and one SPIR-V, a kernel whose own order is fixed gives the same bits every
time. `gpu.identity()` is what to store beside a result that has to be reproduced. Between two GPUs, or a GPU
and the CPU, floats may differ. A sum is only reproducible if the kernel adds in a fixed order;
`device_check`'s does.

## How it is built

```
gpu_device          the public face: the lock, the checks, the order of things
  gpu_opening         instance -> gpu_survey (every GPU, what each can do) -> device
  device_objects      device_buffers, device_kernels, device_bindings, binding_layouts
  batch_review        is this batch one that can run?
  batch_uses          what each command touches, as barrier_plan is told it
  batch_encoder       a batch as Vulkan commands, each after its barrier
  batch_slots         what each batch in flight has of its own; gpu_clock reads its times
  staging_shelf       the memory uploads go through
  vk_submissions, vk_graveyard, vk_heap      shared with the renderer (doc/GPU.md)
```

Some choices worth knowing:

* **Barriers are global.** Drivers do the same work for a barrier on one buffer as on all of them, and one
  barrier then serves several results.
* **Every wait is direct.** Vulkan also orders a stage after what the stage it waits for had waited for. The
  planner does not use that: recent validation layers lose track of it and report hazards that are not.
* **Tables start empty and double.** What is read together is stored together, one record an object.
* **Bindings belong to no kernel.** Every buffer is a storage buffer, so a set's layout depends only on how
  many there are, and one set serves all kernels with as many.
* **Descriptor sets are never freed**, only used again once the GPU is done with them.
* **A batch is recorded again each time it is sent.** Nothing is cached between two submissions, nor are
  compiled kernels between two runs of the program.

## How it is checked

`examples/gpu_check`, without a GPU: the barrier planner against its judge, exact barrier counts, the reading
of SPIR-V, and the layout of every record against the C headers.

`examples/device_check`, with one: every command; dependent dispatches in all three barrier modes; forty
random batches equal to the CPU doing one thing after the other; a hundred batches in flight; the nearest of
2 048 words of 256 bits for 2 048 others, equal to the CPU's; a conjugate gradient in 64-bit floats that stops
by itself, its residual computed by the CPU and two runs identical; mistakes refused; 5 000 buffers released
while in use, 300 alive at once; four threads on one device. `--validate` turns the Khronos layer on,
`--vulkan-1.0` holds the version down, `--gpu=N` picks the GPU. CI runs it on a software Vulkan, both ways.

It has run on an AMD discrete GPU and an AMD integrated one on Windows, and on lavapipe on Linux. NVIDIA and
Intel drivers, and a real GPU on Linux, have not been tried.
