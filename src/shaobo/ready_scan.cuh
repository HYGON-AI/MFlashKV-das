// Copyright (c) 2026 Hygon Information Technology Co., Ltd.
// SPDX-License-Identifier: MIT

#pragma once
#include "../hcu/ready.cuh"

namespace mflashkv::nmz::detail {
// All lanes need the same run boundary before cooperatively building one WQE.
__device__ inline uint32_t find_ready_state(const Lanes& L, const uint32_t* seen, const IoStatus* results,
                                           uint32_t begin, uint32_t end, bool wanted) {
    for (; begin < end; begin += L.size) {
        const uint32_t i = begin + L.rank;
        const uint64_t hits = __ballot(i < end && ready(seen, results, i) == wanted);
        if (hits)
            return begin + uint32_t(__ffsll(static_cast<unsigned long long>(hits)) - 1);
    }
    return end;
}
} // namespace mflashkv::nmz::detail
