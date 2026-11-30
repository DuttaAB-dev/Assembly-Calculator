# ==============================================================================
# Assembly-Calculator - Makefile
#
# Builds a standalone, statically linked executable with zero external libraries,
# powered by the assembly-ui framework (../assembly-ui).
# Supports: x86_64, aarch64 (ARMv8)
# Toolchain: GNU Assembler (as) and GNU Linker (ld).
# ==============================================================================

VERSION ?= 1.4.0

HOST_ARCH := $(shell uname -m)
ifeq ($(HOST_ARCH),arm64)
  HOST_ARCH := aarch64
endif

ARCH ?= $(HOST_ARCH)
ifeq ($(ARCH),arm64)
  ARCH := aarch64
endif

PKG_NAME := assembly-calculator-v$(VERSION)-linux-$(ARCH)

UI_DIR ?= ../assembly-ui
UI_LIB := $(UI_DIR)/build/$(ARCH)/libassembly-ui.a
BUILD_DIR := build/$(ARCH)

ifeq ($(ARCH),aarch64)
  SRC_UI   := arch/aarch64/calc_ui.s
  SRC_CORE := arch/aarch64/calc_core.s
  UI_INC   := $(UI_DIR)/src/aarch64/ui_defs.inc
  ifneq ($(HOST_ARCH),aarch64)
    ifeq ($(origin AS),default)
      AS := aarch64-linux-gnu-as
    endif
    ifeq ($(origin LD),default)
      LD := aarch64-linux-gnu-ld
    endif
    ifeq ($(origin AR),default)
      AR := aarch64-linux-gnu-ar
    endif
    STRIP ?= aarch64-linux-gnu-strip
    TARGET := calculator-aarch64
  else
    TARGET := calculator
  endif
  DIST_BIN := assembly-calculator-aarch64
else
  SRC_UI   := calc_ui.s
  SRC_CORE := calc_core.s
  UI_INC   := $(UI_DIR)/src/ui_defs.inc
  TARGET   := calculator
  DIST_BIN := assembly-calculator
endif

AS    ?= as
LD    ?= ld
AR    ?= ar
STRIP ?= strip

OBJ_UI   := $(BUILD_DIR)/calc_ui.o
OBJ_CORE := $(BUILD_DIR)/calc_core.o

# Default build target: builds assembly-ui library, compiles app, links, strips
all: $(TARGET)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(UI_LIB): FORCE
	$(MAKE) -C $(UI_DIR) ARCH=$(ARCH) AS=$(AS) LD=$(LD) AR=$(AR) STRIP=$(STRIP) lib

# Application UI & Event Layer (powered by assembly-ui)
$(OBJ_UI): $(SRC_UI) $(UI_INC) | $(BUILD_DIR)
	$(AS) -I $(UI_DIR) $< -o $@

# Core Arithmetic, FPU / Math, and Base Conversion Engine
$(OBJ_CORE): $(SRC_CORE) | $(BUILD_DIR)
	$(AS) $< -o $@

# Statically link object files + assembly-ui library and strip metadata
$(TARGET): $(UI_LIB) $(OBJ_UI) $(OBJ_CORE)
	$(LD) $(OBJ_UI) $(OBJ_CORE) $(UI_LIB) -o $@
	$(STRIP) -s -R .comment -R .note $@

# Package standalone binary and release assets for current ARCH
release: $(TARGET)
	mkdir -p dist/tmp-$(ARCH)
	cp $(TARGET) dist/$(DIST_BIN)
	cp $(TARGET) dist/tmp-$(ARCH)/assembly-calculator
	tar -czvf dist/$(PKG_NAME).tar.gz -C dist/tmp-$(ARCH) assembly-calculator
	rm -rf dist/tmp-$(ARCH)
	cd dist && sha256sum $(PKG_NAME).tar.gz $(DIST_BIN) > SHA256SUMS.txt
	@echo "======================================================================"
	@echo "Release bundle created successfully in dist/:"
	@ls -lh dist/
	@echo "======================================================================"

# Build & package release assets for both x86_64 and aarch64
release-all:
	rm -rf dist
	$(MAKE) ARCH=x86_64 release
	$(MAKE) ARCH=aarch64 release
	cd dist && sha256sum assembly-calculator assembly-calculator-aarch64 assembly-calculator-v$(VERSION)-linux-x86_64.tar.gz assembly-calculator-v$(VERSION)-linux-aarch64.tar.gz > SHA256SUMS.txt

# Test headless rendering (generates sample frame dumps in Netpbm PPM format)
dump: $(TARGET)
	./$(TARGET) --dump preview_basic.ppm 0
	./$(TARGET) --dump preview_adv.ppm 1
	./$(TARGET) --dump preview_prog.ppm 2
	./$(TARGET) --dump preview_menu.ppm 0 m
	./$(TARGET) --dump preview_hist.ppm 0 h

# Remove build artifacts and temporary previews
clean:
	rm -rf build *.o calculator calculator-aarch64 preview_*.ppm preview_*.png dist

FORCE:

.PHONY: all dump clean release release-all FORCE
