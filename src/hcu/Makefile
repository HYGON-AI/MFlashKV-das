# Copyright (c) 2026 MiniMax-AI
# Copyright (c) 2026 Hygon Information Technology Co., Ltd.
# SPDX-License-Identifier: MIT

ROOT := ../..
# DTK install prefix: hipcc, the HIP headers and libamdhip64 all live under it.
HIP_PATH ?= /opt/dtk
HIPCC ?= $(HIP_PATH)/bin/hipcc
ARCH ?= $(if $(filter lib,$(MAKECMDGOALS)),gfx938 gfx946,gfx938)
ARCHS ?= $(ARCH)
TARGET_IDS := $(sort $(ARCHS))
GPU_ISAS := $(sort $(foreach target,$(TARGET_IDS),$(firstword $(subst :, ,$(target)))))
ifeq ($(strip $(TARGET_IDS)),)
$(error ARCHS must contain gfx938 or gfx946)
endif
ifneq ($(filter-out gfx938 gfx946,$(GPU_ISAS)),)
$(error Unsupported architecture in $(ARCHS); expected gfx938 or gfx946)
endif
# Largest queue depth a link may use (storage sizing); each link runs at the
# depth its endpoint reports (256, 512, 1024 or 2048, at most DEPTH).
DEPTH ?= 2048
empty :=
space := $(empty) $(empty)
comma := ,
CONFIG := $(subst :,_,$(subst $(space),+,$(TARGET_IDS)))/d$(DEPTH)
LEGACY_FLAT_BUILD := $(BUILD)
BUILD ?= $(ROOT)/build/$(if $(filter lib,$(MAKECMDGOALS)),hcu,nmz)
OUT := $(BUILD)/$(CONFIG)
# Honor caller overrides while using g++ for the default host C++ compiler.
ifeq ($(origin CXX),default)
CXX := g++
endif
CXXFLAGS += -std=c++17 -O2 -Wall -Wextra -fPIC -MMD -MP
# Pass each target explicitly so hipcc embeds precisely the selected code objects.
HIPFLAGS := -std=c++17 -O2 $(addprefix --offload-arch=,$(TARGET_IDS)) -Wall -Wextra -fPIC -DHIP_ENABLE_WARP_SYNC_BUILTINS
override CPPFLAGS += -I$(ROOT)/include -I$(HIP_PATH)/include -D__HIP_PLATFORM_AMD__ -DMFLASHKV_IO_DEPTH=$(DEPTH)
HOST_LIBS := -libverbs -lmlx5 -L$(HIP_PATH)/lib -lamdhip64 -Wl,-rpath,$(HIP_PATH)/lib
OBJECTS := $(addprefix $(OUT)/,host.o batch_kernels.o)
SCAN_gfx938 := ../nmz/ready_scan.cuh
SCAN_gfx946 := ../shaobo/ready_scan.cuh

EXAMPLES := $(addprefix $(OUT)/,read write)

.PHONY: all lib
all: $(OUT)/libmflashkv_nmz.a $(EXAMPLES)
ifneq ($(strip $(LEGACY_FLAT_BUILD)),)
	@set -e; cd "$(BUILD)"; \
	for file in libmflashkv_nmz.a read write; do \
		ln -sfT ".nmz-current/$$file" "$$file"; \
	done; \
	ln -s "$(CONFIG)" ".nmz-current.$$$$"; \
	mv -Tf ".nmz-current.$$$$" ".nmz-current"
endif
lib: $(OUT)/libmflashkv.so
$(OUT):
	mkdir -p $@

# host.cc is plain host C++: compile it with g++ so a HIP-only header cannot
# hide a host-side mistake, and so the file stays reviewable as ordinary code.
$(OUT)/%.o: %.cc Makefile | $(OUT)
	@$(CXX) $(CPPFLAGS) $(CXXFLAGS) -DMFLASHKV_GPU_ISAS='$(subst $(space),$(comma),$(foreach isa,$(GPU_ISAS),"$(isa)"))' -c $< -o $@
$(OUT)/%.o: %.hip Makefile | $(OUT)
	@$(HIPCC) $(CPPFLAGS) $(HIPFLAGS) -MMD -MP -c $< -o $@
# Some hipcc versions emit dependencies for only the last device pass.
$(OUT)/batch_kernels.o: $(foreach isa,$(GPU_ISAS),$(SCAN_$(isa)))
$(OUT)/%.o: $(ROOT)/examples/nmz/%.cc Makefile | $(OUT)
	@$(HIPCC) $(CPPFLAGS) $(HIPFLAGS) -MMD -MP -c $< -o $@
$(OUT)/libmflashkv_nmz.a: $(OBJECTS)
	$(RM) $@
	$(AR) rcs $@ $^

$(OUT)/libmflashkv.so: $(OBJECTS)
	@$(HIPCC) $(HIPFLAGS) -shared $(LDFLAGS) -Wl,-soname,libmflashkv.so $^ $(HOST_LIBS) $(LDLIBS) -o $@

$(EXAMPLES): $(OUT)/%: $(OUT)/%.o $(OUT)/libmflashkv_nmz.a
	@$(HIPCC) $(HIPFLAGS) $(LDFLAGS) $^ $(HOST_LIBS) $(LDLIBS) -o $@

-include $(wildcard $(OUT)/*.d)
