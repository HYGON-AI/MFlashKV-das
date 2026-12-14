// Copyright (c) 2026 MiniMax-AI
// Copyright (c) 2026 Hygon Information Technology Co., Ltd.
// SPDX-License-Identifier: MIT

#pragma once
#include "../hcu/ready.cuh"

namespace mflashkv::nmz::detail {
__device__ inline uint32_t find_ready_state(const Lanes&, const uint32_t* seen, const IoStatus* results,
                                           uint32_t begin, uint32_t end, bool wanted) {
    while (begin < end && ready(seen, results, begin) != wanted)
        ++begin;
    return begin;
}
} // namespace mflashkv::nmz::detail
