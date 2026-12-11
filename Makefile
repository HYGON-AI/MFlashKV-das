.DEFAULT_GOAL := help
.PHONY: help nmz lib all examples target target-hbm clean

help:
	@echo "make lib                       Build libmflashkv.so for gfx938 and gfx946"
	@echo "make lib ARCHS=gfx938          Build libmflashkv.so for NMZ only"
	@echo "make lib ARCHS=gfx946          Build libmflashkv.so for Shaobo only"
	@echo "make nmz                       Build the NMZ library and read/write examples for gfx938"
	@echo "make nmz ARCH=gfx946           Build the static library and examples for Shaobo"
	@echo "make target TRANSPORT=verbs    Build the SSD target for NMZ (unchanged from CUDA)"
	@echo "make target-hbm                Build the HBM target and owner"

nmz:
	$(MAKE) -C src/hcu all $(if $(BUILD),BUILD="$(abspath $(BUILD))")

lib:
	$(MAKE) -C src/hcu lib $(if $(BUILD),BUILD="$(abspath $(BUILD))")

all examples:
	@echo "Use 'make lib' for the shared library or 'make nmz' for the static library and examples." >&2
	@exit 2

target:
	$(MAKE) -C target
target-hbm:
	$(MAKE) -C target hbm
clean:
	rm -rf build
