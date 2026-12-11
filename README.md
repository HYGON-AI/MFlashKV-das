# MFlashKV

[![License: MIT](https://img.shields.io/badge/License-MIT-007EC6.svg)](LICENSE)
[![Paper: PDF](https://img.shields.io/badge/Paper-PDF-B45309.svg)](docs/MFlashKV-MiniMax.pdf)
[![C++17](https://img.shields.io/badge/C%2B%2B-17-00599C.svg?logo=cplusplus&logoColor=white)](Makefile)
[![HCU: gfx938 and gfx946](https://img.shields.io/badge/HCU-gfx938%20%7C%20gfx946-1F6FEB.svg)](#build)
[![RoCEv2: mlx5](https://img.shields.io/badge/RoCEv2-mlx5-EE4C2C.svg)](#build)
[![NVMe: 4 KiB](https://img.shields.io/badge/NVMe-4_KiB-6F42C1.svg)](API_IOLINK.md)

[Read the paper (PDF)](docs/MFlashKV-MiniMax.pdf)

MFlashKV lets accelerator kernels read and write 4 KiB blocks on an NVMe SSD. Each IoLink owns one NVMe I/O queue pair. Applications group requests by link and enqueue two stages on a native stream. The accelerator issues the first wave during submit and drains the batch during finish. The Linux target owns the controller and exports its queues, data slots and doorbells.

The HCU initiator supports **NMZ (gfx938)** and **Shaobo (gfx946)**. An HCU wavefront builds mlx5 WQEs in device memory, rings the NIC doorbell through the mapped UAR page and polls the completion queue itself.

| Initiator | Data path | Public headers |
|---|---|---|
| [Hygon HCU, wave64](#hcu-examples) | A 64-lane wavefront drives a RoCEv2 RC queue pair with hand-written mlx5 verbs and blueflame doorbells. | [Batch descriptors](include/mflashkv/batch.hpp), [HCU API](include/mflashkv/hcu.hpp) |

The application owns payload memory and chooses the link for each request. The backend accepts the descriptor array from `mflashkv`, a device-side request count and the per-request status layout. `mflashkv::hcu` supplies connection setup and kernel launch on a HIP stream. [API and ownership](API_IOLINK.md) · [Transport design](DESIGN.md)

## Upstream Attribution

| Field | Value |
|---|---|
| Upstream repository | https://github.com/MiniMax-AI/MFlashKV.git |
| Upstream branch | `main` |
| Upstream commit | `d9abc9d4d152347b2ddcc4bfca6352596f69c326` |
| Upstream license | [MIT](LICENSE) |

Modified by Hygon Information Technology Co., Ltd.

[Hygon contribution and upstream attribution details](NOTICE)

## SSD access while the target module is active

The `mflashkv_target.ko` kernel module runs on the SSD host. It takes exclusive control of the selected NVMe controller, creates I/O queues for the initiator and exposes its control interface at `/dev/mflashkv_target`. Before takeover, unmount filesystems, disable swap on the controller and stop I/O to all its namespaces. Once the native `nvme` driver is unbound, Linux loses block-device access to those namespaces and their filesystems.

**Taking over the controller preserves the data on the SSD.** Module startup and shutdown reinitialize the controller and its in-memory queues without formatting or erasing the media. After a read-only session, stop the target, unload the module and rebind the native driver. Linux can then rediscover the original partitions and mount any previously intact filesystems.

**A write overwrites the selected block.** The `write` example bypasses the filesystem and counts 4 KiB blocks from the start of namespace 1. A block can hold file contents, a partition table or filesystem metadata. Overwriting metadata can make the entire filesystem unmountable. Rebinding the driver cannot undo a write. Run the write example on a dedicated offline SSD whose contents you can overwrite. [Target configuration](target/README.md)

## Build

Run one command for the desired Linux shared library. The default queue depth limit is 2048.

| Device support | Command | Output |
|---|---|---|
| NMZ and Shaobo | `make -j lib` | `build/hcu/gfx938+gfx946/d2048/libmflashkv.so` |
| NMZ only | `make -j lib ARCHS=gfx938` | `build/hcu/gfx938/d2048/libmflashkv.so` |
| Shaobo only | `make -j lib ARCHS=gfx946` | `build/hcu/gfx946/d2048/libmflashkv.so` |

`make lib ARCHS="gfx938 gfx946"` explicitly selects both architectures. HIP loads the embedded code object for the active device. C++ callers include `<mflashkv/hcu.hpp>`, add the selected output directory to the linker and runtime library paths, and link with `-lmflashkv`. The original `<mflashkv/nmz.hpp>` header and `mflashkv::nmz` symbols remain available.

| Component | Requirements | Command |
|---|---|---|
| HCU initiator | Linux x86-64, gfx938 or gfx946 wave64 HCU, RoCEv2 NIC on `mlx5_ib` with `max_sge` >= 30, PCIe peer memory for HCU memory registration, DTK with `hipcc` support for the selected ISAs (gfx938 requires DTK 25.10 or newer), C++17, libibverbs and libmlx5 development files | `make lib` |
| SSD target | Kernel build tree matching the running kernel, OFED for verbs | `make target TRANSPORT=verbs` |
| HBM target | Verbs target requirements plus the CUDA Toolkit on the SSD host | `make target-hbm` |

`DEPTH` selects the maximum queue depth (256, 512, 1024 or 2048) and becomes `MFLASHKV_IO_DEPTH`. Build callers with the same value. For the original static library and examples, use `make nmz`. That target defaults to gfx938 and accepts `ARCH=gfx946` for Shaobo.

The gfx946 port has been exercised on hardware with device-memory fixtures for the queue rings and completions. Peer-memory registration, UAR doorbells and end-to-end SSD transfers still require validation on a gfx946 host with a compatible mlx5 port and a connected target.

`host.cc` is compiled by the host C++ compiler rather than `hipcc`, so a HIP-only header cannot hide a host-side mistake.

## Examples

Run commands from the repository root. Each example uses controller index 0, queue ID 1, and a zero-based 4 KiB block number in namespace 1. Before loading the target, confirm that `getconf PAGESIZE` reports 4096 on the SSD host, verify `SSD_BDF` and `SSD_SERIAL`, then unbind the offline controller from its native driver and prevent automatic rebinding. Run `target_ctl` with `CAP_SYS_RAWIO` and access to `/dev/mflashkv_target`. Use a fresh, private directory for endpoint files, which contain access keys. [Target configuration](target/README.md)

### HCU examples

The [read](examples/nmz/read.cc) and [write](examples/nmz/write.cc) examples each capture a HIP Graph against a remote verbs target. Both commands take `RUN_DIRECTORY GPU HCA GID_INDEX BLOCK_ID`; [common.hpp](examples/nmz/common.hpp) holds the shared setup.

1. On the initiator, select the HCU architecture and build the examples. `libmflashkv_nmz.a`, `read` and `write` appear in `build/nmz/$ARCH/d256/`.

   ```sh
   ARCH=gfx946  # use gfx938 on a gfx938 host
   make -j nmz ARCH="$ARCH" DEPTH=256
   ```

2. On the SSD host, load the DRAM-backed target with its local HCA and RoCEv2 GID index and export the endpoint. A ConnectX-7 port in Ethernet link layer exposes the IPv4-mapped RoCEv2 GID at index 3; index 2 is RoCEv1 and the target rejects it. Copy the endpoint to `$RUN_DIRECTORY/target.bin` on the initiator. For an HBM-backed target, follow the [HBM setup](target/README.md#verbs-target-with-hbm).

   ```sh
   make target TRANSPORT=verbs
   sudo insmod target/mflashkv_target.ko bdfs="$SSD_BDF" serials="$SSD_SERIAL" \
       hca="$TARGET_HCA" gid_index="$TARGET_GID_INDEX" queue_count=1 queue_depth=256
   target/target_ctl prepare 0 1 "$RUN_DIRECTORY/target.bin"
   ```

3. On the initiator, use its local GPU ordinal, HCA name such as `mlx5_0` and GID index. A read saves the block to `$RUN_DIRECTORY/block.bin`. A write fills the page with a deterministic pattern, submits it, and saves the same bytes to `$RUN_DIRECTORY/wrote.bin` for comparison.

   ```sh
   build/nmz/"$ARCH"/d256/read "$RUN_DIRECTORY" "$GPU" "$HCA" "$GID_INDEX" "$BLOCK"
   ```

   ```sh
   build/nmz/"$ARCH"/d256/write "$RUN_DIRECTORY" "$GPU" "$HCA" "$GID_INDEX" "$BLOCK"
   ```

4. The program creates `$RUN_DIRECTORY/peer.bin` and waits. Copy the file to the SSD host's run directory, connect the target there, then press Enter on the initiator. The program exits after the transfer completes.

   ```sh
   target/target_ctl connect 0 1 "$RUN_DIRECTORY/peer.bin"
   ```

Pair the HCU with the NIC port on the same PCIe switch or at least the same root complex. On the verified machine HCU 0 pairs with `mlx5_0` (`12.12.12.27`, 200 Gb/s, RoCEv2 GID index 3, IOMMU off).

### Restore the SSD

After the initiator exits, run `target/target_ctl stop 0` on the SSD host. Once STOP succeeds, wait for any HBM owner to exit, unload `mflashkv_target`, rebind the native NVMe driver and verify the device identity. If STOP fails, keep the module and its active memory in place, resolve the error and retry.

## Scope

The host runtime, HIP launchers and mlx5 queue protocol live in [src/hcu](src/hcu). The Pipelined read path uses the original sequential ready-page scan on [NMZ](src/nmz/ready_scan.cuh) and a wave64 ballot scan on [Shaobo](src/shaobo/ready_scan.cuh). Each device pass compiles its own implementation. The NVMe wire formats and target ABI are shared with upstream. See [ABI](#abi).

## ABI

Cross-machine and device/host shared layouts must stay byte-identical. Changing any of them makes the two ends disagree silently.

| File | Why it is fixed |
|---|---|
| [include/mflashkv/target_uapi.h](include/mflashkv/target_uapi.h) | Wire protocol with the SSD-side `.ko`: `MFLASHKV_ABI`, `MFLASHKV_DEPTH`, `data_dma[]`. Changing it requires rebuilding and reloading the module on both machines. |
| [include/mflashkv/urma_uapi.h](include/mflashkv/urma_uapi.h) | URMA endpoint wire format. `target/target_ctl.c` includes it unconditionally, so the SSD target does not build without it even when `TRANSPORT=verbs`. |
| [include/mflashkv/batch.hpp](include/mflashkv/batch.hpp) | Device/host shared layout of `IoRequest` and `IoStatus`, including their `static_assert`s. |
| [include/mflashkv/nvme.hpp](include/mflashkv/nvme.hpp) | NVMe 64-byte command and 16-byte completion wire formats. The portability macro may take a HIP branch; the layout may not move. |
| [target/](target) | Kernel module running on the other machine. Untouched by this port, except for one link in its README. |
