// Copyright (c) 2026 MiniMax-AI
// Copyright (c) 2026 Hygon Information Technology Co., Ltd.
// SPDX-License-Identifier: MIT

#pragma once
#include "link.cuh"

namespace mflashkv::nmz::detail {
__device__ inline bool ready(const uint32_t* seen, const IoStatus* results, uint32_t i) {
    return (seen[i / 32] & (1u << (i % 32))) && results[i].code == IoCode::Pending;
}
} // namespace mflashkv::nmz::detail
