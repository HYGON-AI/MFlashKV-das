# IoLink transport design

MFlashKV lets an accelerator read and write 4 KiB blocks on an NVMe SSD. The Linux target owns the SSD controller and exports its queues. Each IoLink connects an accelerator to one NVMe I/O queue pair. The application chooses a link for each request and owns the payload buffers.

## Batch interface

An `IoBatch` describes work for one link. It contains a request list, a device-side count and one result per request. Each request names a block relative to the link and supplies its own buffer address.

1. `submit_batches` reads each link's count and issues the first wave of requests. Independent work can run while the SSD processes that wave.
2. `finish_batches` completes the first wave, then issues and completes any remaining waves. Once finish completes on the stream, the application can inspect each result and consume successful reads.

Wave scheduling stays on the accelerator. Updating the requests and counts in device memory lets the application replay the same graph with a different workload. A link with a count of zero stays idle.

## Backend

NMZ (gfx938) and Shaobo (gfx946) share the HCU host ABI and batch descriptors. The shared library can embed either or both HIP device images. HIP selects the matching image when launching on a device.

| Backend | Transport | Host API |
|---|---|---|
| NMZ and Shaobo | RoCEv2 RC queue pair driven from device memory, to a verbs target on the SSD host | [mflashkv::hcu](include/mflashkv/hcu.hpp) |

Talking to the target requires no change on either side, so the modules and the ABI in [target_uapi.h](include/mflashkv/target_uapi.h) are the upstream ones. Only the initiator is new.

## Data path

The upstream implementation drives the queue pair through DOCA GPUNetIO, which hides the queue as an opaque object behind helpers. On this platform there is no equivalent, so the device code speaks mlx5 directly. The host obtains raw ring pointers with `mlx5dv_init_obj` and maps them into device address space; the device writes WQE segments into the SQ ring, rings the doorbell and polls the CQ.

One CTA per batch, one 64-lane wavefront per CTA. The wavefront leader owns the queue: it computes producer indices, sets the SQ doorbell record, writes the blueflame register and polls. Other lanes help build scatter/gather segments and fill NVMe staging commands, and every queue mutation the leader makes is separated from their reads by `__syncwarp`.

The parts that differ from a CUDA target:

| Concern | Shared HCU implementation |
|---|---|
| Wave width | 32 → 64. Every ballot mask is 64-bit, the resume-prefix scan uses `__ffsll`, and each kernel launches with 64 lanes. |
| Doorbell | An aligned 64-bit store into the UAR page mapped with `hipHostRegisterIoMemory`. A `__threadfence_system()` before it makes the WQE stores visible system-wide. |
| Device clock | `__builtin_amdgcn_s_memrealtime`, converted from the device's wall-clock rate once at `create_context` so the device never divides. |
| Memory ordering | Unconditional `__threadfence_system()`; the CUDA-only `GPU_DIRECT_RDMA_WRITES_ORDERING` capability query has no equivalent and is not needed. |
| Queue depth and SGEs | `max_sge` on this NIC is 30, and the QP is created with exactly that many, so one WQE carries 30 pages instead of 16. |

### Ordering between the device store and the NIC doorbell

A store by the HCU is not automatically visible to the NIC as a remote read of that memory. The design does not trust local visibility; it uses remote memory ordering. The publication sequence for one wave is:

```
RDMA Write  local NVMe SQ staging  ->  target sq MR      (no completion requested)
RDMA Write  the wrapped remainder  ->  target sq MR      (only when the SQ wraps)
RDMA Read   the last word of that range in target sq     <- ordering round trip
RDMA Write  the 4-byte doorbell    ->  target sqdb MR    (fenced)
```

Work requests on one RC queue pair execute in order. The fenced doorbell write waits for the Read in front of it to complete, and the Read completing proves the SQ bytes are in the target's memory. This costs one round trip per wave and removes the need for any CPU involvement.

Completion direction is the same shape: an RDMA Read pulls the target's NVMe CQ back into device memory, the wavefront polls the NIC CQ for the CQ-Read WQEs, and `consume_cq` walks the valid prefix. With `ReadPolicy::Fused` the payload pages for a read are posted in the same NIC submission, which is what the policy name means; `Pipelined` fetches them after the NVMe statuses come back.

The CQ head doorbell is written back only when the wave produced nothing but errors or the NIC SQ is close to full. Otherwise it accumulates, saving a round trip per wave.

### Two-stage submission

`submit` returns after the first wave, which may hold at most `depth - 1` requests; the ring keeps one free slot so full and empty stay distinguishable. `finish` completes that wave and then issues the rest, one wave at a time.

## Host side

`create_context` opens the NIC, allocates the protection domain and reads the device clock rate. `prepare_link` builds the RC queue pair, allocates and registers the device-side staging area, copies the `DeviceLink` image into device memory and returns the local peer for the target. `activate_link` is called once the target acknowledges the connection. `register_buffer` registers one caller-owned device allocation for its `lkey`; the library never frees it.

Every device-visible host pointer the kernels use comes from `map_gpu`, which registers each SQ or CQ range as a whole and maps DBREC and UAR pages separately. A whole-range registration gives the device one flat address for ring arithmetic; overlapping requests reuse an existing registration when it covers the requested range.

## Failure handling

A NIC error, an invalid CQE or a timeout during completion sets `link.device->state.fault` and stops further I/O on that link. A host launch returning 0 means only that the kernel was enqueued; execution errors surface on synchronization.

On a HIP error the context isolates every queue pair into the error state before HIP cleanup and keeps its resources. `-EOWNERDEAD` from any entry point means the process must exit and restart. `close_context` synchronizes the device, isolates the queue pairs and releases mappings, registrations, queue pairs and the device, in that order.

For the public types, buffer lifetimes and error handling, see the [API guide](API_IOLINK.md).
