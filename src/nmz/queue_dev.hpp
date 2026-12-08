#pragma once
#include "mflashkv/nmz_link.hpp"

namespace mflashkv::nmz::detail {
// Local scatter/gather entries per WQE. The NIC reports max_sge = 30 on this
// platform and the QP is created with exactly this many; one WQE costs
// 2 + kReadSge segments, rounded up to whole 64 B WQE building blocks.
inline constexpr uint32_t kReadSge = 30;
// RNIC SQ/CQ entries per link, sized for the deepest queue this build accepts:
// a full batch's issue chain and first finish chain are reserved together
// (its scatter payload or return SGE WQEs, two SQ Writes, the ordering Read,
// the doorbell and two CQ Reads), beside the previous batch's CQ head update.
inline constexpr uint32_t kRnicRing = kQueueDepth < 128 ? 128 : kQueueDepth;
static_assert((kMaxWaveRequests / kReadSge + 1) * ((2 + kReadSge + 3) / 4) + 2 + 2 + 2 + 1 <= kRnicRing,
              "one wave's WQEs must fit the RNIC send queue");

// One mlx5 CQ as the device drives it. cqe_ci is a free-running consumer index
// kept here (not in the NIC DBREC, which stores only its low 24 bits).
struct NicCq {
    uint8_t* cqe_daddr = nullptr; // device-visible CQ ring
    uint32_t cqe_num = 0;
    uint32_t cqe_mask = 0;
    uint32_t cqe_size = 0; // bytes per CQE, always 64 here
    uint32_t cqe_ci = 0;
    uint32_t* dbrec = nullptr; // device-visible CQ doorbell record
};

// The mlx5 SQ a device warp posts into. Replaces doca_gpu_dev_verbs_qp: every
// field is a pointer the device dereferences directly, obtained on the host
// from mlx5dv_init_obj and mapped into device memory by map_gpu().
struct NicQueue {
    uint8_t* sq_wqe_daddr = nullptr; // device-visible SQ ring
    uint32_t sq_wqe_num = 0;
    uint32_t sq_wqe_mask = 0;
    uint32_t sq_num = 0;
    uint32_t sq_num_shift8 = 0; // qpn << 8, the constant half of qpn_ds
    uint32_t* sq_dbrec = nullptr; // device-visible SQ doorbell record
    uint64_t* sq_db = nullptr;    // device-visible UAR (blueflame) page
    NicCq cq_sq{};
};

// Private destination for the ordering Read. Its value is never inspected;
// the NIC fences the following NVMe doorbell on completion of this Read.
struct alignas(4096) RdmaQueue {
    NicQueue nic{};
    uint64_t ordering_scratch = 0;
    uint32_t lkey = 0;
};
} // namespace mflashkv::nmz::detail
