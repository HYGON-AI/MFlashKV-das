.DEFAULT_GOAL := help
.PHONY: help nmz all examples target target-hbm clean

help:
	@echo "make nmz                       Build the NMZ library and read/write examples for gfx938"
	@echo "make nmz ARCH=gfx946           Build the same initiator for gfx946"
	@echo "make target TRANSPORT=verbs    Build the SSD target for NMZ (unchanged from CUDA)"
	@echo "make target-hbm                Build the HBM target and owner"

nmz:
	$(MAKE) -C src/nmz $(if $(BUILD),BUILD="$(abspath $(BUILD))")

all examples:
	@echo "Choose a backend with 'make nmz'." >&2
	@exit 2

target:
	$(MAKE) -C target
target-hbm:
	$(MAKE) -C target hbm
clean:
	rm -rf build
