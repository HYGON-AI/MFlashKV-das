# IoLink and IoBatch API

Use `mflashkv` for the shared descriptors and `mflashkv::hcu` for the host API on NMZ (gfx938) and Shaobo (gfx946). The original `mflashkv::nmz` namespace and symbols are available through the same library. Each request transfers one 4 KiB block. Host calls that return `int` report zero on success or a negative errno on failure.

| | HCU initiator |
|---|---|
| Public header | [hcu.hpp](include/mflashkv/hcu.hpp) |
| Device link layout | [nmz_link.hpp](include/mflashkv/nmz_link.hpp) |
| Link and stream | `mflashkv::hcu::IoLink` and `hipStream_t` |
| Read and write examples | [Read](examples/nmz/read.cc), [write](examples/nmz/write.cc), [setup](examples/nmz/common.hpp) |

## Requests, counts and graph replay

The [shared types](include/mflashkv/batch.hpp) can be included without the HIP runtime. Each `mflashkv::IoBatch` holds the device handle from one open link, a `RequestView` and a parallel `IoStatus` array. The host constructs the same descriptor for any backend.

```cpp
mflashkv::IoBatch batch{link.device, {d_items, d_count, capacity}, d_results};
```

- `d_items` holds `capacity` entries of type `mflashkv::IoRequest`. Each gives a zero-based block number relative to the link's `first_block`, the absolute address of a 4 KiB device page, and the `lkey` of the registration covering it. One batch can span multiple registered allocations. A read fills the page and a write consumes it.
- `d_count` points to one device-side `uint32_t` per link. Allocate `capacity` results starting at `d_results`. Align the array to `alignof(mflashkv::IoStatus)` and reserve `capacity * sizeof(mflashkv::IoStatus)` bytes. The size and alignment are both 64 bytes, which keeps adjacent results on separate cache lines.
- Copy the descriptors to a contiguous device array. A link can appear once per execution. The caller supplies distinct destination blocks for writes and orders reads with overlapping destination buffers.
- Enqueue submit, any independent work, then finish on the same HIP stream. Submit samples each device count and issues up to `depth - 1` requests per link. Finish completes the first wave and issues the rest. A zero device count leaves its link idle. A descriptor count of zero enqueues no kernel.
- A HIP Graph can replay the same pair with different requests and counts. Update the device inputs before replay. Keep descriptors, counts and write-source pages stable through finish. Retain the referenced memory and registrations, and give the execution exclusive use of each link. Check enqueue errors, synchronize the stream or wait on its dependency, then inspect the results. Consume or copy any results you need before the next replay reuses the array.

## Per-request results

| `IoStatus.code` | Meaning |
|---|---|
| `Pending` | The request has been submitted and awaits completion. |
| `Success` | The request succeeded. Read data can be consumed once the corresponding stream dependency completes. |
| `NvmeError` | The SSD returned an error. See `nvme_sct` and `nvme_sc` for the NVMe status. |
| `TransportError` | A transport failure, invalid CQE or timeout occurred, or the link was already faulted. |
| `NotCompleted` | The request was never submitted or did not complete. Examples include a wave rejected for an invalid block or insufficient queue capacity, and a later wave skipped after an earlier error. |

`results[i]` describes `items[i]` on the same link. With a valid count, entries left unsubmitted after an earlier wave fails retain `NotCompleted`. If count exceeds capacity, submit rejects the link's batch and writes results only within capacity. A link failure preserves results from earlier completed waves and from other links. Consume read data only for requests marked `Success`.

## HCU host API

### Connection and memory

1. Call `nmz::create_context` with `ContextOptions`: the HCU ordinal, the local HCA name such as `mlx5_0`, and the RoCEv2 GID index. The context owns the protection domain. Serialize its host operations. On a ConnectX-7 port in Ethernet link layer the IPv4-mapped RoCEv2 GID is index 3; index 2 is RoCEv1 and the target rejects it.
2. Import the target QID with `nmz::prepare_link`, exchange the local peer with the SSD host, then call `nmz::activate_link` after the target acknowledges the connection. Each link owns one local RC queue pair and one remote NVMe queue pair. The exported depth can be smaller than the build-time maximum.
3. Call `nmz::register_buffer` for each caller-owned device allocation or range. Set each request's address and `lkey` from `buffer.view`. The context tracks the MR for cleanup. Only payload pages require NIC registration. Batch descriptors, counts and results may use any device-accessible memory.

`ContextOptions::timeout_ns` bounds each wave, measured from the moment its NVMe commands are published; for the first wave that includes the interval between submit and finish.

### Execution and completion

```cpp
int read_nmz(const mflashkv::IoBatch* batches, uint32_t n, hipStream_t stream) {
    int rc = mflashkv::nmz::submit_batches(batches, n, stream, mflashkv::Operation::Read);
    if (rc) return rc;
    return mflashkv::nmz::finish_batches(batches, n, stream);
}
```

Pair the two kernels in stream order, or use an event or graph edge across HIP streams. One 64-lane wavefront drives each link. The optional final argument of `nmz::finish_batches` selects `nmz::ReadPolicy`.

| Read policy | Completion behavior |
|---|---|
| `Fused` (default) | Posts CQ and payload reads in one NIC submission. Polling can reread pending pages and any pages between them. |
| `Pipelined` | Reads the CQ first, then fetches pages for successful NVMe commands in windows. Reports `Success` after the page DMA completes. |

The policy is selected at enqueue or capture time and applies to all waves on all links in that call. Writes read only the NVMe CQ during completion.

With `Fused`, a destination can be modified before its final NVMe CQE arrives. Read the results after the finish dependency.

### Cleanup and diagnostics

A NIC error, invalid CQE or timeout during completion sets `link.device->state.fault` and stops further I/O on that link. After synchronization, the device descriptor also contains cumulative `LinkStatistics`. Check `fault` when assessing the whole link's health. A CQ head acknowledgement can fail after individual request results have already been recorded.

A host launch returning 0 means the kernel was enqueued. Check HIP synchronization for execution errors. If graph capture fails, end capture and discard the graph. If an ordinary enqueue fails partway through execution, an asynchronous HIP error occurs or the link faults, stop using the link. Keep all referenced memory alive and call `close_context` to isolate the queue pair and release resources.

After outstanding work completes and the associated graphs have been retired, the caller can release descriptors and metadata, deregister payload memory with `unregister_buffer`, free its allocations, then close the links and context. An absolute address gives the library no way to track future graph references. Partial initialization can leave cleanup records, so use the corresponding close function even after a setup failure. `close_context` isolates queue pairs and synchronizes the HCU before releasing resources. If deregistration or close fails, retain the affected memory and retry. A return value of `-EOWNERDEAD` requires exiting and restarting the process. A successful `close_context` invalidates all of its link and buffer handles. Release the remote SSD separately with the target's STOP operation.

`LinkStatistics` in device memory and the `stderr` diagnostics in `create_context` and `map_gpu` provide runtime observability. [HCU examples](README.md#hcu-examples)
