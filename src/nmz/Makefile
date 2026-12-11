ROOT := ../..
# DTK install prefix: hipcc, the HIP headers and libamdhip64 all live under it.
HIP_PATH ?= /opt/dtk
HIPCC ?= $(HIP_PATH)/bin/hipcc
ARCH ?= gfx938
GPU_ISA := $(firstword $(subst :, ,$(ARCH)))
ifeq ($(filter gfx938 gfx946,$(GPU_ISA)),)
$(error Unsupported NMZ architecture $(ARCH); expected gfx938 or gfx946)
endif
# Largest queue depth a link may use (storage sizing); each link runs at the
# depth its endpoint reports (256, 512, 1024 or 2048, at most DEPTH).
DEPTH ?= 2048
empty :=
space := $(empty) $(empty)
BUILD ?= $(ROOT)/build/nmz/$(subst $(space),+,$(strip $(ARCH)))/d$(DEPTH)
# Honor caller overrides while using g++ for the default host C++ compiler.
ifeq ($(origin CXX),default)
CXX := g++
endif
CXXFLAGS += -std=c++17 -O2 -Wall -Wextra -fPIC -MMD -MP
# Only the requested architecture: hipcc otherwise emits gfx906/gfx926/gfx928 fat
# binaries, which both obscure errors and are not the target ISA.
HIPFLAGS := -std=c++17 -O2 --offload-arch=$(ARCH) -Wall -Wextra -fPIC -DHIP_ENABLE_WARP_SYNC_BUILTINS
override CPPFLAGS += -I$(ROOT)/include -I$(HIP_PATH)/include -D__HIP_PLATFORM_AMD__ -DMFLASHKV_IO_DEPTH=$(DEPTH)
HOST_LIBS := -libverbs -lmlx5 -L$(HIP_PATH)/lib -lamdhip64 -Wl,-rpath,$(HIP_PATH)/lib
OBJECTS := $(addprefix $(BUILD)/,host.o batch_kernels.o)

EXAMPLES := $(addprefix $(BUILD)/,read write)

.PHONY: all
all: $(BUILD)/libmflashkv_nmz.a $(EXAMPLES)
$(BUILD):
	mkdir -p $@

# host.cc is plain host C++: compile it with g++ so a HIP-only header cannot
# hide a host-side mistake, and so the file stays reviewable as ordinary code.
$(BUILD)/%.o: %.cc Makefile | $(BUILD)
	@$(CXX) $(CPPFLAGS) $(CXXFLAGS) -DMFLASHKV_GPU_ISA='"$(GPU_ISA)"' -c $< -o $@
$(BUILD)/%.o: %.hip Makefile | $(BUILD)
	@$(HIPCC) $(CPPFLAGS) $(HIPFLAGS) -MMD -MP -c $< -o $@
$(BUILD)/%.o: $(ROOT)/examples/nmz/%.cc Makefile | $(BUILD)
	@$(HIPCC) $(CPPFLAGS) $(HIPFLAGS) -MMD -MP -c $< -o $@
$(BUILD)/libmflashkv_nmz.a: $(OBJECTS)
	$(RM) $@
	$(AR) rcs $@ $^

$(EXAMPLES): $(BUILD)/%: $(BUILD)/%.o $(BUILD)/libmflashkv_nmz.a
	@$(HIPCC) $(HIPFLAGS) $(LDFLAGS) $^ $(HOST_LIBS) $(LDLIBS) -o $@

-include $(wildcard $(BUILD)/*.d)
