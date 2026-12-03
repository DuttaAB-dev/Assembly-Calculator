# ==============================================================================
# Assembly-Calculator - Makefile
#
# Builds a standalone, statically linked executable with zero external libraries,
# powered by the assembly-ui framework (../assembly-ui).
# Supports: x86_64, aarch64 (ARMv8)
# Toolchain: GNU Assembler (as) and GNU Linker (ld).
# ==============================================================================

VERSION ?= 1.4.1

HOST_ARCH := $(shell uname -m)
ARCH ?= $(HOST_ARCH)
ifeq ($(ARCH),arm64)
  ARCH := aarch64
endif

OS ?= linux

PKG_NAME := assembly-calculator-v$(VERSION)-$(OS)-$(ARCH)

UI_DIR ?= ../assembly-ui
UI_LIB := $(UI_DIR)/build/$(ARCH)/$(OS)/libassembly-ui.a
BUILD_DIR := build/$(ARCH)

ifeq ($(ARCH),aarch64)
  SRC_UI   := arch/aarch64/calc_ui.s
  SRC_CORE := arch/aarch64/calc_core.s
  UI_INC   := $(UI_DIR)/src/include/ui_defs.inc $(UI_DIR)/src/aarch64/$(OS)/linux_defs.inc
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
  UI_INC   := $(UI_DIR)/src/include/ui_defs.inc $(UI_DIR)/src/x86_64/$(OS)/linux_defs.inc
  TARGET   := calculator
  DIST_BIN := assembly-calculator
endif

AS    ?= as
LD    ?= ld
AR    ?= ar
STRIP ?= strip

APPIMAGETOOL ?= appimagetool
APPIMAGE_RUNTIME_DIR ?=
APPIMAGE_RUNTIME ?= $(if $(APPIMAGE_RUNTIME_DIR),$(APPIMAGE_RUNTIME_DIR)/runtime-$(ARCH),)
APPIMAGE_RUNTIME_FLAG := $(if $(APPIMAGE_RUNTIME),--runtime-file $(APPIMAGE_RUNTIME),)

OBJ_UI   := $(BUILD_DIR)/calc_ui.o
OBJ_CORE := $(BUILD_DIR)/calc_core.o

# Default build target: builds assembly-ui library, compiles app, links, strips
all: $(TARGET)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(UI_LIB): FORCE
	$(MAKE) -C $(UI_DIR) ARCH=$(ARCH) OS=$(OS) AS=$(AS) LD=$(LD) AR=$(AR) STRIP=$(STRIP) lib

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
	cd dist && find . -maxdepth 1 -type f ! -name 'SHA256SUMS.txt' -printf '%P\n' | sort | xargs sha256sum > SHA256SUMS.txt
	@echo "======================================================================"
	@echo "Release bundle created successfully in dist/:"
	@ls -lh dist/
	@echo "======================================================================"

# Build & package release assets for both x86_64 and aarch64
release-all:
	rm -rf dist
	$(MAKE) ARCH=x86_64 release
	$(MAKE) ARCH=aarch64 release

# Package AppImage for current ARCH
appimage: $(TARGET)
	mkdir -p dist/AppDir-$(ARCH)/usr/bin \
		dist/AppDir-$(ARCH)/usr/share/applications \
		dist/AppDir-$(ARCH)/usr/share/icons/hicolor/256x256/apps \
		dist/AppDir-$(ARCH)/usr/share/icons/hicolor/scalable/apps
	cp $(TARGET) dist/AppDir-$(ARCH)/usr/bin/assembly-calculator
	chmod 0755 dist/AppDir-$(ARCH)/usr/bin/assembly-calculator
	ln -snf usr/bin/assembly-calculator dist/AppDir-$(ARCH)/AppRun
	cp assets/assembly-calculator.desktop dist/AppDir-$(ARCH)/assembly-calculator.desktop
	cp assets/assembly-calculator.desktop dist/AppDir-$(ARCH)/usr/share/applications/assembly-calculator.desktop
	cp assets/assembly-calculator.png dist/AppDir-$(ARCH)/assembly-calculator.png
	cp assets/assembly-calculator.png dist/AppDir-$(ARCH)/usr/share/icons/hicolor/256x256/apps/assembly-calculator.png
	cp assets/assembly-calculator.svg dist/AppDir-$(ARCH)/assembly-calculator.svg
	cp assets/assembly-calculator.svg dist/AppDir-$(ARCH)/usr/share/icons/hicolor/scalable/apps/assembly-calculator.svg
	ln -snf assembly-calculator.png dist/AppDir-$(ARCH)/.DirIcon
	ARCH=$(ARCH) $(APPIMAGETOOL) --no-appstream $(APPIMAGE_RUNTIME_FLAG) dist/AppDir-$(ARCH) dist/$(PKG_NAME).AppImage
	chmod 0755 dist/$(PKG_NAME).AppImage
	rm -rf dist/AppDir-$(ARCH)
	cd dist && find . -maxdepth 1 -type f ! -name 'SHA256SUMS.txt' -printf '%P\n' | sort | xargs sha256sum > SHA256SUMS.txt
	@echo "======================================================================"
	@echo "AppImage created successfully in dist/:"
	@ls -lh dist/$(PKG_NAME).AppImage
	@echo "======================================================================"

# Package AppImages for both x86_64 and aarch64
appimage-all:
	$(MAKE) ARCH=x86_64 appimage
	$(MAKE) ARCH=aarch64 appimage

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

.PHONY: all dump clean release release-all appimage appimage-all FORCE
