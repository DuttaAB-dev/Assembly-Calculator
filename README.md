# Assembly-Calculator (v1.5.0)

[![Release](https://img.shields.io/github/v/release/DuttaAB-dev/Assembly-Calculator?color=3584E4&label=version)](https://github.com/DuttaAB-dev/Assembly-Calculator/releases/latest)
[![Binary Size](https://img.shields.io/badge/binary%20size-87%20KB-success)](https://github.com/DuttaAB-dev/Assembly-Calculator/releases/latest)
[![Pure Assembly](https://img.shields.io/badge/language-x86__64%20%26%20ARMv8%20assembly-orange)](#)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-none%20(libc--free)-blue)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

A modern, standalone desktop calculator built **100% in pure x86_64 and ARMv8 (AArch64) Linux assembly** on top of the pure-assembly [**Assembly-UI**](https://github.com/DuttaAB-dev/Assembly-UI) framework.

It features **zero external dependencies** — no C runtime (`libc`), no GTK, no Qt, no libwayland-client, and no Xlib. It speaks native Wayland and raw X11 binary wire protocols directly over UNIX domain sockets, and renders through an in-house software 2D graphics engine with **$2\times 2$ subpixel supersampling (SSAA)**, fixed-point alpha blending, and anti-aliased typography.

---

## Releases & Pre-Built Binaries

Pre-compiled, statically linked standalone binaries (~87 KB ELF), tarballs, and desktop-integrated **AppImages** are available on the [**Releases Page**](https://github.com/DuttaAB-dev/Assembly-Calculator/releases) for both **x86_64** and **ARMv8 (aarch64)**:

### Download & Run v1.5.0 (x86_64)
```bash
# Option 1: Run the AppImage directly (includes desktop entry & icon)
wget https://github.com/DuttaAB-dev/Assembly-Calculator/releases/download/v1.5.0/assembly-calculator-v1.5.0-linux-x86_64.AppImage
chmod +x assembly-calculator-v1.5.0-linux-x86_64.AppImage
./assembly-calculator-v1.5.0-linux-x86_64.AppImage

# Option 2: Download and extract the x86_64 release archive
wget https://github.com/DuttaAB-dev/Assembly-Calculator/releases/download/v1.5.0/assembly-calculator-v1.5.0-linux-x86_64.tar.gz
tar -xzf assembly-calculator-v1.5.0-linux-x86_64.tar.gz
./assembly-calculator
```

Or download the standalone x86_64 executable directly:
```bash
wget https://github.com/DuttaAB-dev/Assembly-Calculator/releases/download/v1.5.0/assembly-calculator
chmod +x assembly-calculator
./assembly-calculator
```

### Download & Run v1.5.0 (ARMv8 / aarch64)
```bash
# Option 1: Run the AppImage directly (includes desktop entry & icon)
wget https://github.com/DuttaAB-dev/Assembly-Calculator/releases/download/v1.5.0/assembly-calculator-v1.5.0-linux-aarch64.AppImage
chmod +x assembly-calculator-v1.5.0-linux-aarch64.AppImage
./assembly-calculator-v1.5.0-linux-aarch64.AppImage

# Option 2: Download and extract the ARMv8 release archive
wget https://github.com/DuttaAB-dev/Assembly-Calculator/releases/download/v1.5.0/assembly-calculator-v1.5.0-linux-aarch64.tar.gz
tar -xzf assembly-calculator-v1.5.0-linux-aarch64.tar.gz
./assembly-calculator
```

Or download the standalone ARMv8 executable directly:
```bash
wget https://github.com/DuttaAB-dev/Assembly-Calculator/releases/download/v1.5.0/assembly-calculator-aarch64
chmod +x assembly-calculator-aarch64
./assembly-calculator-aarch64
```

---

## Key Features

- **Pure x86_64 & ARMv8 (AArch64) Linux Assembly**:
  - Zero external libraries: zero C runtime (`libc`), no `libwayland-client`, no Xlib/XCB, no OpenGL, no Cairo.
  - Powered by [**Assembly-UI**](https://github.com/DuttaAB-dev/Assembly-UI) (`../assembly-ui`) for direct Linux kernel syscalls, native Wayland + X11 windowing, edge resize cursors, 2D squircle SSAA rasterizer, and typography.
  - Native Wayland backend (`wl_compositor`, `wl_shm` via `memfd_create` + `SCM_RIGHTS`, `xdg_wm_base`/`xdg_toplevel`, `wl_seat`, `wp_cursor_shape_manager_v1`) with automatic X11 fallback (`~/.Xauthority` + `/tmp/.X11-unix/X0`) and `--x11` override.

- **Modern Libadwaita Dark Theme & Visual Design**:
  - Exact Adwaita color palette (window background `#242424`, display card `#1E1E1E`, buttons `#323232`, accent blue `#3584E4`, destructive red `#E01B24`, equals amber `#ED9A1E`).
  - Resizable Client-Side Decorations (CSD): Custom headerbar with title, hamburger menu, history clock button, close button, dynamic scaling across window sizes, and edge/corner resize cursors.
  - Physical Window Rounded Corners: `ARGB8888` corner alpha masking when floating on Wayland (square when maximized/fullscreen) and cached X11 `SHAPE` rectangles updated on resize.
  - True Subpixel Supersampling (SSAA): $2\times 2$ pixel subsampling on curved squircle boundaries with fixed-point alpha blending (0%, 25%, 50%, 75%, 100%) for ultra-smooth rounded corners against any background.
  - Modern Antialiased Typography: Native $16\times 32$ 8-bit coverage font (`font.bin`) with direct alpha blending ($2\times$, $3\times$) and $2\times 2$ box subsampling ($1\times$).

- **Fully Functional Calculation History & Journal**:
  - **Live Expression Preview & Dual Result Display**: Ongoing binary expressions evaluate live in the upper history row while typing the second operand, and completed equations display both expression and answer.
  - **Multi-Entry History Journal**: Automatically records up to 8 completed calculations across Basic, Scientific, and Programmer modes.
  - **Dedicated History Popover**: Accessible via the Clock icon (`⏱`) in the HeaderBar or by clicking the history expression directly in the Display Card, with click-to-recall and Clear All History.

- **Three Operational Modes**:
  - **Basic Mode**: 4x6 keypad grid with 16-level parentheses `( )`, `%`, `√`, `x^2`, `±`, and operator chaining.
  - **Scientific Mode**: 6x6 keypad grid with parentheses `( )`, trig functions (`sin`, `cos`, `tan` in degrees), constants (`π`, `e`), powers (`x^y`, `x^2`, `10^x`, `√`, `1/x`), `ln`, `log`, `abs`, and factorial (`x!`).
  - **Programmer Mode**: 5x6 keypad grid with 64-bit integer signed arithmetic, bitwise logic (`&`, `|`, `^`, `~`, `<<`, `>>`), hexadecimal entry (`A`–`F`), and a live synchronized 4-base inspector displaying **HEX**, **DEC**, **OCT**, and **BIN**.

- **Command-Line Interface**:
  - `-v`, `--version`: Prints version and backend/architecture metadata.
  - `-h`, `--help`: Prints command-line options and usage syntax.
  - `--x11`: Forces X11 backend instead of auto-selecting Wayland.
  - `--dump <file.ppm> [mode] [m|h] [w] [h]`: Headless rendering engine that outputs Netpbm PPM frames at any resolution without a display server.

---

## Architectural Breakdown

```
Assembly-Calculator/
├── calc_ui.s                 # x86_64 UI & Event Layer (using assembly-ui)
├── calc_core.s               # x86_64 Arithmetic Engine, x87 FPU Math & Base Converters
├── arch/aarch64/
│   ├── calc_ui.s             # ARMv8 UI & Event Layer (using assembly-ui)
│   └── calc_core.s           # ARMv8 Arithmetic Engine & IEEE-754 Math (sin/cos/tan/ln/log/exp/pow)
├── assets/
│   ├── assembly-calculator.desktop
│   ├── assembly-calculator.png
│   └── assembly-calculator.svg
├── Makefile                  # Multi-arch build automation (x86_64 + aarch64 + AppImage + release)
├── .github/workflows/
│   └── release.yml           # Automated CI/CD multi-arch release builder and publisher
└── README.md                 # Documentation
```

(Requires `../assembly-ui` checked out alongside this repository for `libassembly-ui.a` and `ui_defs.inc`.)

---

## Building from Source

### Prerequisites
- Linux (`x86_64` or `aarch64`)
- GNU Assembler (`as`), Linker (`ld`), `ar`, `strip`, and `make`
- Sibling checkout of `assembly-ui` at `../assembly-ui`
- For cross-compiling ARMv8 from `x86_64`: `aarch64-linux-gnu-*` binutils
- For AppImage packaging: `appimagetool` (and `type2-runtime` for cross-arch packaging)

### Build Executable
```bash
# Clone both repositories side by side
git clone https://github.com/DuttaAB-dev/Assembly-UI.git assembly-ui
git clone https://github.com/DuttaAB-dev/Assembly-Calculator.git Assembly-Calculator
cd Assembly-Calculator

# Build native executable (x86_64 or aarch64)
make clean && make

# Cross-compile for ARMv8 (aarch64) from x86_64
make ARCH=aarch64
```

### Package Release Archive & AppImages
```bash
# Single architecture
make release
make appimage

# Both x86_64 and aarch64
make release-all
make appimage-all
```

### Headless Verification (Frame Dump)
To render and verify the UI headlessly without a display server:
```bash
make dump
# Or specify mode / popover / custom size:
./calculator --dump preview_custom.ppm 0 - 600 800
```

---

## Keyboard Shortcuts

| Key | Action |
|:---|:---|
| `0` – `9` | Enter digit |
| `.` | Enter decimal point |
| `+`, `-`, `*`, `/` | Arithmetic operators |
| `(`, `)`, `%` | Parentheses and percentage |
| `Enter` / `Numpad Enter` | Evaluate expression (`=`) |
| `BackSpace` | Delete last entered character |
| `Escape` / `c` | Clear active display input (`C`, or hex digit `C` in HEX mode) |

---

## Release History

### v1.5.0 (Assembly-UI v0.3.0 Architecture & OS Separation)
- **Updated UI Framework Integration**: Aligned with [**Assembly-UI**](https://github.com/DuttaAB-dev/Assembly-UI) `v0.3.0-alpha.1` layout (`src/include/`, `src/<arch>/<os>/`, and `build/<arch>/<os>/libassembly-ui.a`), separating shared ABI/palette headers, OS-independent core/graphics modules, and Linux-specific syscalls and Wayland/X11 backends.
- **Multi-OS Build Parameterization**: Added `OS` target configuration (`OS ?= linux`) across `Makefile` targets for both `x86_64` and `aarch64`.

### v1.4.1 (Multi-Scale Ass Sans Font & Multi-Arch AppImages)
- **Redesigned Typography**: Updated embedded `ass-sans` font atlas with uniform vector outlines, proportional glyph metrics, and crisp pre-rendered 1x/2x/3x scales (`16px` / `32px` / `48px`).
- **Multi-Arch AppImage Releases**: Added desktop entry, Libadwaita dark-themed icon, `make appimage` / `make appimage-all` Makefile targets, and automated `linux-x86_64` & `linux-aarch64` `.AppImage` publishing in CI.

### v1.4.0 (Assembly-UI Framework Migration & ARMv8 Support)
- **Extracted UI Framework Integration**: Refactored `Assembly-Calculator` onto [**Assembly-UI**](https://github.com/DuttaAB-dev/Assembly-UI) (`libassembly-ui.a`), separating windowing (Wayland + X11), 2D SSAA rasterizer, typography, and headless PPM dumps from calculator logic and layouts.
- **Full ARMv8 (`aarch64-linux`) Support**: Ported both `assembly-ui` (`src/aarch64/`) and `Assembly-Calculator` (`arch/aarch64/calc_ui.s`, `arch/aarch64/calc_core.s`) to pure ARMv8 GNU assembly with hardware scalar IEEE-754 double arithmetic and pure-assembly transcendental math routines (`sin`, `cos`, `tan`, `ln`, `log10`, `exp`, `pow`).
- **Multi-Arch Build & Release Packaging**: Added `ARCH=x86_64|aarch64` build targets and automated GitHub release assets (standalone binaries, tarballs, and AppImages) for both `linux-x86_64` and `linux-aarch64`.

### v1.3.0 (Native Wayland Support & Resizable CSD Window)
- **Native Wayland Backend**: Direct binary Wayland protocol client (`wl_compositor`, `wl_shm` via `memfd_create` + `SCM_RIGHTS`, `xdg_wm_base`/`xdg_toplevel`, `wl_seat`, `wp_cursor_shape_manager_v1`) with automatic X11 fallback and `--x11` CLI override.
- **Resizable CSD Window & Dynamic Scaling**: Dynamically scales the display card, keypad grids, headerbar controls, and popovers when resized, maximized, or fullscreened (minimum/maximum size hints on both Wayland and X11).
- **Edge & Corner Resize Cursors**: Updates pointer cursors (`ew`, `ns`, `nw`, `ne`, `sw`, `se`) near window borders and corners on both Wayland and X11.
- **Rounded Corners & Clean Alpha Masking**: ARGB8888 corner alpha masking when floating on Wayland (square when maximized/fullscreen) and cached X11 `SHAPE` rectangles updated on resize.

### v1.2.0 (Keypad Expansion, Live Preview & Typography Polish)
- **Live Expression Preview & Dual Result Display**: Real-time evaluation of ongoing binary operations in the upper history row while typing second operand, with persistence across keystrokes and dual display upon evaluation.
- **Keypad Expansion & Nested Brackets**: Added 16-level parenthesis evaluation stack (`(`, `)`) in both Basic and Scientific modes; expanded Basic mode to 4x6 grid (24 keys) and Scientific mode to 6x6 grid (36 keys) with power ($x^y$), absolute value (`abs`), factorial (`x!`), $10^x$, $\pi$, $e$, and reciprocal ($1/x$).
- **Header Bar Redesign**: Enlarged 3-bar hamburger icon, 16x16 circular clock face with hands for history, and crisp bold cross for window close.
- **Scale 3 Anti-Aliased Typography**: Dynamically rendered large, crisp input numbers up to 14 characters with automatic downscaling for longer inputs.
- **Subtle Amber Equals Button**: Styled equals button with warm amber (`#ED9A1E`) and crisp white glyph.

### v1.1.0 (UX & Physical Rounded Corners Release)
- **Physical Window Rounded Corners**: Corrected X11 wire protocol packet header alignment and `WM_NAME` socket length to properly enable direct X11 Shape Extension clipping (`ShapeBounding` and `ShapeClip`), eliminating sharp 90-degree outer corner triangles.
- **Keypad UX Redesign**: Replaced the isolated open-bracket key `'('` in Basic mode with `±` (toggle sign / negation) and added `%` (percentage division via x87 FPU) across all modes.
- **Streamlined Stability**: Zero libc, zero external dependencies, robust socket protocol synchronization.

### v1.0.0 (Initial Release)
- **Zero-Dependency x86_64 Assembly Engine**: Full standalone calculator implemented in pure Linux assembly.
- **Tri-Mode Support**: Basic, Scientific, and Programmer modes with interactive base conversions.
- **Libadwaita Dark Theme CSD**: Custom HeaderBar, hamburger menu popover, and interactive window dragging.
- **X11 Shaped Window**: Physical rounded corners via X11 Shape extension.
- **2x2 Subpixel Supersampling (SSAA)**: Smooth antialiased squircles and buttons with fixed-point alpha blending.
- **Anti-Aliased Typography**: Native $16\times 32$ 8-bit coverage font with $2\times 2$ box subsampling.
- **Calculation History Journal**: Multi-entry calculation memory and dedicated History Popover with click recall.
- **Headless CI Testing**: Netpbm PPM frame dump engine (`--dump`).
- **CLI Options**: `-v`/`--version` and `-h`/`--help`.

---

## License
MIT License. Free for educational, research, and production use.
