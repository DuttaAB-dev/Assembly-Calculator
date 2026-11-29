# ==============================================================================
# Pure x86_64 Assembly Libadwaita Complex Calculator
# User Interface, X11 Direct Protocol Driver & Compositor (calc_ui.s)
#
# Free of libc, Xlib, XCB, Cairo, GTK, Python, or any runtime dependencies.
# Direct Linux 64-bit syscalls + direct binary X11 socket protocol over UNIX domain.
# ==============================================================================
#
# Architectural Highlights:
# -------------------------
# 1. Direct Linux Syscall Kernel Interface:
#    - Memory allocation via sys_mmap (anonymous private 32-bit ARGB framebuffer).
#    - UNIX domain socket networking via sys_socket and sys_connect.
#    - High-efficiency multiplexed event waiting via sys_poll.
#    - Direct binary packet exchange via sys_read and sys_write.
#
# 2. Native X11 Wire Protocol Implementation:
#    - Reads MIT-MAGIC-COOKIE-1 authentication credentials from ~/.Xauthority.
#    - Negotiates connection setup handshake directly with X server (/tmp/.X11-unix/X0).
#    - Dynamic X11 Atom interning (WM_PROTOCOLS, WM_DELETE_WINDOW, _MOTIF_WM_HINTS, etc.).
#    - Client-Side Decorations (CSD): Suppresses window manager decorations using
#      _MOTIF_WM_HINTS to render modern Libadwaita-style custom headerbars.
#    - Window Movement: Triggers interactive window dragging via _NET_WM_MOVERESIZE.
#    - Physical Window Rounded Corners: Shapes physical window boundaries using the
#      X11 Shape Extension (ShapeRectangles, minor opcode 1) with 33 clipping rects.
#    - Screen Blitting: Fast chunked PutImage (opcode 72, ZPixmap 24/32-bit depth).
#
# 3. In-House Software 2D Graphics Rasterizer:
#    - draw_rect: Fast solid color fills via x86_64 'rep stosl'.
#    - blend_pixel: Fast fixed-point ARGB alpha blending for subpixel antialiasing.
#    - draw_squircle: 2x2 subpixel supersampled (SSAA) rounded corner rasterizer
#      with smooth fractional alpha boundary blending and 1px borders.
#    - draw_glyph: Anti-aliased typography renderer with 2x2 box subsampling
#      and fractional coverage alpha blending against any background.
#    - draw_string: High-performance string typography renderer.
#
# 4. Libadwaita Component Compositor & Layout:
#    - HeaderBar: Mode title, hamburger menu button, close button, draggable titlebar.
#    - Inset Display Card: History expression, active input, or 4-base live inspector.
#    - Mode-adaptive keypads: Basic (4x5), Scientific (5x6), Programmer (5x6).
#    - Popover Dropdown Menu: Mode switcher with radio indicators and history clearing.
#
# 5. Headless CI & Dump Verification:
#    - Supports '--dump <file.ppm> [mode] [menu]' command-line flag for headless
#      rendering to Netpbm PPM images without an X server.
# ==============================================================================

# ------------------------------------------------------------------------------
# Exported Global Symbols
# ------------------------------------------------------------------------------
.global _start
.global win_w, win_h, fb_ptr, disp_buf, hist_buf, hex_buf, dec_buf, oct_buf, bin_buf, preview_buf, paren_depth, paren_stack_acc, paren_stack_op
.global curr_mode, curr_base, menu_open, hover_btn, active_btn, hover_menu, dirty
.global pending_op, clr_next, acc_val, acc_int, exit_clean, exit_fail
.extern build_live_preview, preview_buf, paren_depth
.global history_count, history_open, history_hover, history_entries, commit_history, clear_history, render_ui, calc_current_layout

# ==============================================================================
# Window & Framebuffer Geometry Constants
# ==============================================================================
.equ DEFAULT_WIN_W, 420                     # Default window width in pixels
.equ DEFAULT_WIN_H, 680                     # Default window height in pixels
.equ MIN_WIN_W,     360                     # Minimum allowable window width
.equ MIN_WIN_H,     500                     # Minimum allowable window height
.equ MAX_WIN_W,     3840                    # Max supported width (4K display)
.equ MAX_WIN_H,     2160                    # Max supported height (4K display)
.equ MAX_FB_SIZE,   MAX_WIN_W * MAX_WIN_H * 4 # Max framebuffer allocation (~33MB)

# ==============================================================================
# Linux x86_64 Syscall Numbers (Direct Kernel ABI)
# ==============================================================================
.equ SYS_READ,    0                      # sys_read(fd, buf, count)
.equ SYS_WRITE,   1                      # sys_write(fd, buf, count)
.equ SYS_OPEN,    2                      # sys_open(filename, flags, mode)
.equ SYS_CLOSE,   3                      # sys_close(fd)
.equ SYS_POLL,    7                      # sys_poll(ufds, nfds, timeout)
.equ SYS_MMAP,    9                      # sys_mmap(addr, len, prot, flags, fd, off)
.equ SYS_SOCKET,  41                     # sys_socket(family, type, protocol)
.equ SYS_CONNECT, 42                     # sys_connect(fd, uservaddr, addrlen)
.equ SYS_SENDMSG, 46                     # sys_sendmsg(fd, msg, flags)
.equ SYS_RECVMSG, 47                     # sys_recvmsg(fd, msg, flags)
.equ SYS_EXIT,    60                     # sys_exit(error_code)
.equ SYS_FTRUNCATE, 77                   # sys_ftruncate(fd, length)
.equ SYS_MEMFD_CREATE, 319               # sys_memfd_create(name, flags)

# ==============================================================================
# GNOME Libadwaita Dark Theme Color Palette (32-bit 0x00RRGGBB format)
# ==============================================================================
.equ COL_BG,          0x242424           # Base window background (#242424)
.equ COL_HEADER,      0x242424           # Headerbar background (#242424)
.equ COL_SEP,         0x303030           # Subtle separator lines (#303030)
.equ COL_CARD_BG,     0x1E1E1E           # Inset display card background (#1E1E1E)
.equ COL_CARD_BORDER, 0x333333           # Display card 1px border (#333333)
.equ COL_TEXT_PRI,    0xFFFFFF           # Primary high-contrast text (#FFFFFF)
.equ COL_TEXT_SEC,    0x8E8E93           # Secondary muted text (#8E8E93)
.equ COL_BTN_IDLE,    0x323232           # Keypad button idle surface (#323232)
.equ COL_BTN_HOVER,   0x3D3D3D           # Keypad button hover surface (#3D3D3D)
.equ COL_BTN_ACTIVE,  0x282828           # Keypad button pressed surface (#282828)
.equ COL_BTN_BORDER,  0x3E3E3E           # Keypad button border (#3E3E3E)
.equ COL_ACCENT,      0x3584E4           # Libadwaita accent blue (#3584E4)
.equ COL_ACC_HOV,     0x4790E8           # Accent button hover state (#4790E8)
.equ COL_ACC_ACT,     0x1C71D8           # Accent button active state (#1C71D8)
.equ COL_DEST,        0xE01B24           # Destructive action red (Clear) (#E01B24)
.equ COL_DEST_HOV,    0xE63840           # Destructive hover state (#E63840)
.equ COL_DEST_ACT,    0xC01C28           # Destructive active state (#C01C28)
.equ COL_EQUALS,      0xED9A1E           # Equals action warm amber / golden orange (#ED9A1E)
.equ COL_EQUALS_TEXT, 0xFFFFFF           # Crisp white text on warm amber button
.equ COL_POPOVER_BG,  0x2A2A2A           # Popover menu card background (#2A2A2A)
.equ COL_POPOVER_BRD, 0x444444           # Popover menu card border (#444444)
.equ COL_POPOVER_HOV, 0x383838           # Popover item hover background (#383838)

# ==============================================================================
# Read-Only Data Section (.rodata)
# ==============================================================================
.section .rodata

# 1. Embedded Antialiased Typography Font Data (105 glyphs, 16x32 pixels, 8-bit coverage)
.align 16
font_data:
    .incbin "font.bin"

# 1b. CLI Information Strings
str_version:
    .ascii "Assembly-Calculator v1.3.0 (x86_64-linux, pure assembly, direct X11 & Wayland)\n"
    .equ STR_VERSION_LEN, . - str_version

str_help:
    .ascii "Assembly-Calculator v1.3.0 - Standalone x86_64 Linux Desktop Calculator\n"
    .ascii "Usage: calculator [OPTIONS]\n\n"
    .ascii "Options:\n"
    .ascii "  -v, --version               Print version information and exit\n"
    .ascii "  -h, --help                  Print this help message and exit\n"
    .ascii "  --x11                       Force X11 backend instead of Wayland\n"
    .ascii "  --dump <file.ppm> [mode] [m|h]\n"
    .ascii "                              Render headless frame dump in Netpbm PPM format\n"
    .ascii "                              mode: 0=Basic, 1=Scientific, 2=Programmer\n"
    .ascii "                              m: open menu popover, h: open history popover\n"
    .equ STR_HELP_LEN, . - str_help

# 2. X11 Wire Protocol String Literals
str_x0_path:      .asciz "/tmp/.X11-unix/X0"            # UNIX domain socket path
str_auth_name:    .asciz "MIT-MAGIC-COOKIE-1"           # X11 authorization protocol
str_wm_proto:     .asciz "WM_PROTOCOLS"                 # ICCCM window manager protocols
str_wm_del:       .asciz "WM_DELETE_WINDOW"             # Graceful window close request
str_mwm_hints:    .asciz "_MOTIF_WM_HINTS"              # Motif window decorations hints
str_gtk_extents:  .asciz "_GTK_FRAME_EXTENTS"           # Client-side decoration shadow extents
str_net_type:     .asciz "_NET_WM_WINDOW_TYPE"          # EWMH window type property
str_net_norm:     .asciz "_NET_WM_WINDOW_TYPE_NORMAL"   # EWMH normal top-level window
str_net_move:     .asciz "_NET_WM_MOVERESIZE"           # EWMH interactive window move action
str_wm_norm_hints:.asciz "WM_NORMAL_HINTS"              # Standard size hints property
str_wm_size_hints:.asciz "WM_SIZE_HINTS"                # Size hints atom type
str_app_title:    .asciz "Calculator"                   # Application name

# 2b. Wayland Wire Protocol String Literals & Lookup Tables
str_wl_disp_env:  .ascii "WAYLAND_DISPLAY="
str_xdg_run_env:  .ascii "XDG_RUNTIME_DIR="
str_wl_shm_name:  .asciz "calc_shm"
str_wl_comp:      .asciz "wl_compositor"
str_wl_shm:       .asciz "wl_shm"
str_wl_xdg:       .asciz "xdg_wm_base"
str_wl_seat:      .asciz "wl_seat"
str_wl_cur_mgr:   .asciz "wp_cursor_shape_manager_v1"
str_wl_app_id:    .asciz "assembly-calculator"
wl_resize_edge_map:
    .byte 5, 1, 9, 8, 10, 2, 6, 4        # X11 dir (0..7) -> xdg_toplevel::resize_edge
.align 4
wl_cursor_shape_map:
    .long 1, 26, 27, 21, 20, 24, 23      # 0=default, 1=ew, 2=ns, 3=nw, 4=ne, 5=sw, 6=se

# 3. UI HeaderBar Mode Titles
str_basic_title:  .asciz "Basic Calculator"
str_adv_title:    .asciz "Scientific Calculator"
str_prog_title:   .asciz "Programmer Calculator"

# 4. Popover Menu Item Labels
str_menu_basic:   .asciz "Basic Mode"
str_menu_adv:     .asciz "Scientific Mode"
str_menu_prog:    .asciz "Programmer Mode"
str_menu_clear:   .asciz "Clear History"

# 5. Programmer Mode Base Inspector Labels
str_hex_lbl:      .asciz "HEX:"
str_dec_lbl:      .asciz "DEC:"
str_oct_lbl:      .asciz "OCT:"
str_bin_lbl:      .asciz "BIN:"

str_default_disp: .asciz "0"
str_hist_title:  .asciz "Calculation History"
str_hist_empty:  .asciz "No History Yet"
str_hist_clear:  .asciz "Clear All History"

# Multi-character button labels
str_lbl_sin:  .asciz "sin"
str_lbl_cos:  .asciz "cos"
str_lbl_tan:  .asciz "tan"
str_lbl_ln:   .asciz "ln"
str_lbl_log:  .asciz "log"
str_lbl_sqr:  .asciz "x^2"
str_lbl_inv:  .asciz "1/x"
str_lbl_shl:  .asciz "<<"
str_lbl_shr:  .asciz ">>"
str_lbl_fact: .asciz "x!"
str_lbl_abs:  .asciz "abs"
str_lbl_10x:  .asciz "10^x"
str_lbl_pow:  .asciz "^"

# 6. Keypad Grid Layout Tables (ASCII or custom glyph bytes)
# Glyph IDs: 127 = ≡, 128 = π, 129 = √, 130 = ⌫, 131 = ÷, 132 = ×, 133 = ±
basic_key_labels:
    .byte 'C', '(', ')', 130
    .byte '%', 129, 'q', 131
    .byte '7', '8', '9', 132
    .byte '4', '5', '6', '-'
    .byte '1', '2', '3', '+'
    .byte 133, '0', '.', '='

adv_key_types:
    .byte 's', 'l', 'C', '(', ')', 130
    .byte 'c', 'g', '%', 129, 'q', 131
    .byte 't', '^', '7', '8', '9', 132
    .byte 128, 'e', '4', '5', '6', '-'
    .byte 'i', 'a', '1', '2', '3', '+'
    .byte '!', 'T', 133, '0', '.', '='

# 7. Corner insets table (16 entries) for dynamic 16px radius window shape clipping
.align 8
corner_insets:
    .short 11, 9, 7, 6, 5, 4, 3, 3, 2, 2, 1, 1, 1, 1, 1, 0

prog_key_types:
    .byte '&', '|', '^', '~', 'C'
    .byte '<', '>', 'A', 'B', 130
    .byte '7', '8', '9', 'C', 131
    .byte '4', '5', '6', 'D', 132
    .byte '1', '2', '3', 'E', '-'
    .byte '0', 133, '=', 'F', '+'

# ==============================================================================
# Mutable Data Section (.data)
# ==============================================================================
.section .data
.align 8

# Process Startup & Authentication State
initial_rsp:    .quad 0                  # Saved initial %rsp (for argc, argv, envp)
has_auth:       .long 0                  # 1 if valid Xauthority cookie loaded, 0 otherwise
str_xauth_prefix: .ascii "XAUTHORITY="   # Environment variable search target

# X11 Socket & Resource Identifiers
sock_fd:        .quad 0                  # UNIX domain socket file descriptor
win_id:         .quad 0                  # Created X11 client Window ID
gc_id:          .quad 0                  # Created X11 Graphics Context (GC) ID
root_id:        .quad 0                  # Root Window ID of default screen
fb_ptr:         .quad 0                  # Pointer to mmap'd 32-bit ARGB framebuffer

# Interned X11 Atom IDs (retrieved dynamically from X server)
atom_wm_proto:  .long 0                  # WM_PROTOCOLS atom
atom_wm_del:    .long 0                  # WM_DELETE_WINDOW atom
atom_mwm:       .long 0                  # _MOTIF_WM_HINTS atom
atom_gfe:       .long 0                  # _GTK_FRAME_EXTENTS atom
atom_net_type:  .long 0                  # _NET_WM_WINDOW_TYPE atom
atom_net_norm:  .long 0                  # _NET_WM_WINDOW_TYPE_NORMAL atom
atom_net_move:  .long 0                  # _NET_WM_MOVERESIZE atom
atom_norm_hints:.long 0                  # WM_NORMAL_HINTS atom
atom_size_hints:.long 0                  # WM_SIZE_HINTS atom
shape_opcode:   .byte 0                  # X11 SHAPE extension major opcode

# X11 Cursor Resource Identifiers
cursor_font_id: .long 0                  # Font ID for "cursor" font (base | 3)
cur_left_right: .long 0                  # XC_sb_h_double_arrow = 108 (base | 4)
cur_top_bottom: .long 0                  # XC_sb_v_double_arrow = 116 (base | 5)
cur_top_left:   .long 0                  # XC_top_left_corner = 134 (base | 6)
cur_top_right:  .long 0                  # XC_top_right_corner = 136 (base | 7)
cur_bot_left:   .long 0                  # XC_bottom_left_corner = 12 (base | 8)
cur_bot_right:  .long 0                  # XC_bottom_right_corner = 14 (base | 9)
active_cursor:  .long 0                  # Currently active cursor kind (0..6, or -1)
ptr_x:          .long 0                  # Latest pointer X coordinate
ptr_y:          .long 0                  # Latest pointer Y coordinate

# Backend Selection & Native Wayland Protocol State
is_wayland:     .long 0                  # 0 = X11, 1 = Native Wayland
force_x11:      .long 0                  # 1 if --x11 flag passed
wl_next_id:     .long 2                  # Monotonic client Wayland object ID allocator
wl_comp_id:     .long 0                  # Bound wl_compositor ID
wl_shm_id:      .long 0                  # Bound wl_shm ID
wl_xdg_id:      .long 0                  # Bound xdg_wm_base ID
wl_seat_id:     .long 0                  # Bound wl_seat ID
wl_cur_mgr_id:  .long 0                  # Bound wp_cursor_shape_manager_v1 ID
wl_reg_comp_name:.long 0
wl_reg_comp_ver: .long 0
wl_reg_shm_name: .long 0
wl_reg_shm_ver:  .long 0
wl_reg_xdg_name: .long 0
wl_reg_xdg_ver:  .long 0
wl_reg_seat_name:.long 0
wl_reg_seat_ver: .long 0
wl_reg_cur_name: .long 0
wl_reg_cur_ver:  .long 0
wl_surf_id:     .long 0                  # wl_surface ID
wl_xdg_surf_id: .long 0                  # xdg_surface ID
wl_toplevel_id: .long 0                  # xdg_toplevel ID
wl_pointer_id:  .long 0                  # wl_pointer ID
wl_keyboard_id: .long 0                  # wl_keyboard ID
wl_cur_dev_id:  .long 0                  # wp_cursor_shape_device_v1 ID
wl_pool_id:     .long 0                  # wl_shm_pool ID
wl_sync_id:     .long 0                  # wl_callback ID for initial sync
wl_sync_done:   .long 0                  # 1 after wl_callback::done
wl_configured:  .long 0                  # 1 after initial xdg_surface::configure
wl_pending_w:   .long 0                  # Pending width from xdg_toplevel::configure
wl_pending_h:   .long 0                  # Pending height from xdg_toplevel::configure
wl_is_fullmax:  .long 0                  # 1 if maximized or fullscreen
wl_ptr_serial:  .long 0                  # Serial from wl_pointer::enter
wl_btn_serial:  .long 0                  # Serial from wl_pointer::button
wl_shift_down:  .long 0                  # 1 if Shift modifier depressed on keyboard
wl_cur_slot:    .long 0                  # Ping-pong SHM buffer slot (0 or 1)
wl_rx_len:      .long 0                  # Unprocessed bytes in wl_rx_buf
.align 8
wl_shm_ptr:     .quad 0                  # Mapped memfd address (2 * MAX_FB_SIZE)
wl_buf_ids:     .long 0, 0               # wl_buffer IDs for slots 0 & 1
wl_buf_w:       .long 0, 0               # Width of wl_buffer in slots 0 & 1
wl_buf_h:       .long 0, 0               # Height of wl_buffer in slots 0 & 1

# Dynamic Window Geometry & Layout State
.global win_w, win_h
win_w:          .long DEFAULT_WIN_W      # Current window width
win_h:          .long DEFAULT_WIN_H      # Current window height
kp_btn_w:       .long 89                 # Dynamic button width
kp_btn_h:       .long 66                 # Dynamic button height
kp_stride_x:    .long 99                 # Dynamic column stride
kp_stride_y:    .long 74                 # Dynamic row stride
kp_x0:          .long 17                 # Dynamic keypad start x
kp_y0:          .long 218                # Dynamic keypad start y
card_h:         .long 140                # Dynamic display card height

# Interactive GUI State
curr_mode:      .long 0                  # Mode: 0 = Basic, 1 = Scientific, 2 = Programmer
curr_base:      .long 0                  # Programmer Radix: 0 = HEX, 1 = DEC, 2 = OCT, 3 = BIN
menu_open:      .long 0                  # Popover menu visibility flag (0 = closed, 1 = open)
hover_btn:      .long -1                 # Index of currently hovered button (-1 = none)
active_btn:     .long -1                 # Index of currently pressed button (-1 = none)
hover_menu:     .long -1                 # Index of hovered popover menu item (-1 = none)
history_count:   .long 0                  # Number of recorded calculations (0..8)
history_open:    .long 0                  # 1 if history popover is visible
history_hover:   .long -1                 # Index of hovered history item (-1 = none)
.align 8
history_entries: .skip 8 * 64             # 8 entries * 64 bytes each
dirty:          .long 1                  # Repaint request flag (1 = redraw needed)

# Arithmetic Engine State
pending_op:     .long 0                  # Pending binary operation opcode
clr_next:       .long 0                  # Next digit clears display buffer flag
acc_val:        .double 0.0              # IEEE-754 64-bit float accumulator
acc_int:        .quad 0                  # 64-bit integer accumulator for programmer mode

# Text Display Buffers (null-terminated strings)
disp_buf:       .skip 64                 # Active number display string
hist_buf:       .skip 128                # Expression history string (e.g. "12 + 4 =")
hex_buf:        .skip 32                 # Programmer Mode: Hex readout buffer
dec_buf:        .skip 32                 # Programmer Mode: Dec readout buffer
oct_buf:        .skip 32                 # Programmer Mode: Oct readout buffer
bin_buf:        .skip 64                 # Programmer Mode: Bin readout buffer
preview_buf:    .skip 256                # Live expression calculation preview buffer
paren_depth:    .long 0                  # Current parenthesis nesting level
paren_stack_acc:.skip 16 * 8             # Saved accumulator stack
paren_stack_op: .skip 16 * 4             # Saved pending operator stack

# Multiplexed Event Polling Structure (struct pollfd for sys_poll)
poll_pfd:
    .long 0                              # fd: filled with sock_fd
    .short 1                             # events: POLLIN (0x0001)
    .short 0                             # revents: filled by kernel

# Socket Communication Buffers
ev_packet:      .skip 64                 # Incoming 32-byte X11 event packet buffer
auth_cookie:    .skip 16                 # 16-byte MIT-MAGIC-COOKIE-1 binary cookie
sock_addr:      .skip 128                # struct sockaddr_un for /tmp/.X11-unix/X0

.section .bss
.align 16
wl_rx_buf:      .skip 16384              # Wayland incoming event stream buffer

# ==============================================================================
# Executable Code Section (.text)
# ==============================================================================
.section .text

# ------------------------------------------------------------------------------
# _start:
# Application Entry Point (Linux Executable ABI).
#
# Execution Flow:
#   1. Saves initial stack pointer (%rsp) to access argc, argv, and envp.
#   2. Allocates 32-bit ARGB framebuffer (420x680x4 bytes) via sys_mmap.
#   3. Checks for headless '--dump' flag:
#      - If present, mocks state, renders UI, writes PPM image file, and exits 0.
#   4. If not dump:
#      - Scans environment variables for XAUTHORITY and extracts cookie.
#      - Opens UNIX domain socket to /tmp/.X11-unix/X0.
#      - Performs binary X11 connection setup handshake.
#      - Creates window, configures CSD (_MOTIF_WM_HINTS), sets rounded window
#        shape via X11 Shape extension, and maps window to display.
#   5. Enters main interactive event loop.
# ------------------------------------------------------------------------------
_start:
    mov %rsp, initial_rsp(%rip)          # Save initial stack pointer

    # Check for CLI information flags (--version, -v, --help, -h)
    mov (%rsp), %rax                     # %rax = argc
    cmp $2, %rax
    jl .alloc_fb

    mov 16(%rsp), %rsi                   # %rsi = argv[1]
    cmpb $'-', (%rsi)
    jne .alloc_fb

    # Check for -v
    cmpb $'v', 1(%rsi)
    jne .chk_long_v
    cmpb $0, 2(%rsi)
    je .print_version

.chk_long_v:
    cmpb $'-', 1(%rsi)
    jne .chk_h
    cmpb $'v', 2(%rsi)
    jne .chk_long_x11
    cmpb $'e', 3(%rsi)
    jne .chk_long_h
    cmpb $'r', 4(%rsi)
    jne .chk_long_h
    cmpb $'s', 5(%rsi)
    jne .chk_long_h
    cmpb $'i', 6(%rsi)
    jne .chk_long_h
    cmpb $'o', 7(%rsi)
    jne .chk_long_h
    cmpb $'n', 8(%rsi)
    jne .chk_long_h
    cmpb $0, 9(%rsi)
    je .print_version

.chk_h:
    cmpb $'h', 1(%rsi)
    jne .alloc_fb
    cmpb $0, 2(%rsi)
    je .print_help

.chk_long_x11:
    cmpb $'x', 2(%rsi)
    jne .chk_long_h
    cmpb $'1', 3(%rsi)
    jne .chk_long_h
    cmpb $'1', 4(%rsi)
    jne .chk_long_h
    cmpb $0, 5(%rsi)
    jne .chk_long_h
    movl $1, force_x11(%rip)
    jmp .alloc_fb

.chk_long_h:
    cmpb $'h', 2(%rsi)
    jne .alloc_fb
    cmpb $'e', 3(%rsi)
    jne .alloc_fb
    cmpb $'l', 4(%rsi)
    jne .alloc_fb
    cmpb $'p', 5(%rsi)
    jne .alloc_fb
    cmpb $0, 6(%rsi)
    je .print_help
    jmp .alloc_fb

.print_version:
    mov $SYS_WRITE, %rax
    mov $1, %rdi
    lea str_version(%rip), %rsi
    mov $STR_VERSION_LEN, %rdx
    syscall
    mov $SYS_EXIT, %rax
    xor %rdi, %rdi
    syscall

.print_help:
    mov $SYS_WRITE, %rax
    mov $1, %rdi
    lea str_help(%rip), %rsi
    mov $STR_HELP_LEN, %rdx
    syscall
    mov $SYS_EXIT, %rax
    xor %rdi, %rdi
    syscall

.alloc_fb:
    # 1. Allocate Framebuffer via sys_mmap (up to 4K resolution, on-demand paged)
    # Arguments: addr=0, len=MAX_FB_SIZE, prot=PROT_READ|PROT_WRITE(3),
    #            flags=MAP_PRIVATE|MAP_ANONYMOUS(0x22), fd=-1, offset=0
    mov $SYS_MMAP, %rax
    xor %rdi, %rdi
    mov $MAX_FB_SIZE, %rsi
    mov $3, %rdx
    mov $0x22, %r10
    mov $-1, %r8
    xor %r9, %r9
    syscall
    mov %rax, fb_ptr(%rip)               # Store framebuffer pointer

    # 2. Check if headless '--dump' flag was passed in argv
    # argc is at (%rsp), argv[0] at 8(%rsp), argv[1] at 16(%rsp)
    mov initial_rsp(%rip), %rax
    mov (%rax), %rcx                     # %rcx = argc
    cmp $3, %rcx                         # Minimum 3 arguments: ./calc --dump <file.ppm>
    jl .not_dump

    mov 16(%rax), %rsi                   # %rsi = argv[1]
    cmpb $'-', (%rsi)
    jne .not_dump
    cmpb $'-', 1(%rsi)
    jne .not_dump
    cmpb $'d', 2(%rsi)
    jne .not_dump
    cmpb $'u', 3(%rsi)
    jne .not_dump
    cmpb $'m', 4(%rsi)
    jne .not_dump
    cmpb $'p', 5(%rsi)
    jne .not_dump

    # Optional mode specified in argv[3] (0=Basic, 1=Scientific, 2=Programmer)
    cmp $4, %rcx
    jl .no_custom_mode
    mov 32(%rax), %rsi                   # %rsi = argv[3]
    movzbq (%rsi), %rdx
    sub $'0', %rdx
    cmp $0, %edx
    jl .no_custom_mode
    cmp $2, %edx
    jg .no_custom_mode
    mov %edx, curr_mode(%rip)            # Set target mode

.no_custom_mode:
    # Optional menu / history flag in argv[4] ('m' = open menu, 'h' = open history)
    cmp $5, %rcx
    jl .do_render_dump
    mov 40(%rax), %rsi                   # %rsi = argv[4]
    cmpb $'m', (%rsi)
    je .set_m_open
    cmpb $'h', (%rsi)
    je .set_h_open
    jmp .chk_custom_size
.set_m_open:
    movl $1, menu_open(%rip)
    jmp .chk_custom_size
.set_h_open:
    movl $1, history_open(%rip)
    movl $3, history_count(%rip)
    # Mock entry 0: "12 + 4 =" -> "16"
    lea history_entries(%rip), %rdi
    movl $0x202B2032, (%rdi)            # "2 + "
    movb $'1', (%rdi)
    movb $'2', 1(%rdi)
    movb $' ', 2(%rdi)
    movb $'+', 3(%rdi)
    movb $' ', 4(%rdi)
    movb $'4', 5(%rdi)
    movb $' ', 6(%rdi)
    movb $'=', 7(%rdi)
    movb $0, 8(%rdi)
    lea history_entries+32(%rip), %rdi
    movb $'1', (%rdi)
    movb $'6', 1(%rdi)
    movb $0, 2(%rdi)
    # Mock entry 1: "sin(45) =" -> "0.707107"
    lea history_entries+64(%rip), %rdi
    movb $'s', (%rdi)
    movb $'i', 1(%rdi)
    movb $'n', 2(%rdi)
    movb $('('), 3(%rdi)
    movb $'4', 4(%rdi)
    movb $'5', 5(%rdi)
    movb $(')'), 6(%rdi)
    movb $' ', 7(%rdi)
    movb $'=', 8(%rdi)
    movb $0, 9(%rdi)
    lea history_entries+96(%rip), %rdi
    movb $'0', (%rdi)
    movb $'.', 1(%rdi)
    movb $'7', 2(%rdi)
    movb $'0', 3(%rdi)
    movb $'7', 4(%rdi)
    movb $'1', 5(%rdi)
    movb $0, 6(%rdi)
    # Mock entry 2: "710 + 710 =" -> "1420"
    lea history_entries+128(%rip), %rdi
    movb $'7', (%rdi)
    movb $'1', 1(%rdi)
    movb $'0', 2(%rdi)
    movb $' ', 3(%rdi)
    movb $'+', 4(%rdi)
    movb $' ', 5(%rdi)
    movb $'7', 6(%rdi)
    movb $'1', 7(%rdi)
    movb $'0', 8(%rdi)
    movb $' ', 9(%rdi)
    movb $'=', 10(%rdi)
    movb $0, 11(%rdi)
    lea history_entries+160(%rip), %rdi
    movb $'1', (%rdi)
    movb $'4', 1(%rdi)
    movb $'2', 2(%rdi)
    movb $'0', 3(%rdi)
    movb $0, 4(%rdi)

.chk_custom_size:
    # Optional width in argv[5] and height in argv[6]
    mov initial_rsp(%rip), %rax
    mov (%rax), %rcx
    cmp $7, %rcx
    jl .do_render_dump

    mov 48(%rax), %rdi                   # argv[5] = width
    call parse_ascii_uint
    cmp $MIN_WIN_W, %eax
    jl 1f
    cmp $MAX_WIN_W, %eax
    jg 1f
    mov %eax, win_w(%rip)
1:
    mov initial_rsp(%rip), %rax
    mov 56(%rax), %rdi                   # argv[6] = height
    call parse_ascii_uint
    cmp $MIN_WIN_H, %eax
    jl .do_render_dump
    cmp $MAX_WIN_H, %eax
    jg .do_render_dump
    mov %eax, win_h(%rip)

.do_render_dump:
    # Set up realistic mock display values based on selected mode
    lea disp_buf(%rip), %rdi
    mov curr_mode(%rip), %eax
    cmp $1, %eax
    je .mock_adv
    cmp $2, %eax
    je .mock_prog

    # Basic mode mock: "1420", history "710 + 710 = 1420"
    movb $'1', (%rdi)
    movb $'4', 1(%rdi)
    movb $'2', 2(%rdi)
    movb $'0', 3(%rdi)
    movb $0, 4(%rdi)
    lea hist_buf(%rip), %rsi
    movb $'7', (%rsi)
    movb $'1', 1(%rsi)
    movb $'0', 2(%rsi)
    movb $' ', 3(%rsi)
    movb $'+', 4(%rsi)
    movb $' ', 5(%rsi)
    movb $'7', 6(%rsi)
    movb $'1', 7(%rsi)
    movb $'0', 8(%rsi)
    movb $' ', 9(%rsi)
    movb $'=', 10(%rsi)
    movb $' ', 11(%rsi)
    movb $'1', 12(%rsi)
    movb $'4', 13(%rsi)
    movb $'2', 14(%rsi)
    movb $'0', 15(%rsi)
    movb $0, 16(%rsi)
    jmp .start_dump_render

.mock_adv:
    # Scientific mode mock: "0.7071", history "sin(45) = 0.7071"
    movb $'0', (%rdi)
    movb $'.', 1(%rdi)
    movb $'7', 2(%rdi)
    movb $'0', 3(%rdi)
    movb $'7', 4(%rdi)
    movb $'1', 5(%rdi)
    movb $0, 6(%rdi)
    lea hist_buf(%rip), %rsi
    movb $'s', (%rsi)
    movb $'i', 1(%rsi)
    movb $'n', 2(%rsi)
    movb $('('), 3(%rsi)
    movb $'4', 4(%rsi)
    movb $'5', 5(%rsi)
    movb $(')'), 6(%rsi)
    movb $' ', 7(%rsi)
    movb $'=', 8(%rsi)
    movb $' ', 9(%rsi)
    movb $'0', 10(%rsi)
    movb $'.', 11(%rsi)
    movb $'7', 12(%rsi)
    movb $'0', 13(%rsi)
    movb $'7', 14(%rsi)
    movb $'1', 15(%rsi)
    movb $0, 16(%rsi)
    jmp .start_dump_render

.mock_prog:
    # Programmer mode mock: "255" with synchronous 4-base updates
    movb $'2', (%rdi)
    movb $'5', 1(%rdi)
    movb $'5', 2(%rdi)
    movb $0, 3(%rdi)
    call update_prog_readouts

.start_dump_render:
    # Render full UI into framebuffer
    call render_ui

    # Open destination file via sys_open(argv[2], O_WRONLY|O_CREAT|O_TRUNC(0x241), 0666)
    mov initial_rsp(%rip), %rax
    mov 24(%rax), %rdi                   # %rdi = argv[2] (output filename)
    mov $SYS_OPEN, %rax
    mov $0x241, %rsi
    mov $0666, %rdx
    syscall
    cmp $0, %rax
    jl exit_fail
    mov %rax, %r12                       # %r12 = destination file descriptor

        # Format and write dynamic PPM header: "P6\n<w> <h>\n255\n"
    sub $64, %rsp
    mov %rsp, %rdi
    movb $'P', (%rdi)
    movb $'6', 1(%rdi)
    movb $'\n', 2(%rdi)
    add $3, %rdi

    mov win_w(%rip), %eax
    call append_dec_uint

    movb $' ', (%rdi)
    inc %rdi

    mov win_h(%rip), %eax
    call append_dec_uint

    movb $'\n', (%rdi)
    movb $'2', 1(%rdi)
    movb $'5', 2(%rdi)
    movb $'5', 3(%rdi)
    movb $'\n', 4(%rdi)
    add $5, %rdi

    mov %rdi, %rdx
    sub %rsp, %rdx                       # %rdx = header length
    mov $SYS_WRITE, %rax
    mov %r12, %rdi
    mov %rsp, %rsi
    syscall
    add $64, %rsp

    # Convert 32-bit ARGB pixels to 24-bit RGB and write row-by-row
    # Allocate 12KB stack buffer for up to 3840px width (3840*3 = 11520 bytes)
    sub $12288, %rsp
    xor %r13, %r13                       # %r13 = row index (0..win_h-1)
.dump_row_loop:
    cmp win_h(%rip), %r13d
    jge .dump_done

    mov %r13d, %eax
    imul win_w(%rip), %eax
    shl $2, %rax
    add fb_ptr(%rip), %rax
    mov %rax, %r14                       # %r14 = pointer to current row in framebuffer

    mov %rsp, %r15                       # %r15 = output row buffer pointer
    xor %rcx, %rcx                       # %rcx = column index (0..win_w-1)
.dump_col_loop:
    cmp win_w(%rip), %ecx
    jge .dump_write_row
    mov (%r14, %rcx, 4), %eax            # Read 0x00RRGGBB
    mov %eax, %edx
    shr $16, %edx
    movb %dl, (%r15)                     # R
    mov %eax, %edx
    shr $8, %edx
    movb %dl, 1(%r15)                    # G
    movb %al, 2(%r15)                    # B
    add $3, %r15
    inc %rcx
    jmp .dump_col_loop

.dump_write_row:
    mov win_w(%rip), %eax
    imul $3, %eax
    mov %eax, %edx                       # %rdx = bytes to write (win_w * 3)
    mov $SYS_WRITE, %rax
    mov %r12, %rdi
    mov %rsp, %rsi
    syscall

    inc %r13
    jmp .dump_row_loop

.dump_done:
    add $12288, %rsp
    mov $SYS_CLOSE, %rax
    mov %r12, %rdi
    syscall

    mov $SYS_EXIT, %rax
    xor %rdi, %rdi                       # Headless dump successful (exit 0)
    syscall

.not_dump:
    # 3. Try Native Wayland Backend first unless --x11 was specified
    cmpl $0, force_x11(%rip)
    jne .try_x11

    call wl_try_connect
    test %rax, %rax
    jz .try_x11

    call wl_init
    test %rax, %rax
    jnz .backend_ready

    # Wayland handshake failed -> close socket and fall back to X11
    mov $SYS_CLOSE, %rax
    mov sock_fd(%rip), %rdi
    syscall
    movl $0, is_wayland(%rip)

.try_x11:
    # 3b. Extract XAuthority Cookie from ~/.Xauthority
    call x11_load_cookie

    # 4. Connect to UNIX domain socket at /tmp/.X11-unix/X0
    mov $SYS_SOCKET, %rax
    mov $1, %rdi                         # AF_UNIX (1)
    mov $1, %rsi                         # SOCK_STREAM (1)
    xor %rdx, %rdx
    syscall
    cmp $0, %rax
    jl exit_fail
    mov %rax, sock_fd(%rip)

    # Initialize sockaddr_un structure (sun_family = AF_UNIX, sun_path = "/tmp/.X11-unix/X0")
    lea sock_addr(%rip), %rdi
    movw $1, (%rdi)
    lea 2(%rdi), %rdi
    lea str_x0_path(%rip), %rsi
    mov $18, %rcx
    rep movsb

    mov $SYS_CONNECT, %rax
    mov sock_fd(%rip), %rdi
    lea sock_addr(%rip), %rsi
    mov $110, %rdx                       # sizeof(struct sockaddr_un)
    syscall
    cmp $0, %rax
    jl exit_fail

    # 5. Perform X11 Handshake (Negotiate byte-order, auth, and display info)
    call x11_handshake
    test %rax, %rax
    jz exit_fail

    # 6. Initialize Window with CSD, rounded shapes, and Libadwaita properties
    call x11_init_window

.backend_ready:
    # Initialize default display buffer
    lea disp_buf(%rip), %rdi
    lea str_default_disp(%rip), %rsi
    movb $'0', (%rdi)
    movb $0, 1(%rdi)

    # 7. Main Interactive Event Loop
main_loop:
    mov dirty(%rip), %eax                # Check if UI repaint is requested
    test %eax, %eax
    jz wait_event

    call render_ui                       # Render dirty components to framebuffer
    cmpl $0, is_wayland(%rip)
    jne .do_wl_blit
    call x11_blit_fb                     # Push framebuffer pixels to X11 window
    jmp .blit_finished
.do_wl_blit:
    call wl_blit_fb                      # Push framebuffer pixels to Wayland wl_shm
.blit_finished:
    movl $0, dirty(%rip)                 # Reset dirty flag

wait_event:
    # Multiplexed socket wait using sys_poll with a 20ms timeout
    mov sock_fd(%rip), %rax
    mov %eax, poll_pfd(%rip)             # Set socket fd in pollfd
    mov $SYS_POLL, %rax
    lea poll_pfd(%rip), %rdi
    mov $1, %rsi                         # nfds = 1
    mov $20, %rdx                        # timeout = 20ms
    syscall
    cmp $0, %rax
    jl exit_clean                        # Error / signal -> clean exit
    jz main_loop                         # Timeout -> check dirty and continue

    cmpl $0, is_wayland(%rip)
    jne .read_wl_events

    # Read incoming 32-byte X11 event packet
    mov $SYS_READ, %rax
    mov sock_fd(%rip), %rdi
    lea ev_packet(%rip), %rsi
    mov $32, %rdx
    syscall
    cmp $32, %rax
    jne exit_clean                       # Connection closed by X server

    # Dispatch X11 event
    call handle_x11_event
    jmp main_loop

.read_wl_events:
    call wl_recv_and_dispatch
    test %rax, %rax
    jz exit_clean                        # Connection closed by Wayland compositor
    jmp main_loop

exit_clean:
    mov $SYS_CLOSE, %rax
    mov sock_fd(%rip), %rdi
    syscall
    mov $SYS_EXIT, %rax
    xor %rdi, %rdi                       # Clean exit code 0
    syscall

exit_fail:
    mov $SYS_EXIT, %rax
    mov $1, %rdi                         # Failure exit code 1
    syscall

# ==============================================================================
# X11 Socket Protocol Helpers
# ==============================================================================

# ------------------------------------------------------------------------------
# x11_load_cookie:
# Locates and parses ~/.Xauthority to extract the 16-byte MIT-MAGIC-COOKIE-1.
#
# Logic:
#   1. Walks environment variables on stack past argc and argv looking for "XAUTHORITY=".
#   2. Opens the specified authority file via sys_open.
#   3. Scans binary records for protocol name "MIT-MAGIC-COOKIE-1".
#   4. Copies the 16-byte secret authentication cookie into auth_cookie buffer.
# ------------------------------------------------------------------------------
x11_load_cookie:
    push %rbp
    mov %rsp, %rbp
    sub $512, %rsp

    # Access environment pointer from initial stack: envp = initial_rsp + 16 + 8 * argc
    mov initial_rsp(%rip), %rax
    test %rax, %rax
    jz .lc_done
    mov (%rax), %rcx                     # %rcx = argc
    lea 16(%rax, %rcx, 8), %rsi          # %rsi = envp array

.lc_env:
    mov (%rsi), %rdi                     # Read environment variable pointer
    test %rdi, %rdi
    jz .lc_done                          # End of environment list
    push %rsi
    push %rdi
    lea str_xauth_prefix(%rip), %rsi
    mov $11, %rcx                        # Length of "XAUTHORITY="
    repe cmpsb                           # Compare string prefix
    pop %rdi
    pop %rsi
    je .lc_found_env
    add $8, %rsi
    jmp .lc_env

.lc_found_env:
    lea 11(%rdi), %rdi                   # Skip "XAUTHORITY=" to point to file path
    mov $SYS_OPEN, %rax
    xor %rsi, %rsi                       # O_RDONLY (0)
    xor %rdx, %rdx
    syscall
    cmp $0, %rax
    jl .lc_done
    mov %rax, %r12                       # %r12 = .Xauthority file descriptor

    # Read binary authority entries into stack buffer
    mov $SYS_READ, %rax
    mov %r12, %rdi
    mov %rsp, %rsi
    mov $512, %rdx
    syscall
    push %rax

    mov $SYS_CLOSE, %rax
    mov %r12, %rdi
    syscall
    pop %rax
    cmp $32, %rax
    jl .lc_done

    # Scan buffer for "MIT-MAGIC-COOKIE-1" record name
    mov %rsp, %rdi
    xor %rcx, %rcx
.lc_scan:
    cmp $400, %rcx
    jge .lc_done
    cmpb $'M', (%rdi, %rcx)
    jne .lc_next
    cmpb $'I', 1(%rdi, %rcx)
    jne .lc_next
    cmpb $'T', 2(%rdi, %rcx)
    jne .lc_next
    cmpb $'-', 3(%rdi, %rcx)
    jne .lc_next

    # Cookie payload is located 20 bytes past "MIT-" header in standard xauth record
    lea 20(%rdi, %rcx), %rsi
    lea auth_cookie(%rip), %rdi
    mov $16, %rcx
    rep movsb                            # Copy 16-byte authentication cookie
    movl $1, has_auth(%rip)              # Flag authentication as active
    jmp .lc_done

.lc_next:
    inc %rcx
    jmp .lc_scan

.lc_done:
    leave
    ret

# ------------------------------------------------------------------------------
# x11_handshake:
# Negotiates the initial X11 connection setup with the X server.
#
# Protocol Format:
#   Client Connection Setup Packet:
#     byte 0:      'l' (0x6C, little-endian byte order)
#     byte 1:      0x00 (unused)
#     bytes 2..3:  Major version = 11 (0x000B)
#     bytes 4..5:  Minor version = 0  (0x0000)
#     bytes 6..7:  Auth proto name length = 18 ("MIT-MAGIC-COOKIE-1")
#     bytes 8..9:  Auth data length = 16 (16-byte cookie)
#     bytes 10..11: Unused (pad)
#     followed by auth name and padded cookie data.
#
# Reads 8-byte setup reply:
#     byte 0:      Status: 1 = Success, 0 = Failed, 2 = Authenticate
#     bytes 6..7:  Additional data length in 4-byte multiples
#
# Reads additional setup data, extracts Client Resource ID Base, Resource ID
# Mask, and root window ID of default screen.
# ------------------------------------------------------------------------------
x11_handshake:
    sub $128, %rsp
    mov %rsp, %rdi

    # Byte order 'l' = little-endian, X11 version 11.0
    movb $'l', (%rdi)
    movb $0, 1(%rdi)
    movw $11, 2(%rdi)
    movw $0, 4(%rdi)

    mov has_auth(%rip), %eax
    test %eax, %eax
    jz .hs_no_auth

    # Authenticated setup packet (48 bytes total)
    movw $18, 6(%rdi)                    # Auth proto name length (18)
    movw $16, 8(%rdi)                    # Auth data length (16)
    movw $0, 10(%rdi)

    # Copy "MIT-MAGIC-COOKIE-1" + 2 padding bytes (aligned to 4 bytes = 20)
    lea 12(%rsp), %rdi
    lea str_auth_name(%rip), %rsi
    mov $18, %rcx
    rep movsb
    movw $0, (%rdi)                      # 2-byte alignment padding

    # Copy 16-byte authorization cookie
    lea 32(%rsp), %rdi
    lea auth_cookie(%rip), %rsi
    mov $16, %rcx
    rep movsb

    # Send 48-byte connection setup packet
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $48, %rdx
    syscall
    jmp .hs_read_rep

.hs_no_auth:
    # Unauthenticated setup packet (12 bytes)
    movw $0, 6(%rdi)
    movw $0, 8(%rdi)
    movw $0, 10(%rdi)

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $12, %rdx
    syscall

.hs_read_rep:
    # Read 8-byte setup reply header
    mov $SYS_READ, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $8, %rdx
    syscall
    cmpb $1, (%rsp)                      # Check Status byte (1 = Success)
    jne .hs_err

    # Compute length of remaining setup data: 4 * length_words
    movzwq 6(%rsp), %r12
    shl $2, %r12

    # Read remaining setup data block
    sub %r12, %rsp
    mov $SYS_READ, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov %r12, %rdx
    syscall

    # Extract client Resource ID Base from offset 4
    mov 4(%rsp), %eax
    or $1, %eax
    mov %rax, win_id(%rip)               # Assign window ID = base | 1
    add $1, %eax
    mov %rax, gc_id(%rip)                # Assign Graphics Context ID = base | 2
    add $1, %eax
    mov %eax, cursor_font_id(%rip)       # Assign cursor font ID = base | 3
    add $1, %eax
    mov %eax, cur_left_right(%rip)       # base | 4 (XC_sb_h_double_arrow)
    add $1, %eax
    mov %eax, cur_top_bottom(%rip)       # base | 5 (XC_sb_v_double_arrow)
    add $1, %eax
    mov %eax, cur_top_left(%rip)         # base | 6 (XC_top_left_corner)
    add $1, %eax
    mov %eax, cur_top_right(%rip)        # base | 7 (XC_top_right_corner)
    add $1, %eax
    mov %eax, cur_bot_left(%rip)         # base | 8 (XC_bottom_left_corner)
    add $1, %eax
    mov %eax, cur_bot_right(%rip)        # base | 9 (XC_bottom_right_corner)

    # Parse setup data to locate root window ID:
    # vendor_length is at offset 16; padded to 4-byte boundary
    movzwq 16(%rsp), %rcx
    mov %rcx, %rdx
    and $3, %rdx
    jz .v_pad_done
    mov $4, %rax
    sub %rdx, %rax
    add %rax, %rcx                       # %rcx = padded vendor length
.v_pad_done:
    # number of formats is at offset 21 (each format takes 8 bytes)
    movzbq 21(%rsp), %rax
    shl $3, %rax                         # %rax = format_count * 8
    add %rax, %rcx
    add $32, %rcx                        # Skip to first SCREEN structure
    mov (%rsp, %rcx), %eax               # First dword of SCREEN = Root Window ID
    mov %rax, root_id(%rip)

    add %r12, %rsp
    add $128, %rsp
    mov $1, %rax                         # Handshake success
    ret

.hs_err:
    add $128, %rsp
    xor %rax, %rax                       # Handshake failure
    ret

# ------------------------------------------------------------------------------
# x11_atom:
# Interns an X11 atom string by sending an InternAtom request (Opcode 16).
#
# Calling Convention:
#   Input:   %rdi = Pointer to null-terminated atom string
#   Output:  %eax = 32-bit Atom ID
# ------------------------------------------------------------------------------
x11_atom:
    push %rbp
    mov %rsp, %rbp
    sub $64, %rsp

    # Measure string length
    xor %rcx, %rcx
.al_loop:
    cmpb $0, (%rdi, %rcx)
    jz .al_done
    inc %rcx
    jmp .al_loop
.al_done:
    # Align length to 4 bytes: %rdx = (len + 3) & ~3
    mov %rcx, %rdx
    add $3, %rdx
    and $~3, %rdx
    # Request length in 4-byte words: 2 + (%rdx / 4)
    mov %rdx, %rax
    shr $2, %rax
    add $2, %rax
    shl $16, %rax
    or $16, %rax                         # Opcode 16 = InternAtom

    mov %rax, (%rsp)
    mov %cx, 4(%rsp)                     # Name length
    movw $0, 6(%rsp)                     # only_if_exists = False (0)

    # Copy atom string name into request body
    lea 8(%rsp), %rsi
    push %rcx
    push %rdi
    mov %rdi, %rax
    mov %rsi, %rdi
    mov %rax, %rsi
    rep movsb
    pop %rdi
    pop %rcx

    # Calculate total request length in bytes
    mov %rdx, %r8
    shr $2, %r8
    add $2, %r8
    shl $2, %r8

    # Send InternAtom request
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov %r8, %rdx
    syscall

    # Read 32-byte reply
    mov $SYS_READ, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $32, %rdx
    syscall

    mov 8(%rsp), %eax                    # 32-bit Atom ID is at offset 8
    leave
    ret

# ------------------------------------------------------------------------------
# x11_init_window:
# Creates and configures the top-level application window.
#
# Protocol Steps Executed:
#   1. Interns required atoms: WM_PROTOCOLS, WM_DELETE_WINDOW, _MOTIF_WM_HINTS, etc.
#   2. CreateWindow (Opcode 1): 420x680, parent=root, event mask=Exposure|Motion|Button|Key.
#   3. CreateGC (Opcode 55): Graphics context for framebuffer blitting.
#   4. ChangeProperty (Opcode 18): Sets WM_NAME = "Calculator".
#   5. ChangeProperty (Opcode 18): Sets WM_PROTOCOLS = [WM_DELETE_WINDOW].
#   6. Suppresses window manager titlebar & border via _MOTIF_WM_HINTS (Client-Side Decorations).
#   7. Configures physical window rounded corners via x11_set_window_shape.
#   8. MapWindow (Opcode 8): Maps window to make it visible on display.
# ------------------------------------------------------------------------------
x11_init_window:
    push %rbp
    mov %rsp, %rbp
    sub $128, %rsp

    # Intern required window manager atoms
    lea str_wm_proto(%rip), %rdi
    call x11_atom
    mov %eax, atom_wm_proto(%rip)

    lea str_wm_del(%rip), %rdi
    call x11_atom
    mov %eax, atom_wm_del(%rip)

    lea str_mwm_hints(%rip), %rdi
    call x11_atom
    mov %eax, atom_mwm(%rip)

    lea str_gtk_extents(%rip), %rdi
    call x11_atom
    mov %eax, atom_gfe(%rip)

    lea str_net_type(%rip), %rdi
    call x11_atom
    mov %eax, atom_net_type(%rip)

    lea str_net_norm(%rip), %rdi
    call x11_atom
    mov %eax, atom_net_norm(%rip)

    lea str_net_move(%rip), %rdi
    call x11_atom
    mov %eax, atom_net_move(%rip)

    # Intern size hints atoms
    lea str_wm_norm_hints(%rip), %rdi
    call x11_atom
    mov %eax, atom_norm_hints(%rip)

    lea str_wm_size_hints(%rip), %rdi
    call x11_atom
    mov %eax, atom_size_hints(%rip)

    # Open standard "cursor" font (Opcode 45, Length 5 words = 20 bytes)
    movl $0x0005002D, (%rsp)             # Opcode 45, Length 5
    mov cursor_font_id(%rip), %eax
    mov %eax, 4(%rsp)                    # Font ID
    movw $6, 8(%rsp)                     # Name length = 6
    movw $0, 10(%rsp)                    # Pad = 0
    movl $0x73727563, 12(%rsp)           # "curs"
    movl $0x0000726F, 16(%rsp)           # "or\0\0"

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $20, %rdx
    syscall

    # Create standard resizing glyph cursors
    # 1. Left/Right: XC_sb_h_double_arrow = 108
    mov cur_left_right(%rip), %edi
    mov $108, %esi
    call x11_create_cursor

    # 2. Top/Bottom: XC_sb_v_double_arrow = 116
    mov cur_top_bottom(%rip), %edi
    mov $116, %esi
    call x11_create_cursor

    # 3. Top-Left: XC_top_left_corner = 134
    mov cur_top_left(%rip), %edi
    mov $134, %esi
    call x11_create_cursor

    # 4. Top-Right: XC_top_right_corner = 136
    mov cur_top_right(%rip), %edi
    mov $136, %esi
    call x11_create_cursor

    # 5. Bottom-Left: XC_bottom_left_corner = 12
    mov cur_bot_left(%rip), %edi
    mov $12, %esi
    call x11_create_cursor

    # 6. Bottom-Right: XC_bottom_right_corner = 14
    mov cur_bot_right(%rip), %edi
    mov $14, %esi
    call x11_create_cursor

    # Query SHAPE extension once at startup
    movl $0x00040062, (%rsp)             # Opcode 98 (0x62), Length 4
    movw $5, 4(%rsp)                     # Name length = 5
    movw $0, 6(%rsp)                     # Pad
    movl $0x50414853, 8(%rsp)            # "SHAP"
    movl $0x00000045, 12(%rsp)           # "E\0\0\0"

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $16, %rdx
    syscall

    mov $SYS_READ, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $32, %rdx
    syscall

    cmpb $1, 8(%rsp)                     # Check 'present' field at offset 8
    jne .no_shape_ext
    movzbq 9(%rsp), %rax                 # Read major_opcode at offset 9
    movb %al, shape_opcode(%rip)
.no_shape_ext:

    # 1. CreateWindow (Opcode 1, length 10 words = 40 bytes)
    movl $0x000A0001, (%rsp)             # Opcode 1, Length 10
    mov win_id(%rip), %eax
    mov %eax, 4(%rsp)                    # Client Window ID
    mov root_id(%rip), %eax
    mov %eax, 8(%rsp)                    # Parent (Root Window) ID
    movl $0x00640064, 12(%rsp)           # x = 100, y = 100
    mov win_h(%rip), %edx
    shl $16, %edx
    or win_w(%rip), %edx
    mov %edx, 16(%rsp)                   # w = win_w, h = win_h
    movl $0x00010000, 20(%rsp)           # border_width = 0, class = InputOutput (1)
    movl $0, 24(%rsp)                    # visual = CopyFromParent (0)
    movl $0x00000802, 28(%rsp)           # value_mask = CWBackPixel (2) | CWEventMask (0x800)
    movl $COL_BG, 32(%rsp)               # Background pixel color
    # Event Mask: Exposure(0x8000) | PointerMotion(0x40) | ButtonPress(4) | ButtonRelease(8) | KeyPress(1) | StructureNotify(0x20000)
    movl $0x0002804D, 36(%rsp)

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $40, %rdx
    syscall

    # 2. CreateGC (Opcode 55, length 4 words = 16 bytes)
    movl $0x00040037, (%rsp)             # Opcode 55 (0x37), Length 4
    mov gc_id(%rip), %eax
    mov %eax, 4(%rsp)                    # GC ID
    mov win_id(%rip), %eax
    mov %eax, 8(%rsp)                    # Drawable (Window) ID
    movl $0, 12(%rsp)                    # Value mask = 0

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $16, %rdx
    syscall

    # 3. Set WM_NAME = "Calculator" (ChangeProperty, Opcode 18)
    movl $0x00090012, (%rsp)             # Opcode 18, Length 9
    mov win_id(%rip), %eax
    mov %eax, 4(%rsp)                    # Window ID
    movl $39, 8(%rsp)                    # Property: XA_WM_NAME (39)
    movl $31, 12(%rsp)                   # Type: XA_STRING (31)
    movl $0x000008, 16(%rsp)             # Format = 8-bit
    movl $10, 20(%rsp)                   # Length = 10 chars
    movl $0x636C6143, 24(%rsp)           # "Calc"
    movl $0x74616C75, 28(%rsp)           # "ulat"
    movl $0x0000726F, 32(%rsp)           # "or\0\0"

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $36, %rdx
    syscall

    # 4. Set WM_PROTOCOLS = [WM_DELETE_WINDOW] (ChangeProperty, Opcode 18)
    movl $0x00070012, (%rsp)             # Opcode 18, Length 7
    mov win_id(%rip), %eax
    mov %eax, 4(%rsp)
    mov atom_wm_proto(%rip), %eax
    mov %eax, 8(%rsp)                    # Property: WM_PROTOCOLS
    movl $4, 12(%rsp)                    # Type: XA_ATOM (4)
    movl $32, 16(%rsp)                   # Format = 32-bit
    movl $1, 20(%rsp)                    # Num items = 1
    mov atom_wm_del(%rip), %eax
    mov %eax, 24(%rsp)                   # Value: WM_DELETE_WINDOW

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $28, %rdx
    syscall

    # 4b. Set WM_NORMAL_HINTS (Size Hints) to enable window resizing with min/max dimensions
    mov atom_norm_hints(%rip), %eax
    test %eax, %eax
    jz .skip_size_hints
    movl $0x00180012, (%rsp)             # Opcode 18, Length 24 words = 96 bytes
    mov win_id(%rip), %edx
    mov %edx, 4(%rsp)
    mov %eax, 8(%rsp)                    # Property: WM_NORMAL_HINTS
    mov atom_size_hints(%rip), %eax
    mov %eax, 12(%rsp)                   # Type: WM_SIZE_HINTS
    movl $32, 16(%rsp)                   # Format = 32-bit
    movl $18, 20(%rsp)                   # 18 items
    movl $0x00000030, 24(%rsp)           # flags: PMinSize (16 = 0x10) | PMaxSize (32 = 0x20)
    movl $0, 28(%rsp)
    movl $0, 32(%rsp)
    mov win_w(%rip), %eax
    mov %eax, 36(%rsp)                   # width
    mov win_h(%rip), %eax
    mov %eax, 40(%rsp)                   # height
    movl $MIN_WIN_W, 44(%rsp)            # min_width = 360
    movl $MIN_WIN_H, 48(%rsp)            # min_height = 500
    movl $MAX_WIN_W, 52(%rsp)            # max_width = 1600
    movl $MAX_WIN_H, 56(%rsp)            # max_height = 1200
    movl $1, 60(%rsp)                    # width_inc = 1
    movl $1, 64(%rsp)                    # height_inc = 1
    movl $0, 68(%rsp)                    # min_aspect.x
    movl $0, 72(%rsp)                    # min_aspect.y
    movl $0, 76(%rsp)                    # max_aspect.x
    movl $0, 80(%rsp)                    # max_aspect.y
    movl $MIN_WIN_W, 84(%rsp)            # base_width = 360
    movl $MIN_WIN_H, 88(%rsp)            # base_height = 500
    movl $1, 92(%rsp)                    # win_gravity = 1

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $96, %rdx
    syscall
.skip_size_hints:

    # 4c. Set _NET_WM_WINDOW_TYPE = _NET_WM_WINDOW_TYPE_NORMAL
    mov atom_net_type(%rip), %eax
    test %eax, %eax
    jz .skip_net_type
    movl $0x00070012, (%rsp)             # Opcode 18, Length 7 words = 28 bytes
    mov win_id(%rip), %edx
    mov %edx, 4(%rsp)
    mov %eax, 8(%rsp)                    # Property: _NET_WM_WINDOW_TYPE
    movl $4, 12(%rsp)                    # Type: XA_ATOM (4)
    movl $32, 16(%rsp)                   # Format = 32-bit
    movl $1, 20(%rsp)                    # 1 item
    mov atom_net_norm(%rip), %eax
    mov %eax, 24(%rsp)                   # Value: _NET_WM_WINDOW_TYPE_NORMAL

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $28, %rdx
    syscall
.skip_net_type:

    # 5. Configure Libadwaita CSD Window (_MOTIF_WM_HINTS)
    # flags = MWM_HINTS_DECORATIONS (2), decorations = 0 (Client provides CSD)
    mov atom_mwm(%rip), %eax
    test %eax, %eax
    jz .skip_mwm
    movl $0x000B0012, (%rsp)             # Opcode 18, Length 11
    mov win_id(%rip), %edx
    mov %edx, 4(%rsp)
    mov %eax, 8(%rsp)                    # Property: _MOTIF_WM_HINTS
    mov %eax, 12(%rsp)                   # Type: _MOTIF_WM_HINTS
    movl $32, 16(%rsp)                   # Format = 32-bit
    movl $5, 20(%rsp)                    # Num items = 5
    movl $2, 24(%rsp)                    # flags = MWM_HINTS_DECORATIONS (2)
    movl $0, 28(%rsp)                    # functions = 0 (default: all allowed)
    movl $0, 32(%rsp)                    # decorations = 0 (Client provides CSD)
    movl $0, 36(%rsp)
    movl $0, 40(%rsp)

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $44, %rdx
    syscall
.skip_mwm:

    # 6. Apply Physical Window Rounded Corners via X11 Shape Extension
    call x11_set_window_shape

    # 7. MapWindow (Opcode 8, length 2 words = 8 bytes)
    movl $0x00020008, (%rsp)             # Opcode 8, Length 2
    mov win_id(%rip), %eax
    mov %eax, 4(%rsp)                    # Window ID

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $8, %rdx
    syscall

    leave
    ret

# ------------------------------------------------------------------------------
x11_set_window_shape:
    movzbq shape_opcode(%rip), %r10
    test %r10, %r10
    jz .shape_done                       # If SHAPE extension not supported, return

    push %rbp
    mov %rsp, %rbp
    sub $320, %rsp

    # ShapeRectangles Header (Minor Opcode 1, Length 70 words = 280 bytes)
    # Wire layout:
    #   Offset 0:     CARD8 major-opcode (SHAPE)
    #   Offset 1:     CARD8 minor-opcode (1 = ShapeRectangles)
    #   Offset 2-3:   CARD16 length (70 words = 280 bytes)
    #   Offset 4:     CARD8 op (0 = ShapeSet)
    #   Offset 5:     CARD8 dest-kind (0 = ShapeBounding, 1 = ShapeClip)
    #   Offset 6:     CARD8 ordering (0 = Unsorted)
    #   Offset 7:     CARD8 pad (0)
    #   Offset 8-11:  CARD32 dest-window (win_id)
    #   Offset 12-13: INT16 x-offset (0)
    #   Offset 14-15: INT16 y-offset (0)
    #   Offset 16+:   List of 33 RECTANGLEs (66 dwords = 264 bytes)
    movb %r10b, (%rsp)                   # Major opcode
    movb $1, 1(%rsp)                     # Minor opcode 1 (ShapeRectangles)
    movw $70, 2(%rsp)                    # Length in 4-byte words
    movb $0, 4(%rsp)                     # op = ShapeSet (0)
    movb $0, 5(%rsp)                     # dest_kind = ShapeBounding (0)
    movb $0, 6(%rsp)                     # ordering = Unsorted (0)
    movb $0, 7(%rsp)                     # pad = 0
    mov win_id(%rip), %eax
    mov %eax, 8(%rsp)                    # Destination window ID (offset 8)
    movw $0, 12(%rsp)                    # x_offset = 0
    movw $0, 14(%rsp)                    # y_offset = 0

    # Dynamically build 33 clipping rectangles at offset 16(%rsp) matching win_w & win_h
    lea 16(%rsp), %rdi
    lea corner_insets(%rip), %rsi

    # Top 16 rows (rows 0..15)
    xor %rcx, %rcx
.sr_top_loop:
    movzwl (%rsi, %rcx, 2), %eax         # %eax = inset
    movw %ax, (%rdi)                     # x = inset
    movw %cx, 2(%rdi)                    # y = i
    mov win_w(%rip), %edx
    sub %eax, %edx
    sub %eax, %edx                       # w = win_w - 2 * inset
    movw %dx, 4(%rdi)
    movw $1, 6(%rdi)                     # h = 1
    add $8, %rdi
    inc %rcx
    cmp $16, %rcx
    jl .sr_top_loop

    # Middle rectangle (index 16)
    movw $0, (%rdi)                      # x = 0
    movw $16, 2(%rdi)                    # y = 16
    mov win_w(%rip), %ax
    movw %ax, 4(%rdi)                    # w = win_w
    mov win_h(%rip), %ax
    sub $32, %ax                         # h = win_h - 32
    movw %ax, 6(%rdi)
    add $8, %rdi

    # Bottom 16 rows (rows 17..32)
    xor %rcx, %rcx
.sr_bot_loop:
    mov $15, %rax
    sub %rcx, %rax                       # 15 - i
    movzwl (%rsi, %rax, 2), %eax         # inset
    movw %ax, (%rdi)                     # x = inset
    mov win_h(%rip), %edx
    sub $16, %edx
    add %ecx, %edx                       # y = win_h - 16 + i
    movw %dx, 2(%rdi)
    mov win_w(%rip), %edx
    sub %eax, %edx
    sub %eax, %edx                       # w = win_w - 2 * inset
    movw %dx, 4(%rdi)
    movw $1, 6(%rdi)                     # h = 1
    add $8, %rdi
    inc %rcx
    cmp $16, %rcx
    jl .sr_bot_loop

    # Send ShapeRectangles request for ShapeBounding (dest_kind = 0)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $280, %rdx
    syscall

    # Also apply ShapeClip (dest_kind = 1) so client clipping matches bounding
    movb $1, 5(%rsp)                     # dest_kind = ShapeClip (1)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $280, %rdx
    syscall

    leave
.shape_done:
    ret

# ------------------------------------------------------------------------------
x11_blit_fb:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13
    push %r14
    push %rbx
    sub $48, %rsp

    xor %r12d, %r12d                     # %r12d = current starting row (y)
.blit_loop:
    cmp win_h(%rip), %r12d
    jge .blit_done

    # Dynamic slice row count: rows = min(32, 60000 / win_w), at least 4
    mov $60000, %eax
    xor %edx, %edx
    mov win_w(%rip), %ecx
    test %ecx, %ecx
    jle .blit_done
    div %ecx
    cmp $32, %eax
    jle .b_r_ok
    mov $32, %eax
.b_r_ok:
    cmp $4, %eax
    jge .b_min_ok
    mov $4, %eax
.b_min_ok:
    mov %eax, %r13d                      # %r13d = rows in this slice

    mov win_h(%rip), %eax
    sub %r12d, %eax
    cmp %r13d, %eax
    cmovl %eax, %r13d                    # Clamp to remaining window height

    # Pixel count for this slice = win_w * chunk_rows
    mov win_w(%rip), %eax
    imul %r13d, %eax
    mov %eax, %ebx                       # %ebx = pixel count in chunk

    # Request word length: 6 header words + pixel count
    lea 6(%rbx), %eax

    # PutImage Request Header (Opcode 72 = 0x48, format 2 = ZPixmap)
    shl $16, %eax
    or $0x0248, %eax
    mov %eax, (%rsp)                     # Opcode 72, Format 2, Length
    mov win_id(%rip), %eax
    mov %eax, 4(%rsp)                    # Destination Drawable ID
    mov gc_id(%rip), %eax
    mov %eax, 8(%rsp)                    # GC ID
    mov win_w(%rip), %ax
    movw %ax, 12(%rsp)                   # Width = win_w
    movw %r13w, 14(%rsp)                 # Height = chunk_rows
    movw $0, 16(%rsp)                    # dst_x = 0
    movw %r12w, 18(%rsp)                 # dst_y = current row
    movb $0, 20(%rsp)                    # left_pad = 0
    movb $24, 21(%rsp)                   # depth = 24
    movw $0, 22(%rsp)                    # pad

    # Send PutImage 24-byte request header
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $24, %rdx
    syscall

    # Stream pixel payload directly from framebuffer with stride win_w * 4
    mov %r12d, %eax
    imul win_w(%rip), %eax
    shl $2, %rax
    add fb_ptr(%rip), %rax
    mov %rax, %rsi                       # %rsi = chunk source memory address

    # Exact byte length = pixel_count * 4
    mov %ebx, %eax
    shl $2, %rax
    mov %rax, %rdx                       # %rdx = chunk byte length

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    syscall

    add %r13d, %r12d                     # Advance to next slice
    jmp .blit_loop

.blit_done:
    add $48, %rsp
    pop %rbx
    pop %r14
    pop %r13
    pop %r12
    leave
    ret

# ------------------------------------------------------------------------------
x11_start_drag:
# Triggers native window movement via EWMH _NET_WM_MOVERESIZE ClientMessage.
# Sent when the user clicks and drags the custom Libadwaita HeaderBar.
# ------------------------------------------------------------------------------
x11_start_drag:
    mov atom_net_move(%rip), %eax
    test %eax, %eax
    jz .drag_ret

    sub $64, %rsp
    # SendEvent Request (Opcode 25 = 0x19, length 11 words = 44 bytes)
    movl $0x000B0019, (%rsp)
    mov root_id(%rip), %eax
    mov %eax, 4(%rsp)                    # Destination: Root Window
    movl $0x00180000, 8(%rsp)            # Event mask = SubstructureRedirect | SubstructureNotify

    # ClientMessage Event Body (32 bytes)
    lea 12(%rsp), %rdi
    movb $33, (%rdi)                     # Event code 33 = ClientMessage
    movb $32, 1(%rdi)                    # Format = 32-bit
    movw $0, 2(%rdi)
    mov win_id(%rip), %eax
    mov %eax, 4(%rdi)                    # Subject window
    mov atom_net_move(%rip), %eax
    mov %eax, 8(%rdi)                    # Message type: _NET_WM_MOVERESIZE
    # Mouse root coordinates from trigger event
    movswl ev_packet+20(%rip), %eax
    mov %eax, 12(%rdi)                   # root_x
    movswl ev_packet+22(%rip), %eax
    mov %eax, 16(%rdi)                   # root_y
    movl $8, 20(%rdi)                    # Action: _NET_WM_MOVERESIZE_MOVE (8)
    movl $1, 24(%rdi)                    # Button 1
    movl $1, 28(%rdi)                    # Source indication = Normal application

    # Send SendEvent request
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $44, %rdx
    syscall
    add $64, %rsp
.drag_ret:
    ret

# ------------------------------------------------------------------------------
# x11_create_cursor:
# Inputs: %edi = cursor ID (cid), %esi = glyph index (CARD16)
# ------------------------------------------------------------------------------
x11_create_cursor:
    sub $48, %rsp
    movl $0x0008005E, (%rsp)             # Opcode 94 (CreateGlyphCursor), Length 8 words = 32 bytes
    mov %edi, 4(%rsp)                    # cid
    mov cursor_font_id(%rip), %eax
    mov %eax, 8(%rsp)                    # source-font
    mov %eax, 12(%rsp)                   # mask-font
    movw %si, 16(%rsp)                   # source-char = glyph
    inc %si
    movw %si, 18(%rsp)                   # mask-char = glyph + 1
    # fore-color: white (0xFFFF, 0xFFFF, 0xFFFF)
    movw $0xFFFF, 20(%rsp)
    movw $0xFFFF, 22(%rsp)
    movw $0xFFFF, 24(%rsp)
    # back-color: black (0x0000, 0x0000, 0x0000)
    movw $0x0000, 26(%rsp)
    movw $0x0000, 28(%rsp)
    movw $0x0000, 30(%rsp)

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $32, %rdx
    syscall
    add $48, %rsp
    ret

# ------------------------------------------------------------------------------
# x11_set_cursor:
# Inputs: %edi = cursor ID (0 for default arrow pointer)
# ------------------------------------------------------------------------------
x11_set_cursor:
    sub $32, %rsp
    movl $0x00040002, (%rsp)             # ChangeWindowAttributes (Opcode 2), Length 4 words = 16 bytes
    mov win_id(%rip), %eax
    mov %eax, 4(%rsp)                    # Destination Window ID
    movl $0x00004000, 8(%rsp)            # Value mask: CWCursor (0x4000)
    mov %edi, 12(%rsp)                   # Cursor ID (or 0 = None)

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $16, %rdx
    syscall
    add $32, %rsp
    ret

# ------------------------------------------------------------------------------
# x11_update_motion_cursor:
# Checks pointer position (%ecx = x, %edx = y) against window edges/corners
# and sets the appropriate resize double-arrow cursor or standard pointer.
# ------------------------------------------------------------------------------
# update_motion_cursor:
# Determines cursor kind (0=default, 1=ew, 2=ns, 3=nw, 4=ne, 5=sw, 6=se)
# from (%ecx = x, %edx = y) and dispatches to X11 or Wayland cursor backend.
x11_update_motion_cursor:
    push %rbx
    xor %ebx, %ebx                       # Default: %ebx = 0 (standard pointer)

    # 1. Bottom zone: y >= win_h - 20
    mov win_h(%rip), %eax
    sub $20, %eax
    cmp %eax, %edx
    jl .umc_chk_top

    # In bottom 20px
    cmp $20, %ecx
    jl .umc_bot_left                     # x < 20 -> bottom-left corner
    mov win_w(%rip), %eax
    sub $20, %eax
    cmp %eax, %ecx
    jge .umc_bot_right                   # x >= win_w - 20 -> bottom-right corner
    mov $2, %ebx                         # middle bottom -> vertical resize
    jmp .umc_apply

.umc_bot_left:
    mov $5, %ebx
    jmp .umc_apply

.umc_bot_right:
    mov $6, %ebx
    jmp .umc_apply

.umc_chk_top:
    # 2. Top zone: y < 8
    cmp $8, %edx
    jge .umc_chk_sides

    # Check if over header buttons:
    # Menu button: x in 8..44
    cmp $8, %ecx
    jl .umc_top_left_or_edge
    cmp $44, %ecx
    jle .umc_apply                       # Over menu button -> default cursor

    # Close button: x in win_w-48..win_w-12
    mov win_w(%rip), %eax
    sub $48, %eax
    cmp %eax, %ecx
    jl .umc_top_edge
    add $36, %eax
    cmp %eax, %ecx
    jle .umc_apply                       # Over close button -> default cursor

    # Top-right corner: x >= win_w - 12
    mov $4, %ebx
    jmp .umc_apply

.umc_top_left_or_edge:
    cmp $6, %ecx
    jl .umc_top_left
    mov $2, %ebx
    jmp .umc_apply
.umc_top_left:
    mov $3, %ebx
    jmp .umc_apply

.umc_top_edge:
    mov $2, %ebx
    jmp .umc_apply

.umc_chk_sides:
    # 3. Left border: x < 12
    cmp $12, %ecx
    jge .umc_chk_right
    mov $1, %ebx
    jmp .umc_apply

.umc_chk_right:
    # 4. Right border: x >= win_w - 12
    mov win_w(%rip), %eax
    sub $12, %eax
    cmp %eax, %ecx
    jl .umc_apply                        # Inside window body -> default cursor
    mov $1, %ebx

.umc_apply:
    cmp active_cursor(%rip), %ebx
    je .umc_done
    mov %ebx, active_cursor(%rip)
    cmpl $0, is_wayland(%rip)
    jne .umc_wl

    # Map kind (0..6) -> X11 cursor ID
    xor %edi, %edi
    test %ebx, %ebx
    jz .umc_x11_call
    cmp $1, %ebx; cmove cur_left_right(%rip), %edi
    cmp $2, %ebx; cmove cur_top_bottom(%rip), %edi
    cmp $3, %ebx; cmove cur_top_left(%rip), %edi
    cmp $4, %ebx; cmove cur_top_right(%rip), %edi
    cmp $5, %ebx; cmove cur_bot_left(%rip), %edi
    cmp $6, %ebx; cmove cur_bot_right(%rip), %edi
.umc_x11_call:
    call x11_set_cursor
    jmp .umc_done

.umc_wl:
    mov %ebx, %edi
    call wl_set_cursor_kind

.umc_done:
    pop %rbx
    ret

# Unified window drag/resize dispatchers (X11 or Wayland)
start_drag:
    cmpl $0, is_wayland(%rip)
    jne wl_start_drag
    jmp x11_start_drag

start_resize:
    cmpl $0, is_wayland(%rip)
    jne wl_start_resize
    jmp x11_start_resize

# ------------------------------------------------------------------------------
# x11_start_resize:
# Triggers native window resizing via EWMH _NET_WM_MOVERESIZE ClientMessage.
# Calling Convention: %edi = direction (0..7)
# ------------------------------------------------------------------------------
x11_start_resize:
    mov atom_net_move(%rip), %eax
    test %eax, %eax
    jz .resize_ret

    sub $64, %rsp
    movl $0x000B0019, (%rsp)             # SendEvent (Opcode 25), Length 11
    mov root_id(%rip), %eax
    mov %eax, 4(%rsp)                    # Destination: Root Window
    movl $0x00180000, 8(%rsp)            # SubstructureRedirect | SubstructureNotify

    # ClientMessage Event Body (32 bytes)
    lea 12(%rsp), %rsi
    movb $33, (%rsi)                     # ClientMessage (33)
    movb $32, 1(%rsi)                    # Format 32-bit
    movw $0, 2(%rsi)
    mov win_id(%rip), %eax
    mov %eax, 4(%rsi)                    # Subject window
    mov atom_net_move(%rip), %eax
    mov %eax, 8(%rsi)                    # Message type: _NET_WM_MOVERESIZE
    movswl ev_packet+20(%rip), %eax
    mov %eax, 12(%rsi)                   # root_x
    movswl ev_packet+22(%rip), %eax
    mov %eax, 16(%rsi)                   # root_y
    mov %edi, 20(%rsi)                   # Action: resize direction (0..7)
    movl $1, 24(%rsi)                    # Button 1
    movl $1, 28(%rsi)                    # Source indication = Normal application

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $44, %rdx
    syscall
    add $64, %rsp
.resize_ret:
    ret

# ==============================================================================
# Graphics Rendering Engine
# ==============================================================================

# ------------------------------------------------------------------------------
# draw_rect:
# Draws a solid filled rectangle into the 32-bit ARGB framebuffer.
#
# Calling Convention:
#   Inputs: %edi = x, %esi = y, %edx = width, %ecx = height, %r8d = color
#   Scratch: %rax, %rcx, %rdi
# ------------------------------------------------------------------------------
draw_rect:
    push %r12
    push %r13
    push %r14
    mov %edi, %r12d                      # %r12d = x
    mov %esi, %r13d                      # %r13d = current y
    mov %edx, %r14d                      # %r14d = width
.dr_loop:
    test %ecx, %ecx
    jle .dr_done
    push %rcx
    # Calculate row start: fb_ptr + 4 * (y * WIN_W + x)
    mov %r13d, %eax
    imul win_w(%rip), %eax
    add %r12d, %eax
    shl $2, %rax
    add fb_ptr(%rip), %rax
    mov %rax, %rdi
    mov %r8d, %eax                       # %eax = 32-bit fill color
    mov %r14d, %ecx                      # %ecx = number of pixels
    rep stosl                            # Fast fill dwords
    pop %rcx
    inc %r13d
    dec %ecx
    jmp .dr_loop
.dr_done:
    pop %r14
    pop %r13
    pop %r12
    ret

# ------------------------------------------------------------------------------
# blend_pixel:
# Fixed-point alpha blender for 32-bit ARGB/XRGB pixels.
# Computes: Out = Bg + (((Fg - Bg) * alpha + 128) >> 8) per color channel.
#
# Calling Convention:
#   Inputs:  %edi = background color (0x00RRGGBB)
#            %esi = foreground color (0x00RRGGBB)
#            %edx = alpha coverage  (0..255)
#   Output:  %eax = blended color   (0x00RRGGBB)
#   Scratch: %ecx, %r8d
# ------------------------------------------------------------------------------
blend_pixel:
    test %edx, %edx
    jle .bp_ret_bg
    cmp $255, %edx
    jge .bp_ret_fg

    # Red channel
    mov %edi, %eax
    shr $16, %eax
    and $0xFF, %eax                      # bg_r
    mov %esi, %ecx
    shr $16, %ecx
    and $0xFF, %ecx                      # fg_r
    sub %eax, %ecx                       # fg_r - bg_r
    imul %edx, %ecx                      # (fg_r - bg_r) * alpha
    add $128, %ecx
    sar $8, %ecx
    add %ecx, %eax                       # blended r
    shl $16, %eax
    mov %eax, %r8d                       # r8d = r << 16

    # Green channel
    mov %edi, %eax
    shr $8, %eax
    and $0xFF, %eax                      # bg_g
    mov %esi, %ecx
    shr $8, %ecx
    and $0xFF, %ecx                      # fg_g
    sub %eax, %ecx                       # fg_g - bg_g
    imul %edx, %ecx                      # (fg_g - bg_g) * alpha
    add $128, %ecx
    sar $8, %ecx
    add %ecx, %eax                       # blended g
    shl $8, %eax
    or %eax, %r8d                        # r8d |= g << 8

    # Blue channel
    mov %edi, %eax
    and $0xFF, %eax                      # bg_b
    mov %esi, %ecx
    and $0xFF, %ecx                      # fg_b
    sub %eax, %ecx                       # fg_b - bg_b
    imul %edx, %ecx                      # (fg_b - bg_b) * alpha
    add $128, %ecx
    sar $8, %ecx
    add %ecx, %eax                       # blended b
    or %r8d, %eax                        # eax = blended color
    ret

.bp_ret_bg:
    mov %edi, %eax
    ret
.bp_ret_fg:
    mov %esi, %eax
    ret

# ------------------------------------------------------------------------------
# draw_squircle:
# Rasterizes a rounded rectangle with circular corners of radius 'r' and a 1px border.
# Applies 2x2 subpixel supersampling (SSAA) on curved corner boundaries for
# ultra-smooth anti-aliasing against any background.
#
# Calling Convention:
#   Inputs: %edi = x, %esi = y, %edx = width, %ecx = height
#           %r8d = fill_color, %r9d = border_color
#           16(%rbp) = corner radius (passed on stack)
# ------------------------------------------------------------------------------
draw_squircle:
    push %rbp
    mov %rsp, %rbp
    sub $112, %rsp
    mov %r12, -8(%rbp)                   # Callee-saved register storage
    mov %r13, -16(%rbp)
    mov %r14, -24(%rbp)
    mov %r15, -32(%rbp)
    mov %rbx, -40(%rbp)

    mov %edi, %r12d                      # %r12d = x
    mov %esi, %r13d                      # %r13d = y
    mov %edx, %r14d                      # %r14d = w
    mov %ecx, %r15d                      # %r15d = h
    mov 16(%rbp), %ebx                   # %ebx  = radius r

    mov %r8d, -48(%rbp)                  # Local: fill color
    mov %r9d, -56(%rbp)                  # Local: border color

    test %r14d, %r14d
    jle .sq_done
    test %r15d, %r15d
    jle .sq_done

    test %ebx, %ebx
    jle .sq_fallback                     # If r <= 0, fallback to draw_rect

    # Clamp radius to min(w / 2, h / 2)
    mov %r14d, %eax
    shr $1, %eax
    cmp %eax, %ebx
    cmovg %eax, %ebx
    mov %r15d, %eax
    shr $1, %eax
    cmp %eax, %ebx
    cmovg %eax, %ebx

    # Compute outer squared threshold: R_out_sq = 16 * r * r
    mov %ebx, %eax
    imul %ebx, %eax
    shl $4, %eax
    mov %eax, -64(%rbp)

    # Compute inner squared threshold: R_in_sq = 16 * (r - 1)^2
    lea -1(%ebx), %eax
    test %eax, %eax
    jle .sq_no_rin
    imul %eax, %eax
    shl $4, %eax
    jmp .sq_store_rin
.sq_no_rin:
    xor %eax, %eax
.sq_store_rin:
    mov %eax, -72(%rbp)

    movl $0, -80(%rbp)                   # py = 0
.sq_row_loop:
    mov -80(%rbp), %eax
    cmp %r15d, %eax
    jge .sq_done

    mov %r13d, %edx
    add %eax, %edx                       # screen_y = y + py
    cmp win_h(%rip), %edx
    jge .sq_row_next
    test %edx, %edx
    jl .sq_row_next

    # Calculate corner distance qy:
    # If py < r: qy = r - 1 - py
    # Else if py >= h - r: qy = py - (h - r)
    # Else: qy = -1
    mov $-1, %ecx
    cmp %ebx, %eax
    jge .sq_chk_by
    mov %ebx, %ecx
    sub $1, %ecx
    sub %eax, %ecx
    jmp .sq_got_qy
.sq_chk_by:
    mov %r15d, %esi
    sub %ebx, %esi                       # h - r
    cmp %esi, %eax
    jl .sq_got_qy
    mov %eax, %ecx
    sub %esi, %ecx                       # py - (h - r)
.sq_got_qy:
    mov %ecx, -88(%rbp)                  # Store qy

    # Base framebuffer pointer for this row: fb_ptr + 4 * (screen_y * win_w + x)
    imul win_w(%rip), %edx
    add %r12d, %edx
    shl $2, %rdx
    add fb_ptr(%rip), %rdx
    mov %rdx, -104(%rbp)                 # Store pixel pointer

    movl $0, -96(%rbp)                   # px = 0
.sq_col_loop:
    mov -96(%rbp), %eax
    cmp %r14d, %eax
    jge .sq_row_next

    mov %r12d, %edx
    add %eax, %edx                       # screen_x = x + px
    cmp win_w(%rip), %edx
    jge .sq_col_next
    test %edx, %edx
    jl .sq_col_next

    # Calculate corner distance qx:
    # If px < r: qx = r - 1 - px
    # Else if px >= w - r: qx = px - (w - r)
    # Else: qx = -1
    mov $-1, %ecx
    cmp %ebx, %eax
    jge .sq_chk_rx
    mov %ebx, %ecx
    sub $1, %ecx
    sub %eax, %ecx
    jmp .sq_got_qx
.sq_chk_rx:
    mov %r14d, %esi
    sub %ebx, %esi                       # w - r
    cmp %esi, %eax
    jl .sq_got_qx
    mov %eax, %ecx
    sub %esi, %ecx                       # px - (w - r)
.sq_got_qx:
    # Corner check: both qx >= 0 and qy >= 0
    test %ecx, %ecx
    jl .sq_straight
    cmpl $0, -88(%rbp)
    jl .sq_straight

    # Subsampling in corner: test 4 subpixel sample coordinates
    # x0 = 4*qx + 1, x1 = 4*qx + 3
    # y0 = 4*qy + 1, y1 = 4*qy + 3
    lea 1(,%rcx,4), %esi                 # x0
    imul %esi, %esi                      # sx0 = x0^2
    lea 3(,%rcx,4), %edi                 # x1
    imul %edi, %edi                      # sx1 = x1^2

    mov -88(%rbp), %ecx                  # qy
    lea 1(,%rcx,4), %edx                 # y0
    imul %edx, %edx                      # sy0 = y0^2
    lea 3(,%rcx,4), %ecx                 # y1
    imul %ecx, %ecx                      # sy1 = y1^2

    # d00 = sx0 + sy0, d10 = sx1 + sy0, d01 = sx0 + sy1, d11 = sx1 + sy1
    lea (%rsi, %rdx), %r8d               # d00
    lea (%rdi, %rdx), %r9d               # d10
    lea (%rsi, %rcx), %r10d              # d01
    lea (%rdi, %rcx), %r11d              # d11

    # Count N_out (how many subpixels <= R_out_sq)
    mov -64(%rbp), %eax                  # R_out_sq
    xor %ecx, %ecx
    cmp %eax, %r8d
    jg 1f
    inc %ecx
1:  cmp %eax, %r9d
    jg 2f
    inc %ecx
2:  cmp %eax, %r10d
    jg 3f
    inc %ecx
3:  cmp %eax, %r11d
    jg 4f
    inc %ecx
4:
    test %ecx, %ecx
    jz .sq_col_next                      # N_out == 0: outside corner, transparent

    cmp $4, %ecx
    je .sq_eval_inner                    # N_out == 4: fully within outer radius

    # Boundary antialiasing: alpha = N_out * 64
    shl $6, %ecx
    mov -104(%rbp), %rax
    mov (%rax), %edi                     # bg = *pixel
    mov -56(%rbp), %esi                  # fg = border_color
    mov %ecx, %edx                       # alpha
    call blend_pixel
    mov -104(%rbp), %rdx
    mov %eax, (%rdx)
    jmp .sq_col_next

.sq_eval_inner:
    # If border_color == fill_color, write fill directly
    mov -56(%rbp), %eax
    cmp -48(%rbp), %eax
    je .sq_write_fill

    # Count N_in (how many subpixels <= R_in_sq)
    mov -72(%rbp), %eax                  # R_in_sq
    xor %ecx, %ecx
    cmp %eax, %r8d
    jg 1f
    inc %ecx
1:  cmp %eax, %r9d
    jg 2f
    inc %ecx
2:  cmp %eax, %r10d
    jg 3f
    inc %ecx
3:  cmp %eax, %r11d
    jg 4f
    inc %ecx
4:
    cmp $4, %ecx
    je .sq_write_fill                    # N_in == 4: pure fill
    test %ecx, %ecx
    jz .sq_write_border                  # N_in == 0: pure border

    # Inner transition antialiasing (N_in in 1..3)
    shl $6, %ecx
    mov -56(%rbp), %edi                  # bg = border_color
    mov -48(%rbp), %esi                  # fg = fill_color
    mov %ecx, %edx                       # alpha
    call blend_pixel
    mov -104(%rbp), %rdx
    mov %eax, (%rdx)
    jmp .sq_col_next

.sq_straight:
    # Straight segment border check (outer 1px perimeter)
    mov -96(%rbp), %eax                  # px
    test %eax, %eax
    jz .sq_write_border
    mov %r14d, %edx
    dec %edx
    cmp %edx, %eax                       # px == w - 1
    je .sq_write_border

    mov -80(%rbp), %eax                  # py
    test %eax, %eax
    jz .sq_write_border
    mov %r15d, %edx
    dec %edx
    cmp %edx, %eax                       # py == h - 1
    je .sq_write_border

.sq_write_fill:
    mov -48(%rbp), %eax
    mov -104(%rbp), %rdx
    mov %eax, (%rdx)
    jmp .sq_col_next

.sq_write_border:
    mov -56(%rbp), %eax
    mov -104(%rbp), %rdx
    mov %eax, (%rdx)

.sq_col_next:
    addq $4, -104(%rbp)
    incl -96(%rbp)
    jmp .sq_col_loop

.sq_row_next:
    incl -80(%rbp)
    jmp .sq_row_loop

.sq_fallback:
    mov %r12d, %edi
    mov %r13d, %esi
    mov %r14d, %edx
    mov %r15d, %ecx
    mov -48(%rbp), %r8d
    call draw_rect

.sq_done:
    mov -8(%rbp), %r12
    mov -16(%rbp), %r13
    mov -24(%rbp), %r14
    mov -32(%rbp), %r15
    mov -40(%rbp), %rbx
    leave
    ret

# ------------------------------------------------------------------------------
# draw_glyph:
# Renders an anti-aliased font glyph into the framebuffer with pixel subsampling.
#
# Calling Convention:
#   Inputs: %edi = x, %esi = y, %edx = glyph_id/ascii, %r8d = color, %r9d = scale
#
# Features:
#   - 16x32 native anti-aliased typography stored with 8-bit alpha coverage.
#   - Scale 2: Direct 16x32 anti-aliased glyph blit with per-pixel alpha blending.
#   - Scale 1: 2x2 box subsampling filter downsampling 16x32 to 8x16 with fractional
#              coverage alpha blending.
#   - Boundary clipping: guarantees no pixel writes outside [0..WIN_W-1, 0..WIN_H-1].
# ------------------------------------------------------------------------------
draw_glyph:
    push %rbp
    mov %rsp, %rbp
    sub $80, %rsp
    mov %r12, -8(%rbp)                   # Callee-saved register storage
    mov %r13, -16(%rbp)
    mov %r14, -24(%rbp)
    mov %r15, -32(%rbp)
    mov %rbx, -40(%rbp)

    mov %edi, %r12d                      # %r12d = x
    mov %esi, %r13d                      # %r13d = y
    mov %r8d, -48(%rbp)                  # Local: color
    mov %r9d, -56(%rbp)                  # Local: integer scale

    # Validate glyph ID: font covers glyphs 32 to 136 (105 glyphs total)
    sub $32, %edx
    cmp $105, %edx
    ja .dg_ret

    # Glyph data offset = glyph_index * 512 bytes (512 = 16 * 32 bytes)
    shl $9, %rdx
    lea font_data(%rip), %r14
    add %rdx, %r14                       # %r14 = pointer to 512-byte glyph bitmap

    cmpl $2, -56(%rbp)
    je .dg_scale2
    cmpl $3, -56(%rbp)
    je .dg_scale3

    # Scale 1: 8 columns x 16 rows with 2x2 box subsampling
    movl $0, -80(%rbp)                   # gy = 0
.dg_s1_row_loop:
    mov -80(%rbp), %eax
    cmp $16, %eax
    jge .dg_ret

    mov %r13d, %edx
    add %eax, %edx                       # py = y + gy
    cmp win_h(%rip), %edx
    jge .dg_s1_row_next
    test %edx, %edx
    jl .dg_s1_row_next

    # Row framebuffer base: fb_ptr + 4 * (py * win_w + x)
    imul win_w(%rip), %edx
    add %r12d, %edx
    shl $2, %rdx
    add fb_ptr(%rip), %rdx
    mov %rdx, -72(%rbp)                  # pixel_ptr

    movl $0, -64(%rbp)                   # gx = 0
.dg_s1_col_loop:
    mov -64(%rbp), %eax
    cmp $8, %eax
    jge .dg_s1_row_next

    mov %r12d, %edx
    add %eax, %edx                       # px = x + gx
    cmp win_w(%rip), %edx
    jge .dg_s1_col_next
    test %edx, %edx
    jl .dg_s1_col_next

    # 2x2 subsampling filter:
    # row0 = gy * 2, col0 = gx * 2 -> offset = (gy * 2) * 16 + gx * 2 = gy * 32 + gx * 2
    mov -80(%rbp), %ecx                  # gy
    shl $5, %ecx                         # gy * 32
    mov -64(%rbp), %edx                  # gx
    shl $1, %edx                         # gx * 2
    add %edx, %ecx                       # offset

    movzbl (%r14, %rcx), %eax            # a00
    movzbl 1(%r14, %rcx), %edx           # a10
    add %edx, %eax
    movzbl 16(%r14, %rcx), %edx          # a01
    add %edx, %eax
    movzbl 17(%r14, %rcx), %edx          # a11
    add %edx, %eax
    add $2, %eax
    shr $2, %eax                         # alpha in 0..255

    test %eax, %eax
    jz .dg_s1_col_next

    cmp $255, %eax
    je .dg_s1_solid

    # Fractional alpha blending with background
    mov -72(%rbp), %rdx
    mov (%rdx), %edi                     # bg
    mov -48(%rbp), %esi                  # fg = color
    mov %eax, %edx                       # alpha
    call blend_pixel
    mov -72(%rbp), %rdx
    mov %eax, (%rdx)
    jmp .dg_s1_col_next

.dg_s1_solid:
    mov -48(%rbp), %eax
    mov -72(%rbp), %rdx
    mov %eax, (%rdx)

.dg_s1_col_next:
    addq $4, -72(%rbp)
    incl -64(%rbp)
    jmp .dg_s1_col_loop

.dg_s1_row_next:
    incl -80(%rbp)
    jmp .dg_s1_row_loop

    # Scale 2: 16 columns x 32 rows direct anti-aliased glyph
.dg_scale2:
    movl $0, -80(%rbp)                   # gy = 0
.dg_s2_row_loop:
    mov -80(%rbp), %eax
    cmp $32, %eax
    jge .dg_ret

    mov %r13d, %edx
    add %eax, %edx                       # py = y + gy
    cmp win_h(%rip), %edx
    jge .dg_s2_row_next
    test %edx, %edx
    jl .dg_s2_row_next

    imul win_w(%rip), %edx
    add %r12d, %edx
    shl $2, %rdx
    add fb_ptr(%rip), %rdx
    mov %rdx, -72(%rbp)                  # pixel_ptr

    movl $0, -64(%rbp)                   # gx = 0
.dg_s2_col_loop:
    mov -64(%rbp), %eax
    cmp $16, %eax
    jge .dg_s2_row_next

    mov %r12d, %edx
    add %eax, %edx                       # px = x + gx
    cmp win_w(%rip), %edx
    jge .dg_s2_col_next
    test %edx, %edx
    jl .dg_s2_col_next

    # Offset in 16x32 font: gy * 16 + gx
    mov -80(%rbp), %ecx
    shl $4, %ecx
    add -64(%rbp), %ecx
    movzbq (%r14, %rcx), %rax            # alpha

    test %eax, %eax
    jz .dg_s2_col_next

    cmp $255, %eax
    je .dg_s2_solid

    mov -72(%rbp), %rdx
    mov (%rdx), %edi                     # bg
    mov -48(%rbp), %esi                  # fg = color
    mov %eax, %edx                       # alpha
    call blend_pixel
    mov -72(%rbp), %rdx
    mov %eax, (%rdx)
    jmp .dg_s2_col_next

.dg_s2_solid:
    mov -48(%rbp), %eax
    mov -72(%rbp), %rdx
    mov %eax, (%rdx)

.dg_s2_col_next:
    addq $4, -72(%rbp)
    incl -64(%rbp)
    jmp .dg_s2_col_loop

.dg_s2_row_next:
    incl -80(%rbp)
    jmp .dg_s2_row_loop


    # Scale 3: 24 columns x 48 rows enlarged anti-aliased glyph
.dg_scale3:
    movl $0, -80(%rbp)                   # gy = 0
.dg_s3_row_loop:
    mov -80(%rbp), %eax
    cmp $48, %eax
    jge .dg_ret

    mov %r13d, %edx
    add %eax, %edx                       # py = y + gy
    cmp win_h(%rip), %edx
    jge .dg_s3_row_next
    test %edx, %edx
    jl .dg_s3_row_next

    imul win_w(%rip), %edx
    add %r12d, %edx
    shl $2, %rdx
    add fb_ptr(%rip), %rdx
    mov %rdx, -72(%rbp)                  # pixel_ptr

    movl $0, -64(%rbp)                   # gx = 0
.dg_s3_col_loop:
    mov -64(%rbp), %eax
    cmp $24, %eax
    jge .dg_s3_row_next

    mov %r12d, %edx
    add %eax, %edx                       # px = x + gx
    cmp win_w(%rip), %edx
    jge .dg_s3_col_next
    test %edx, %edx
    jl .dg_s3_col_next

    # sy = (gy * 2) / 3
    mov -80(%rbp), %eax
    shl $1, %eax
    xor %edx, %edx
    mov $3, %ecx
    div %ecx
    shl $4, %eax                         # sy * 16

    # sx = (gx * 2) / 3
    mov -64(%rbp), %ecx
    shl $1, %ecx
    mov %eax, -44(%rbp)                  # save sy*16
    mov %ecx, %eax
    xor %edx, %edx
    mov $3, %ecx
    div %ecx
    add -44(%rbp), %eax                  # offset = sy*16 + sx

    movzbq (%r14, %rax), %rax

    test %eax, %eax
    jz .dg_s3_col_next

    cmp $255, %eax
    je .dg_s3_solid

    mov -72(%rbp), %rdx
    mov (%rdx), %edi                     # bg
    mov -48(%rbp), %esi                  # fg = color
    mov %eax, %edx                       # alpha
    call blend_pixel
    mov -72(%rbp), %rdx
    mov %eax, (%rdx)
    jmp .dg_s3_col_next

.dg_s3_solid:
    mov -48(%rbp), %eax
    mov -72(%rbp), %rdx
    mov %eax, (%rdx)

.dg_s3_col_next:
    addq $4, -72(%rbp)
    incl -64(%rbp)
    jmp .dg_s3_col_loop

.dg_s3_row_next:
    incl -80(%rbp)
    jmp .dg_s3_row_loop

.dg_ret:
    mov -8(%rbp), %r12
    mov -16(%rbp), %r13
    mov -24(%rbp), %r14
    mov -32(%rbp), %r15
    mov -40(%rbp), %rbx
    leave
    ret

# ------------------------------------------------------------------------------
# draw_string:
# Renders a null-terminated ASCII string into the framebuffer.
#
# Calling Convention:
#   Inputs: %edi = x, %esi = y, %rdx = string_ptr, %r8d = color, %r9d = scale
# ------------------------------------------------------------------------------
draw_string:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13
    push %r14
    push %r15
    push %rbx

    mov %edi, %r12d                      # %r12d = current x
    mov %esi, %r13d                      # %r13d = current y
    mov %rdx, %r14                       # %r14  = string pointer
    mov %r8d, %ebx                       # %ebx  = color
    mov %r9d, %r15d                      # %r15d = scale

.ds_loop:
    movzbq (%r14), %rdx                  # Read next character
    test %dl, %dl
    jz .ds_done

    mov %r12d, %edi
    mov %r13d, %esi
    mov %ebx, %r8d
    mov %r15d, %r9d
    call draw_glyph                      # Render single glyph

    # Advance horizontal cursor by (8 * scale) pixels
    mov $8, %eax
    imul %r15d, %eax
    add %eax, %r12d
    inc %r14
    jmp .ds_loop

.ds_done:
    pop %rbx
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    leave
    ret

# ==============================================================================
# UI Component Renderers
# ==============================================================================

# ------------------------------------------------------------------------------

# ------------------------------------------------------------------------------
# ------------------------------------------------------------------------------
# draw_clock_icon:
# Draws a clean 16x16 clock icon.
# Inputs: %edi = center_x, %esi = center_y
# ------------------------------------------------------------------------------
draw_clock_icon:
    push %rbp
    mov %rsp, %rbp
    sub $32, %rsp
    mov %edi, -12(%rbp)                  # center_x
    mov %esi, -16(%rbp)                  # center_y

    movl $-9, -4(%rbp)                   # dy = -9..9
.dci_y_loop:
    cmpl $10, -4(%rbp)
    jge .dci_hands
    movl $-9, -8(%rbp)                   # dx = -9..9
.dci_x_loop:
    cmpl $10, -8(%rbp)
    jge .dci_y_next

    mov -8(%rbp), %eax                  # dx
    imul %eax, %eax
    mov -4(%rbp), %edx                  # dy
    imul %edx, %edx
    add %edx, %eax                      # r^2 = dx^2 + dy^2
    cmp $42, %eax
    jl .dci_x_next
    cmp $72, %eax
    jg .dci_x_next

    mov -16(%rbp), %eax
    add -4(%rbp), %eax                  # y = center_y + dy
    imul win_w(%rip), %eax
    add -12(%rbp), %eax
    add -8(%rbp), %eax                  # x = center_x + dx
    shl $2, %rax
    add fb_ptr(%rip), %rax
    movl $COL_TEXT_PRI, (%rax)

.dci_x_next:
    incl -8(%rbp)
    jmp .dci_x_loop

.dci_y_next:
    incl -4(%rbp)
    jmp .dci_y_loop

.dci_hands:
    # Vertical hand: center_x - 1, center_y - 6, w=2, h=7
    mov -12(%rbp), %edi
    dec %edi
    mov -16(%rbp), %esi
    sub $6, %esi
    mov $2, %edx
    mov $7, %ecx
    mov $COL_TEXT_PRI, %r8d
    call draw_rect

    # Horizontal hand: center_x, center_y - 1, w=6, h=2
    mov -12(%rbp), %edi
    mov -16(%rbp), %esi
    dec %esi
    mov $6, %edx
    mov $2, %ecx
    mov $COL_TEXT_PRI, %r8d
    call draw_rect
    leave
    ret

# ------------------------------------------------------------------------------
# draw_close_icon:
# Draws a bold 12x12 diagonal cross.
# Inputs: %edi = center_x, %esi = center_y
# ------------------------------------------------------------------------------
draw_close_icon:
    push %rbp
    mov %rsp, %rbp
    sub $32, %rsp
    mov %edi, -8(%rbp)                   # center_x
    mov %esi, -12(%rbp)                  # center_y
    movl $-5, -4(%rbp)
.dcr_loop:
    cmpl $6, -4(%rbp)
    jge .dcr_done
    mov -4(%rbp), %edx

    mov -12(%rbp), %eax
    add %edx, %eax                       # center_y + d
    imul win_w(%rip), %eax
    add -8(%rbp), %eax
    add %edx, %eax                       # center_x + d
    shl $2, %rax
    add fb_ptr(%rip), %rax
    movl $COL_TEXT_PRI, (%rax)
    movl $COL_TEXT_PRI, 4(%rax)

    mov -12(%rbp), %eax
    sub %edx, %eax                       # center_y - d
    imul win_w(%rip), %eax
    add -8(%rbp), %eax
    add %edx, %eax                       # center_x + d
    shl $2, %rax
    add fb_ptr(%rip), %rax
    movl $COL_TEXT_PRI, (%rax)
    movl $COL_TEXT_PRI, 4(%rax)

    incl -4(%rbp)
    jmp .dcr_loop
.dcr_done:
    leave
    ret

# ------------------------------------------------------------------------------
# calc_current_layout:
# Computes dynamic keypad geometries (button width, height, stride, padding)
# and display card size based on current win_w, win_h, and curr_mode.
# ------------------------------------------------------------------------------
calc_current_layout:
    push %rbp
    mov %rsp, %rbp

    # Mode 0 (Basic): cols = 4, margin = 16, gap_x = 10
    # Mode 1 (Adv):   cols = 6, margin = 11, gap_x = 10
    # Mode 2 (Prog):  cols = 5, margin = 16, gap_x = 8
    mov curr_mode(%rip), %eax
    cmp $1, %eax
    je .ly_adv
    cmp $2, %eax
    je .ly_prog

    # Basic
    mov $4, %r8d
    mov $16, %r9d
    mov $10, %r10d
    jmp .ly_calc_x

.ly_adv:
    mov $6, %r8d
    mov $11, %r9d
    mov $10, %r10d
    jmp .ly_calc_x

.ly_prog:
    mov $5, %r8d
    mov $16, %r9d
    mov $8, %r10d

.ly_calc_x:
    # avail_w = win_w - 2 * margin
    mov win_w(%rip), %eax
    mov %r9d, %ecx
    shl $1, %ecx
    sub %ecx, %eax                       # avail_w
    mov %eax, %r11d                      # save avail_w

    # total_gaps = (cols - 1) * gap_x
    lea -1(%r8), %ecx
    imul %r10d, %ecx

    # btn_w = (avail_w - total_gaps) / cols
    sub %ecx, %eax
    xor %edx, %edx
    div %r8d                             # %eax = btn_w
    mov %eax, kp_btn_w(%rip)

    # stride_x = btn_w + gap_x
    add %r10d, %eax
    mov %eax, kp_stride_x(%rip)

    # used_w = cols * btn_w + (cols - 1) * gap_x
    mov kp_btn_w(%rip), %eax
    imul %r8d, %eax
    add %ecx, %eax

    # kp_x0 = margin + (avail_w - used_w) / 2
    mov %r11d, %ecx
    sub %eax, %ecx
    sar $1, %ecx
    add %r9d, %ecx
    mov %ecx, kp_x0(%rip)

    # Vertical geometry:
    # If win_h >= 660: stride_y = 74, btn_h = 66
    # Else: stride_y = (win_h - 210) / 6 (min 42), btn_h = stride_y - 8
    mov win_h(%rip), %eax
    cmp $660, %eax
    jl .ly_vert_small
    movl $74, kp_stride_y(%rip)
    movl $66, kp_btn_h(%rip)
    jmp .ly_calc_y0

.ly_vert_small:
    sub $210, %eax
    xor %edx, %edx
    mov $6, %ecx
    div %ecx
    cmp $42, %eax
    jge .ly_sy_ok
    mov $42, %eax
.ly_sy_ok:
    mov %eax, kp_stride_y(%rip)
    sub $8, %eax
    mov %eax, kp_btn_h(%rip)

.ly_calc_y0:
    # kp_y0 = win_h - (6 * stride_y) - 18
    mov kp_stride_y(%rip), %eax
    imul $6, %eax
    add $18, %eax
    mov win_h(%rip), %ecx
    sub %eax, %ecx
    mov %ecx, kp_y0(%rip)

    # card_h = kp_y0 - 78
    sub $78, %ecx
    mov %ecx, card_h(%rip)

    leave
    ret

# ------------------------------------------------------------------------------
# render_ui:
# Master compositor for all UI elements dynamically scaled to win_w and win_h.
# ------------------------------------------------------------------------------
render_ui:
    push %rbp
    mov %rsp, %rbp

    # Compute current dynamic layout geometry
    call calc_current_layout

    # 1. Fill entire canvas with window background color (#242424)
    mov fb_ptr(%rip), %rdi
    mov $COL_BG, %eax
    mov win_w(%rip), %ecx
    imul win_h(%rip), %ecx
    rep stosl

    # 2. Window background card with 16px rounded corners (matches X11 Shape)
    mov $0, %edi
    mov $0, %esi
    mov win_w(%rip), %edx
    mov win_h(%rip), %ecx
    mov $COL_BG, %r8d
    mov $0x383838, %r9d                  # Subtle outer border
    sub $8, %rsp
    movq $16, (%rsp)                     # Radius 16px (matches shape mask)
    call draw_squircle
    add $8, %rsp

    # 3. HeaderBar Separator Line at y=50
    mov $0, %edi
    mov $50, %esi
    mov win_w(%rip), %edx
    mov $1, %ecx
    mov $COL_SEP, %r8d
    call draw_rect

    # 4. Hamburger Menu Button (x=12, y=8, w=36, h=34, r=10)
    mov $12, %edi
    mov $8, %esi
    mov $36, %edx
    mov $34, %ecx
    mov $COL_BTN_IDLE, %r8d
    mov $COL_BTN_BORDER, %r9d
    sub $8, %rsp
    movq $10, (%rsp)
    call draw_squircle
    add $8, %rsp

    # Draw 3 crisp horizontal bars inside hamburger button
    mov $20, %edi
    mov $18, %esi
    mov $20, %edx
    mov $2, %ecx
    mov $COL_TEXT_PRI, %r8d
    call draw_rect

    mov $20, %edi
    mov $24, %esi
    mov $20, %edx
    mov $2, %ecx
    mov $COL_TEXT_PRI, %r8d
    call draw_rect

    mov $20, %edi
    mov $30, %esi
    mov $20, %edx
    mov $2, %ecx
    mov $COL_TEXT_PRI, %r8d
    call draw_rect

    # 5. HeaderBar Mode Title (dynamically centered horizontally)
    mov curr_mode(%rip), %eax
    cmp $1, %eax
    je .t_adv
    cmp $2, %eax
    je .t_prog
    lea str_basic_title(%rip), %rdx
    mov win_w(%rip), %edi
    sub $128, %edi                       # 16 chars * 8px = 128px
    shr $1, %edi
    jmp .t_draw
.t_adv:
    lea str_adv_title(%rip), %rdx
    mov win_w(%rip), %edi
    sub $168, %edi                       # 21 chars * 8px = 168px
    shr $1, %edi
    jmp .t_draw
.t_prog:
    lea str_prog_title(%rip), %rdx
    mov win_w(%rip), %edi
    sub $168, %edi                       # 21 chars * 8px = 168px
    shr $1, %edi
.t_draw:
    mov $17, %esi
    mov $COL_TEXT_PRI, %r8d
    mov $1, %r9d
    call draw_string

    # 5. History Button (x = win_w - 92, y=8, w=36, h=34, r=10)
    mov win_w(%rip), %edi
    sub $92, %edi
    mov $8, %esi
    mov $36, %edx
    mov $34, %ecx
    mov $COL_BTN_IDLE, %r8d
    cmpl $1, history_open(%rip)
    jne .hb_idle
    mov $COL_ACCENT, %r8d
.hb_idle:
    mov $COL_BTN_BORDER, %r9d
    sub $8, %rsp
    movq $10, (%rsp)
    call draw_squircle
    add $8, %rsp

    # Clock icon inside history button (center = win_w - 74, y=25)
    mov win_w(%rip), %edi
    sub $74, %edi
    mov $25, %esi
    call draw_clock_icon

    # 6. Window Close Button (x = win_w - 48, y=8, w=36, h=34, r=17 circle)
    mov win_w(%rip), %edi
    sub $48, %edi
    mov $8, %esi
    mov $36, %edx
    mov $34, %ecx
    mov $COL_BTN_IDLE, %r8d
    mov $COL_BTN_BORDER, %r9d
    sub $8, %rsp
    movq $17, (%rsp)                     # Circular button: r = 17
    call draw_squircle
    add $8, %rsp

    # Draw bold diagonal cross inside close button (center = win_w - 30, y=25)
    mov win_w(%rip), %edi
    sub $30, %edi
    mov $25, %esi
    call draw_close_icon

    # 7. Inset Display Card (x=16, y=62, w = win_w - 32, h = card_h, r=14)
    mov $16, %edi
    mov $62, %esi
    mov win_w(%rip), %edx
    sub $32, %edx
    mov card_h(%rip), %ecx
    mov $COL_CARD_BG, %r8d
    mov $COL_CARD_BORDER, %r9d
    sub $8, %rsp
    movq $14, (%rsp)                     # Radius 14px
    call draw_squircle
    add $8, %rsp

    # Render inside Display Card based on Mode
    mov curr_mode(%rip), %eax
    cmp $2, %eax
    je .render_disp_prog

    # --- Basic / Scientific Mode Display ---
    # History expression / live preview at y=76 (1x scale, secondary color)
    lea hist_buf(%rip), %rdx
    cmpl $0, pending_op(%rip)
    jz .draw_hist_static
    cmpb $0, disp_buf(%rip)
    jz .draw_hist_static
    cmpl $0, clr_next(%rip)
    jnz .draw_hist_static
    call build_live_preview
    lea preview_buf(%rip), %rdx
.draw_hist_static:
    mov $32, %edi
    mov $76, %esi
    mov $COL_TEXT_SEC, %r8d
    mov $1, %r9d
    call draw_string

    # Main active input string with scale 3 font (right-aligned, bottom-anchored)
    lea disp_buf(%rip), %rdx
    xor %rcx, %rcx
.len_loop:
    cmpb $0, (%rdx, %rcx)
    jz .len_done
    inc %rcx
    jmp .len_loop
.len_done:
    cmp $14, %ecx
    jg .scale2_disp
    imul $24, %ecx, %eax                 # Width = len * 24 (scale 3)
    mov win_w(%rip), %edi
    sub $36, %edi
    sub %eax, %edi
    cmp $32, %edi
    jge .x3_ok
    mov $32, %edi
.x3_ok:
    mov $62, %esi
    add card_h(%rip), %esi
    sub $70, %esi                        # Bottom-anchored inside card
    lea disp_buf(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $3, %r9d                         # Scale 3!
    call draw_string
    jmp .render_keypad

.scale2_disp:
    imul $16, %ecx, %eax                 # Width = len * 16 (scale 2 fallback)
    mov win_w(%rip), %edi
    sub $36, %edi
    sub %eax, %edi
    cmp $32, %edi
    jge .x2_ok
    mov $32, %edi
.x2_ok:
    mov $62, %esi
    add card_h(%rip), %esi
    sub $62, %esi                        # Bottom-anchored inside card
    lea disp_buf(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $2, %r9d                         # Scale 2
    call draw_string
    jmp .render_keypad

.render_disp_prog:
    # --- Programming Mode Live 4-Base Inspector ---
    # Active input at y=72 (2x scale)
    mov $32, %edi
    mov $72, %esi
    lea disp_buf(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $2, %r9d
    call draw_string

    # HEX readout row at y=114
    mov $32, %edi
    mov $114, %esi
    lea str_hex_lbl(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d
    mov curr_base(%rip), %eax
    cmp $0, %eax
    jne .h1
    mov $COL_ACCENT, %r8d                # Highlight active base in accent blue
.h1:
    mov $1, %r9d
    call draw_string

    mov $74, %edi
    mov $114, %esi
    lea hex_buf(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d
    mov curr_base(%rip), %eax
    cmp $0, %eax
    jne .h1_val
    mov $COL_TEXT_PRI, %r8d
.h1_val:
    mov $1, %r9d
    call draw_string

    # DEC readout row at y=134
    mov $32, %edi
    mov $134, %esi
    lea str_dec_lbl(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d
    mov curr_base(%rip), %eax
    cmp $1, %eax
    jne .h2
    mov $COL_ACCENT, %r8d
.h2:
    mov $1, %r9d
    call draw_string

    mov $74, %edi
    mov $134, %esi
    lea dec_buf(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d
    mov curr_base(%rip), %eax
    cmp $1, %eax
    jne .h2_val
    mov $COL_TEXT_PRI, %r8d
.h2_val:
    mov $1, %r9d
    call draw_string

    # OCT readout row at y=154
    mov $32, %edi
    mov $154, %esi
    lea str_oct_lbl(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d
    mov curr_base(%rip), %eax
    cmp $2, %eax
    jne .h3
    mov $COL_ACCENT, %r8d
.h3:
    mov $1, %r9d
    call draw_string

    mov $74, %edi
    mov $154, %esi
    lea oct_buf(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d
    mov curr_base(%rip), %eax
    cmp $2, %eax
    jne .h3_val
    mov $COL_TEXT_PRI, %r8d
.h3_val:
    mov $1, %r9d
    call draw_string

    # BIN readout row at y=174
    mov $32, %edi
    mov $174, %esi
    lea str_bin_lbl(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d
    mov curr_base(%rip), %eax
    cmp $3, %eax
    jne .h4
    mov $COL_ACCENT, %r8d
.h4:
    mov $1, %r9d
    call draw_string

    mov $74, %edi
    mov $174, %esi
    lea bin_buf(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d
    mov curr_base(%rip), %eax
    cmp $3, %eax
    jne .h4_val
    mov $COL_TEXT_PRI, %r8d
.h4_val:
    mov $1, %r9d
    call draw_string

.render_keypad:
    # 8. Render Keypad Grid based on Mode
    mov curr_mode(%rip), %eax
    cmp $1, %eax
    je .draw_adv_keys
    cmp $2, %eax
    je .draw_prog_keys

    call render_basic_keys
    jmp .check_popover

.draw_adv_keys:
    call render_adv_keys
    jmp .check_popover

.draw_prog_keys:
    call render_prog_keys

.check_popover:
    # 9. Render Popovers if open
    mov history_open(%rip), %eax
    test %eax, %eax
    jz .chk_m_pop
    call render_history_popover

.chk_m_pop:
    mov menu_open(%rip), %eax
    test %eax, %eax
    jz .ui_done
    call render_popover

.ui_done:
    leave
    ret

# ------------------------------------------------------------------------------
render_basic_keys:
    push %rbp
    mov %rsp, %rbp
    sub $32, %rsp

    xor %r12d, %r12d                     # %r12d = key index (0..23)
.bk_loop:
    cmp $24, %r12d
    jge .bk_done

    # row = index / 4, col = index % 4
    mov %r12d, %eax
    xor %edx, %edx
    mov $4, %ecx
    div %ecx
    mov %eax, %r13d                      # %r13d = row
    mov %edx, %r14d                      # %r14d = col

    # Coordinates: x = kp_x0 + col * kp_stride_x, y = kp_y0 + row * kp_stride_y
    mov %r14d, %edi
    imul kp_stride_x(%rip), %edi
    add kp_x0(%rip), %edi
    mov %r13d, %esi
    imul kp_stride_y(%rip), %esi
    add kp_y0(%rip), %esi
    mov kp_btn_w(%rip), %edx
    mov kp_btn_h(%rip), %ecx

    mov $COL_BTN_IDLE, %r8d
    mov $COL_BTN_BORDER, %r9d
    cmp $0, %r12d
    jne .b_not_c
    mov $COL_DEST, %r8d                  # 'C' button (index 0) is destructive red
    jmp .b_color_ok
.b_not_c:
    cmp $23, %r12d                       # '=' button (index 23)
    je .b_is_eq
    cmp $7, %r12d                        # '÷' button (index 7)
    je .b_is_acc
    cmp $11, %r12d                       # '×' button (index 11)
    je .b_is_acc
    cmp $15, %r12d                       # '-' button (index 15)
    je .b_is_acc
    cmp $19, %r12d                       # '+' button (index 19)
    je .b_is_acc
    jmp .b_color_ok
.b_is_eq:
    mov $COL_EQUALS, %r8d                # Equals is warm amber
    jmp .b_color_ok
.b_is_acc:
    mov $COL_ACCENT, %r8d                # Operators are accent blue
.b_color_ok:
    push %rdi
    push %rsi
    sub $8, %rsp
    movq $12, (%rsp)                     # Button corner radius = 12px
    call draw_squircle
    add $8, %rsp
    pop %rsi
    pop %rdi

    cmp $6, %r12d
    je .bk_lbl_sqr

    # Render dynamically centered glyph at 2x scale
    lea basic_key_labels(%rip), %rax
    movzbq (%rax, %r12), %rdx
    mov kp_btn_w(%rip), %eax
    sub $16, %eax
    shr $1, %eax
    add %eax, %edi
    mov kp_btn_h(%rip), %eax
    sub $32, %eax
    shr $1, %eax
    add %eax, %esi
    mov $COL_TEXT_PRI, %r8d
    cmp $23, %r12d
    jne .bk_draw_g
    mov $COL_EQUALS_TEXT, %r8d
.bk_draw_g:
    mov $2, %r9d
    call draw_glyph
    jmp .bk_next

.bk_lbl_sqr:
    mov kp_btn_w(%rip), %eax
    sub $24, %eax
    shr $1, %eax
    add %eax, %edi
    mov kp_btn_h(%rip), %eax
    sub $16, %eax
    shr $1, %eax
    add %eax, %esi
    lea str_lbl_sqr(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $1, %r9d
    call draw_string

.bk_next:
    inc %r12d
    jmp .bk_loop

.bk_done:
    leave
    ret

# ------------------------------------------------------------------------------
render_adv_keys:
    push %rbp
    mov %rsp, %rbp
    sub $32, %rsp

    xor %r12d, %r12d                     # %r12d = key index (0..35)
.ak_loop:
    cmp $36, %r12d
    jge .ak_done

    # row = index / 6, col = index % 6
    mov %r12d, %eax
    xor %edx, %edx
    mov $6, %ecx
    div %ecx
    mov %eax, %r13d                      # %r13d = row
    mov %edx, %r14d                      # %r14d = col

    mov %r14d, %edi
    imul kp_stride_x(%rip), %edi
    add kp_x0(%rip), %edi
    mov %r13d, %esi
    imul kp_stride_y(%rip), %esi
    add kp_y0(%rip), %esi
    mov kp_btn_w(%rip), %edx
    mov kp_btn_h(%rip), %ecx

    mov $COL_BTN_IDLE, %r8d
    mov $COL_BTN_BORDER, %r9d

    cmp $2, %r12d                        # 'C' button (index 2)
    jne .ak_not_c
    mov $COL_DEST, %r8d
    jmp .ak_col_ok
.ak_not_c:
    cmp $35, %r12d                       # '=' button (index 35)
    je .ak_is_eq
    cmp $11, %r12d                       # '÷' (index 11)
    je .ak_is_acc
    cmp $17, %r12d                       # '×' (index 17)
    je .ak_is_acc
    cmp $23, %r12d                       # '-' (index 23)
    je .ak_is_acc
    cmp $29, %r12d                       # '+' (index 29)
    je .ak_is_acc
    jmp .ak_col_ok
.ak_is_eq:
    mov $COL_EQUALS, %r8d                # Equals is warm amber
    jmp .ak_col_ok
.ak_is_acc:
    mov $COL_ACCENT, %r8d
.ak_col_ok:
    push %rdi
    push %rsi
    sub $8, %rsp
    movq $12, (%rsp)                     # Button corner radius = 12px
    call draw_squircle
    add $8, %rsp
    pop %rsi
    pop %rdi

    # Check multi-character scientific labels
    cmp $0, %r12d; je .ak_lbl_sin
    cmp $1, %r12d; je .ak_lbl_ln
    cmp $6, %r12d; je .ak_lbl_cos
    cmp $7, %r12d; je .ak_lbl_log
    cmp $10, %r12d; je .ak_lbl_sqr
    cmp $12, %r12d; je .ak_lbl_tan
    cmp $24, %r12d; je .ak_lbl_inv
    cmp $25, %r12d; je .ak_lbl_abs
    cmp $30, %r12d; je .ak_lbl_fact
    cmp $31, %r12d; je .ak_lbl_10x

    # Single-character glyph dynamically centered at 2x scale
    lea adv_key_types(%rip), %rax
    movzbq (%rax, %r12), %rbx
    mov kp_btn_w(%rip), %eax
    sub $16, %eax
    shr $1, %eax
    add %eax, %edi
    mov kp_btn_h(%rip), %eax
    sub $32, %eax
    shr $1, %eax
    add %eax, %esi
    mov %ebx, %edx
    mov $COL_TEXT_PRI, %r8d
    cmp $35, %r12d
    jne .ak_draw_g
    mov $COL_EQUALS_TEXT, %r8d
.ak_draw_g:
    mov $2, %r9d
    call draw_glyph
    jmp .ak_next

.ak_lbl_sin:
    lea str_lbl_sin(%rip), %rdx
    jmp .ak_draw_3
.ak_lbl_cos:
    lea str_lbl_cos(%rip), %rdx
    jmp .ak_draw_3
.ak_lbl_tan:
    lea str_lbl_tan(%rip), %rdx
    jmp .ak_draw_3
.ak_lbl_log:
    lea str_lbl_log(%rip), %rdx
    jmp .ak_draw_3
.ak_lbl_sqr:
    lea str_lbl_sqr(%rip), %rdx
    jmp .ak_draw_3
.ak_lbl_inv:
    lea str_lbl_inv(%rip), %rdx
    jmp .ak_draw_3
.ak_lbl_abs:
    lea str_lbl_abs(%rip), %rdx
    jmp .ak_draw_3

.ak_draw_3:
    mov kp_btn_w(%rip), %eax
    sub $24, %eax
    shr $1, %eax
    add %eax, %edi
    mov kp_btn_h(%rip), %eax
    sub $16, %eax
    shr $1, %eax
    add %eax, %esi
    mov $COL_TEXT_PRI, %r8d
    mov $1, %r9d
    call draw_string
    jmp .ak_next

.ak_lbl_ln:
    lea str_lbl_ln(%rip), %rdx
    jmp .ak_draw_2
.ak_lbl_fact:
    lea str_lbl_fact(%rip), %rdx
.ak_draw_2:
    mov kp_btn_w(%rip), %eax
    sub $16, %eax
    shr $1, %eax
    add %eax, %edi
    mov kp_btn_h(%rip), %eax
    sub $16, %eax
    shr $1, %eax
    add %eax, %esi
    mov $COL_TEXT_PRI, %r8d
    mov $1, %r9d
    call draw_string
    jmp .ak_next

.ak_lbl_10x:
    lea str_lbl_10x(%rip), %rdx
    mov kp_btn_w(%rip), %eax
    sub $32, %eax
    shr $1, %eax
    add %eax, %edi
    mov kp_btn_h(%rip), %eax
    sub $16, %eax
    shr $1, %eax
    add %eax, %esi
    mov $COL_TEXT_PRI, %r8d
    mov $1, %r9d
    call draw_string

.ak_next:
    inc %r12d
    jmp .ak_loop

.ak_done:
    leave
    ret

# ------------------------------------------------------------------------------
render_prog_keys:
    push %rbp
    mov %rsp, %rbp

    xor %r12d, %r12d                     # %r12d = key index (0..29)
.pk_loop:
    cmp $30, %r12d
    jge .pk_done

    mov %r12d, %eax
    xor %edx, %edx
    mov $5, %ecx
    div %ecx
    mov %eax, %r13d
    mov %edx, %r14d

    mov %r14d, %edi
    imul kp_stride_x(%rip), %edi
    add kp_x0(%rip), %edi
    mov %r13d, %esi
    imul kp_stride_y(%rip), %esi
    add kp_y0(%rip), %esi
    mov kp_btn_w(%rip), %edx
    mov kp_btn_h(%rip), %ecx

    mov $COL_BTN_IDLE, %r8d
    mov $COL_BTN_BORDER, %r9d

    cmp $4, %r12d                        # 'C' button
    jne .pk_not_c
    mov $COL_DEST, %r8d
    jmp .pk_col_ok
.pk_not_c:
    cmp $27, %r12d                       # '=' button
    je .pk_is_eq
    cmp $14, %r12d                       # '÷'
    je .pk_is_acc
    cmp $19, %r12d                       # '×'
    je .pk_is_acc
    cmp $24, %r12d                       # '-'
    je .pk_is_acc
    cmp $29, %r12d                       # '+'
    je .pk_is_acc
    jmp .pk_col_ok
.pk_is_eq:
    mov $COL_EQUALS, %r8d                # Equals is subtle orange
    jmp .pk_col_ok
.pk_is_acc:
    mov $COL_ACCENT, %r8d
.pk_col_ok:
    push %rdi
    push %rsi
    sub $8, %rsp
    movq $12, (%rsp)                     # Button corner radius = 12px
    call draw_squircle
    add $8, %rsp
    pop %rsi
    pop %rdi

    # Multi-character labels for programmer shift buttons at 2x scale
    cmp $5, %r12d
    je .pk_lbl_shl
    cmp $6, %r12d
    je .pk_lbl_shr

    # Single-character glyph at 2x scale dynamically centered
    lea prog_key_types(%rip), %rax
    movzbq (%rax, %r12), %rbx
    mov kp_btn_w(%rip), %eax
    sub $16, %eax
    shr $1, %eax
    add %eax, %edi
    mov kp_btn_h(%rip), %eax
    sub $32, %eax
    shr $1, %eax
    add %eax, %esi
    mov %ebx, %edx
    mov $COL_TEXT_PRI, %r8d
    cmp $27, %r12d
    jne .pk_draw_g
    mov $COL_EQUALS_TEXT, %r8d           # Crisp white text on warm amber button
.pk_draw_g:
    mov $2, %r9d
    call draw_glyph
    jmp .pk_next

.pk_lbl_shl:
    lea str_lbl_shl(%rip), %rdx
    jmp .pk_draw_2
.pk_lbl_shr:
    lea str_lbl_shr(%rip), %rdx
.pk_draw_2:
    mov kp_btn_w(%rip), %eax
    sub $32, %eax
    shr $1, %eax
    add %eax, %edi
    mov kp_btn_h(%rip), %eax
    sub $32, %eax
    shr $1, %eax
    add %eax, %esi
    mov $COL_TEXT_PRI, %r8d
    mov $2, %r9d
    call draw_string

.pk_next:
    inc %r12d
    jmp .pk_loop

.pk_done:
    leave
    ret

# render_popover:
# Renders the dropdown popover menu card for mode switching and history clearing.
# Card geometry: x=12, y=52, w=230, h=176, radius=14px.
# Items:
#   Item 0: Basic Mode       (radio dot + label)
#   Item 1: Scientific Mode  (radio dot + label)
#   Item 2: Programming Mode (radio dot + label)
#   Separator line at y=172
#   Item 3: Clear History    (destructive red text)
# ------------------------------------------------------------------------------
render_popover:
    push %rbp
    mov %rsp, %rbp

    # Card background (x=12, y=52, w=230, h=176, r=14)
    mov $12, %edi
    mov $52, %esi
    mov $230, %edx
    mov $176, %ecx
    mov $COL_POPOVER_BG, %r8d
    mov $COL_POPOVER_BRD, %r9d
    sub $8, %rsp
    movq $14, (%rsp)                     # Popover card radius = 14px
    call draw_squircle
    add $8, %rsp

    # Item 0: Basic Mode (hover highlight with r=8)
    cmpl $0, hover_menu(%rip)
    jne .m0_nh
    mov $16, %edi
    mov $56, %esi
    mov $222, %edx
    mov $36, %ecx
    mov $COL_POPOVER_HOV, %r8d
    mov $COL_POPOVER_HOV, %r9d
    sub $8, %rsp
    movq $8, (%rsp)
    call draw_squircle
    add $8, %rsp
.m0_nh:

    # Radio bullet: Glyph 134 (filled bullet ●) if active, 135 (open circle ○) otherwise
    mov $135, %edx
    mov curr_mode(%rip), %eax
    cmp $0, %eax
    jne .m0_r
    mov $134, %edx
.m0_r:
    mov $24, %edi
    mov $66, %esi
    mov $COL_ACCENT, %r8d
    mov $1, %r9d
    call draw_glyph

    mov $44, %edi
    mov $66, %esi
    lea str_menu_basic(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $1, %r9d
    call draw_string

    # Item 1: Advanced Mode
    cmpl $1, hover_menu(%rip)
    jne .m1_nh
    mov $16, %edi
    mov $94, %esi
    mov $222, %edx
    mov $36, %ecx
    mov $COL_POPOVER_HOV, %r8d
    mov $COL_POPOVER_HOV, %r9d
    sub $8, %rsp
    movq $8, (%rsp)
    call draw_squircle
    add $8, %rsp
.m1_nh:

    mov $135, %edx
    mov curr_mode(%rip), %eax
    cmp $1, %eax
    jne .m1_r
    mov $134, %edx
.m1_r:
    mov $24, %edi
    mov $104, %esi
    mov $COL_ACCENT, %r8d
    mov $1, %r9d
    call draw_glyph

    mov $44, %edi
    mov $104, %esi
    lea str_menu_adv(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $1, %r9d
    call draw_string

    # Item 2: Programming Mode
    cmpl $2, hover_menu(%rip)
    jne .m2_nh
    mov $16, %edi
    mov $132, %esi
    mov $222, %edx
    mov $36, %ecx
    mov $COL_POPOVER_HOV, %r8d
    mov $COL_POPOVER_HOV, %r9d
    sub $8, %rsp
    movq $8, (%rsp)
    call draw_squircle
    add $8, %rsp
.m2_nh:

    mov $135, %edx
    mov curr_mode(%rip), %eax
    cmp $2, %eax
    jne .m2_r
    mov $134, %edx
.m2_r:
    mov $24, %edi
    mov $142, %esi
    mov $COL_ACCENT, %r8d
    mov $1, %r9d
    call draw_glyph

    mov $44, %edi
    mov $142, %esi
    lea str_menu_prog(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $1, %r9d
    call draw_string

    # Popover Separator Line at y=172
    mov $20, %edi
    mov $172, %esi
    mov $214, %edx
    mov $1, %ecx
    mov $COL_POPOVER_BRD, %r8d
    call draw_rect

    # Item 3: Clear History
    cmpl $3, hover_menu(%rip)
    jne .m3_nh
    mov $16, %edi
    mov $178, %esi
    mov $222, %edx
    mov $36, %ecx
    mov $COL_POPOVER_HOV, %r8d
    mov $COL_POPOVER_HOV, %r9d
    sub $8, %rsp
    movq $8, (%rsp)
    call draw_squircle
    add $8, %rsp
.m3_nh:

    mov $44, %edi
    mov $188, %esi
    lea str_menu_clear(%rip), %rdx
    mov $COL_DEST, %r8d                 # Red text for destructive action
    mov $1, %r9d
    call draw_string

    leave
    ret

# ==============================================================================
# Calculation History Management & Rendering
# ==============================================================================

# ------------------------------------------------------------------------------
# commit_history:
# Records a completed calculation into the history journal.
# Reads current hist_buf (expression) and disp_buf (result).
# Shifts existing entries down by 1, inserts new entry at index 0.
# ------------------------------------------------------------------------------
commit_history:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13

    # If hist_buf is empty, do not record
    cmpb $0, hist_buf(%rip)
    jz .ch_done

    # Increment count if less than 8
    mov history_count(%rip), %eax
    cmp $8, %eax
    jge .ch_shift
    inc %eax
    mov %eax, history_count(%rip)

.ch_shift:
    # Shift existing entries down from 7 to 1
    mov $7, %ecx
.ch_s_loop:
    cmp $0, %ecx
    jle .ch_insert
    mov %ecx, %eax
    shl $6, %rax                         # i * 64
    lea history_entries(%rip), %rdi
    add %rax, %rdi                       # &history_entries[i]

    mov %ecx, %edx
    dec %edx
    shl $6, %rdx
    lea history_entries(%rip), %rsi
    add %rdx, %rsi                       # &history_entries[i-1]

    push %rcx
    mov $16, %ecx                        # 64 bytes = 16 dwords
    rep movsl
    pop %rcx

    dec %ecx
    jmp .ch_s_loop

.ch_insert:
    # Copy hist_buf into history_entries[0].expr (offset 0..31)
    lea history_entries(%rip), %rdi
    lea hist_buf(%rip), %rsi
    mov $31, %ecx
.ch_cp_expr:
    movb (%rsi), %al
    movb %al, (%rdi)
    test %al, %al
    jz .ch_expr_done
    inc %rsi
    inc %rdi
    dec %ecx
    jnz .ch_cp_expr
    movb $0, (%rdi)
.ch_expr_done:

    # Copy disp_buf into history_entries[0].res (offset 32..63)
    lea history_entries+32(%rip), %rdi
    lea disp_buf(%rip), %rsi
    mov $31, %ecx
.ch_cp_res:
    movb (%rsi), %al
    movb %al, (%rdi)
    test %al, %al
    jz .ch_res_done
    inc %rsi
    inc %rdi
    dec %ecx
    jnz .ch_cp_res
    movb $0, (%rdi)
.ch_res_done:
    movl $1, dirty(%rip)

.ch_done:
    pop %r13
    pop %r12
    leave
    ret

# ------------------------------------------------------------------------------
# clear_history:
# Empties all history journal entries and clears display history line.
# ------------------------------------------------------------------------------
clear_history:
    movl $0, history_count(%rip)
    movl $-1, history_hover(%rip)
    movb $0, hist_buf(%rip)
    movl $1, dirty(%rip)
    ret

# ------------------------------------------------------------------------------
# render_history_popover:
# Renders the modern Libadwaita History Popover card, right-anchored.
# Card: x = win_w - 376, y = 52, w = 364, h = 310, radius = 14px.
# ------------------------------------------------------------------------------
render_history_popover:
    push %rbp
    mov %rsp, %rbp
    sub $32, %rsp

    # Calculate card x = win_w - 376
    mov win_w(%rip), %edi
    sub $376, %edi
    mov %edi, -20(%rbp)                  # -20(%rbp) = popover_x

    # Card background (x = popover_x, y=52, w=364, h=310, r=14)
    mov %edi, %edi
    mov $52, %esi
    mov $364, %edx
    mov $310, %ecx
    mov $COL_POPOVER_BG, %r8d
    mov $COL_POPOVER_BRD, %r9d
    sub $8, %rsp
    movq $14, (%rsp)
    call draw_squircle
    add $8, %rsp

    # Header Title at popover_x + 20, y=66
    mov -20(%rbp), %edi
    add $20, %edi
    mov $66, %esi
    lea str_hist_title(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $1, %r9d
    call draw_string

    # Header Separator at popover_x + 12, y=88
    mov -20(%rbp), %edi
    add $12, %edi
    mov $88, %esi
    mov $340, %edx
    mov $1, %ecx
    mov $COL_SEP, %r8d
    call draw_rect

    # Empty check
    mov history_count(%rip), %eax
    test %eax, %eax
    jnz .rhp_has_items

    mov -20(%rbp), %edi
    add $120, %edi
    mov $160, %esi
    lea str_hist_empty(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d
    mov $1, %r9d
    call draw_string
    jmp .rhp_bottom

.rhp_has_items:
    xor %r12d, %r12d                     # %r12d = item index
.rhp_loop:
    cmp history_count(%rip), %r12d
    jge .rhp_bottom
    cmp $4, %r12d                        # Max 4 items shown on page
    jge .rhp_bottom

    # item_y = 94 + r12d * 42
    mov %r12d, %eax
    imul $42, %eax
    add $94, %eax
    mov %eax, %r13d

    # Hover check
    cmp history_hover(%rip), %r12d
    jne .rhp_no_hov
    mov -20(%rbp), %edi
    add $8, %edi
    mov %r13d, %esi
    mov $348, %edx
    mov $38, %ecx
    mov $COL_POPOVER_HOV, %r8d
    mov $COL_POPOVER_HOV, %r9d
    sub $8, %rsp
    movq $8, (%rsp)
    call draw_squircle
    add $8, %rsp
.rhp_no_hov:

    # Expression at item_y + 4 (scale 1, secondary color)
    mov -20(%rbp), %edi
    add $20, %edi
    lea 4(%r13), %esi
    mov %r12d, %eax
    shl $6, %rax
    lea history_entries(%rip), %rdx
    add %rax, %rdx
    mov $COL_TEXT_SEC, %r8d
    mov $1, %r9d
    call draw_string

    # Result at item_y + 20 (scale 1, primary text)
    mov -20(%rbp), %edi
    add $20, %edi
    lea 20(%r13), %esi
    mov %r12d, %eax
    shl $6, %rax
    lea history_entries+32(%rip), %rdx
    add %rax, %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $1, %r9d
    call draw_string

    inc %r12d
    jmp .rhp_loop

.rhp_bottom:
    # Separator line at y=268
    mov -20(%rbp), %edi
    add $12, %edi
    mov $268, %esi
    mov $340, %edx
    mov $1, %ecx
    mov $COL_SEP, %r8d
    call draw_rect

    # Clear All History button at y=274
    cmpl $10, history_hover(%rip)
    jne .rhp_no_clrhov
    mov -20(%rbp), %edi
    add $8, %edi
    mov $274, %esi
    mov $348, %edx
    mov $32, %ecx
    mov $COL_POPOVER_HOV, %r8d
    mov $COL_POPOVER_HOV, %r9d
    sub $8, %rsp
    movq $8, (%rsp)
    call draw_squircle
    add $8, %rsp
.rhp_no_clrhov:

    mov -20(%rbp), %edi
    add $106, %edi
    mov $282, %esi
    lea str_hist_clear(%rip), %rdx
    mov $COL_DEST, %r8d
    mov $1, %r9d
    call draw_string

    leave
    ret

# ==============================================================================
# X11 Event Dispatcher
# ==============================================================================

# ------------------------------------------------------------------------------
handle_x11_event:
    push %rbp
    mov %rsp, %rbp

    movzbq ev_packet(%rip), %rax
    and $0x7F, %rax                      # Mask out synthetic send_event bit (0x80)

    cmp $22, %rax                        # ConfigureNotify (22 = 0x16)
    je .ev_configure
    cmp $12, %rax
    je .ev_expose
    cmp $6, %rax
    je .ev_motion
    cmp $4, %rax
    je .ev_bpress
    cmp $5, %rax
    je .ev_brelease
    cmp $2, %rax
    je .ev_key
    cmp $33, %rax
    je .ev_cmsg
    jmp .h_done

.ev_configure:
    # ConfigureNotify: offset 20 = width (CARD16), offset 22 = height (CARD16)
    movzwl ev_packet+20(%rip), %eax     # new width
    movzwl ev_packet+22(%rip), %edx     # new height

    # Clamp width
    cmp $MIN_WIN_W, %eax
    jge .cn_w_min
    mov $MIN_WIN_W, %eax
.cn_w_min:
    cmp $MAX_WIN_W, %eax
    jle .cn_w_max
    mov $MAX_WIN_W, %eax
.cn_w_max:

    # Clamp height
    cmp $MIN_WIN_H, %edx
    jge .cn_h_min
    mov $MIN_WIN_H, %edx
.cn_h_min:
    cmp $MAX_WIN_H, %edx
    jle .cn_h_max
    mov $MAX_WIN_H, %edx
.cn_h_max:

    # Check if geometry actually changed
    cmp win_w(%rip), %eax
    jne .cn_changed
    cmp win_h(%rip), %edx
    je .h_done
.cn_changed:
    mov %eax, win_w(%rip)
    mov %edx, win_h(%rip)
    call x11_set_window_shape
    movl $1, dirty(%rip)
    jmp .h_done

.ev_expose:
    movl $1, dirty(%rip)                 # Flag window for repaint
    jmp .h_done

.ev_motion:
    movswl ev_packet+24(%rip), %ecx
    movswl ev_packet+26(%rip), %edx
    call ui_handle_motion
    jmp .h_done

ui_handle_motion:
    push %rbp
    mov %rsp, %rbp
    mov %ecx, ptr_x(%rip)
    mov %edx, ptr_y(%rip)

    # Update resize cursor depending on mouse position near edges
    call x11_update_motion_cursor
    mov ptr_x(%rip), %ecx
    mov ptr_y(%rip), %edx

    # 1. History popover motion tracking (right-anchored at win_w - 376)
    mov history_open(%rip), %eax
    test %eax, %eax
    jz .chk_menu_motion

    mov win_w(%rip), %eax
    sub $376, %eax
    cmp %eax, %ecx
    jl .no_h_hov
    add $364, %eax
    cmp %eax, %ecx
    jg .no_h_hov
    cmp $94, %edx
    jl .chk_h_clr_hov
    cmp $262, %edx
    jge .chk_h_clr_hov

    mov %edx, %eax
    sub $94, %eax
    xor %edx, %edx
    mov $42, %esi
    div %esi
    mov %eax, history_hover(%rip)
    movl $1, dirty(%rip)
    jmp .ui_ret

.chk_h_clr_hov:
    cmp $268, %edx
    jl .no_h_hov
    cmp $310, %edx
    jg .no_h_hov
    movl $10, history_hover(%rip)
    movl $1, dirty(%rip)
    jmp .ui_ret

.no_h_hov:
    movl $-1, history_hover(%rip)
    movl $1, dirty(%rip)
    jmp .ui_ret

.chk_menu_motion:
    mov menu_open(%rip), %eax
    test %eax, %eax
    jz .chk_btn_hov

    # Check hover inside open popover menu (x: 12..242, y: 56..214)
    cmp $12, %ecx
    jl .no_m_hov
    cmp $242, %ecx
    jg .no_m_hov
    cmp $56, %edx
    jl .no_m_hov
    cmp $214, %edx
    jg .no_m_hov

    # Item index = (y - 56) / 38
    mov %edx, %eax
    sub $56, %eax
    xor %edx, %edx
    mov $38, %esi
    div %esi
    mov %eax, hover_menu(%rip)
    movl $1, dirty(%rip)
    jmp .ui_ret
.no_m_hov:
    movl $-1, hover_menu(%rip)

.chk_btn_hov:
    movl $1, dirty(%rip)
    jmp .ui_ret

.ev_bpress:
    # ButtonPress: only process primary mouse button (Button 1)
    movzbq ev_packet+1(%rip), %rax
    cmp $1, %rax
    jne .h_done

    movswl ev_packet+24(%rip), %ecx      # %ecx = click x
    movswl ev_packet+26(%rip), %edx      # %edx = click y
    call ui_handle_bpress
    jmp .ui_ret

ui_handle_bpress:
    push %rbp
    mov %rsp, %rbp
    mov %ecx, ptr_x(%rip)
    mov %edx, ptr_y(%rip)

    # Interactive Window Resizing Gestures (12px borders, 20px corners)
    # Directions: 0=TopLeft, 1=Top, 2=TopRight, 3=Right, 4=BottomRight, 5=Bottom, 6=BottomLeft, 7=Left
    cmp $20, %ecx
    jge .not_left_corner
    # x < 20
    cmp $20, %edx
    jl .res_top_left
    mov win_h(%rip), %eax
    sub $20, %eax
    cmp %eax, %edx
    jge .res_bottom_left
    cmp $12, %ecx
    jl .res_left
    jmp .chk_popovers

.res_top_left:
    mov $0, %edi
    call start_resize
    jmp .ui_ret

.res_bottom_left:
    mov $6, %edi
    call start_resize
    jmp .ui_ret

.res_left:
    mov $7, %edi
    call start_resize
    jmp .ui_ret

.not_left_corner:
    mov win_w(%rip), %eax
    sub $20, %eax
    cmp %eax, %ecx
    jl .not_right_corner
    # x >= win_w - 20
    cmp $20, %edx
    jl .res_top_right
    mov win_h(%rip), %eax
    sub $20, %eax
    cmp %eax, %edx
    jge .res_bottom_right
    mov win_w(%rip), %eax
    sub $12, %eax
    cmp %eax, %ecx
    jge .res_right
    jmp .chk_popovers

.res_top_right:
    mov $2, %edi
    call start_resize
    jmp .ui_ret

.res_bottom_right:
    mov $4, %edi
    call start_resize
    jmp .ui_ret

.res_right:
    mov $3, %edi
    call start_resize
    jmp .ui_ret

.not_right_corner:
    cmp $8, %edx
    jl .res_top
    mov win_h(%rip), %eax
    sub $12, %eax
    cmp %eax, %edx
    jge .res_bottom
    jmp .chk_popovers

.res_top:
    mov $1, %edi
    call start_resize
    jmp .ui_ret

.res_bottom:
    mov $5, %edi
    call start_resize
    jmp .ui_ret

.chk_popovers:
    # 1. History Popover open check
    mov history_open(%rip), %eax
    test %eax, %eax
    jz .check_menu_open

    # Check click inside history popover card (x: win_w-376..win_w-12, y: 52..362)
    mov win_w(%rip), %eax
    sub $376, %eax
    cmp %eax, %ecx
    jl .close_hist_pop
    add $364, %eax
    cmp %eax, %ecx
    jg .close_hist_pop
    cmp $52, %edx
    jl .close_hist_pop
    cmp $362, %edx
    jg .close_hist_pop

    # Check if click is on an item (y: 94..262)
    cmp $94, %edx
    jl .chk_hist_clr_click
    cmp $262, %edx
    jge .chk_hist_clr_click

    mov %edx, %eax
    sub $94, %eax
    xor %edx, %edx
    mov $42, %esi
    div %esi
    cmp history_count(%rip), %eax
    jge .close_hist_pop

    # Copy history_entries[eax].res into disp_buf!
    shl $6, %rax
    lea history_entries+32(%rip), %rsi
    add %rax, %rsi
    lea disp_buf(%rip), %rdi
.h_copy_res:
    movb (%rsi), %al
    movb %al, (%rdi)
    inc %rsi
    inc %rdi
    test %al, %al
    jnz .h_copy_res

    # Synchronize programmer readouts if in programmer mode
    mov curr_mode(%rip), %eax
    cmp $2, %eax
    jne .h_load_done
    call update_prog_readouts
.h_load_done:
    movl $1, clr_next(%rip)              # Next typed digit replaces restored result
    jmp .close_hist_pop

.chk_hist_clr_click:
    # Check if click is on "Clear All History" (y: 268..310)
    cmp $268, %edx
    jl .close_hist_pop
    cmp $310, %edx
    jg .close_hist_pop
    call clear_history
    jmp .close_hist_pop

.close_hist_pop:
    movl $0, history_open(%rip)
    movl $1, dirty(%rip)
    jmp .ui_ret

.check_menu_open:
    # 2. Hamburger Popover open check: if menu is open, clicks either select an item or dismiss
    mov menu_open(%rip), %eax
    test %eax, %eax
    jz .check_header_click

    cmp $12, %ecx
    jl .close_pop
    cmp $242, %ecx
    jg .close_pop
    cmp $56, %edx
    jl .close_pop
    cmp $214, %edx
    jg .close_pop

    # Compute selected menu item index
    mov %edx, %eax
    sub $56, %eax
    xor %edx, %edx
    mov $38, %esi
    div %esi
    cmp $0, %eax
    je .set_basic
    cmp $1, %eax
    je .set_adv
    cmp $2, %eax
    je .set_prog
    cmp $3, %eax
    je .do_clear_hist
    jmp .close_pop

.set_basic:
    movl $0, curr_mode(%rip)
    jmp .close_pop
.set_adv:
    movl $1, curr_mode(%rip)
    jmp .close_pop
.set_prog:
    movl $2, curr_mode(%rip)
    jmp .close_pop
.do_clear_hist:
    movb $0, hist_buf(%rip)
    jmp .close_pop

.close_pop:
    movl $0, menu_open(%rip)             # Dismiss popover
    movl $1, dirty(%rip)
    jmp .ui_ret

.check_header_click:
    # HeaderBar region: y < 50
    cmp $50, %edx
    jge .check_keypad_click

    # Hamburger button check: x: 12..48, y: 8..42
    cmp $12, %ecx
    jl .chk_hist_btn
    cmp $48, %ecx
    jg .chk_hist_btn
    cmp $8, %edx
    jl .chk_hist_btn
    cmp $42, %edx
    jg .chk_hist_btn
    movl $0, history_open(%rip)
    xorl $1, menu_open(%rip)             # Toggle popover menu
    movl $1, dirty(%rip)
    jmp .ui_ret

.chk_hist_btn:
    # History button check: x: win_w - 92 .. win_w - 56, y: 8..42
    mov win_w(%rip), %eax
    sub $92, %eax
    cmp %eax, %ecx
    jl .chk_close
    add $36, %eax
    cmp %eax, %ecx
    jg .chk_close
    cmp $8, %edx
    jl .chk_close
    cmp $42, %edx
    jg .chk_close
    movl $0, menu_open(%rip)
    xorl $1, history_open(%rip)          # Toggle history popover
    movl $1, dirty(%rip)
    jmp .ui_ret

.chk_close:
    # Close button check: x: win_w - 48 .. win_w - 12, y: 8..42
    mov win_w(%rip), %eax
    sub $48, %eax
    cmp %eax, %ecx
    jl .header_drag
    add $36, %eax
    cmp %eax, %ecx
    jg .header_drag
    cmp $8, %edx
    jl .header_drag
    cmp $42, %edx
    jg .header_drag
    jmp exit_clean                       # Exit application

.header_drag:
    # Titlebar drag region: start interactive window move
    call start_drag
    jmp .ui_ret

.check_keypad_click:
    # Check click on History Expression row in Display Card (y: 62..96)
    cmp $62, %edx
    jl .chk_prog_bases
    cmp $96, %edx
    jge .chk_prog_bases
    movl $0, menu_open(%rip)
    movl $1, history_open(%rip)          # Open history popover on history row click!
    movl $1, dirty(%rip)
    jmp .ui_ret

.chk_prog_bases:
    # In Programmer Mode, check clicks on the 4 base rows inside the display card
    mov curr_mode(%rip), %eax
    cmp $2, %eax
    jne .chk_kp_y
    cmp $108, %edx
    jl .chk_kp_y
    cmp $192, %edx
    jge .chk_kp_y
    # Base index = (y - 108) / 20
    mov %edx, %eax
    sub $108, %eax
    xor %edx, %edx
    mov $20, %esi
    div %esi
    cmp $3, %eax
    jle .sb_ok
    mov $3, %eax
.sb_ok:
    push %rax
    call parse_int64                     # %rax = current value parsed with old base
    pop %rcx
    mov %ecx, curr_base(%rip)            # Switch active programmer radix
    mov %rax, %rdi
    lea disp_buf(%rip), %rsi
    call format_current_base             # Reformat disp_buf into newly selected base
    call update_prog_readouts            # Refresh all 4 base readouts
    movl $1, dirty(%rip)
    jmp .ui_ret

.chk_kp_y:
    # Keypad grid begins at y >= kp_y0
    mov kp_y0(%rip), %eax
    cmp %eax, %edx
    jl .ui_ret
    mov curr_mode(%rip), %eax
    cmp $1, %eax
    je .click_adv
    cmp $2, %eax
    je .click_prog

    # --- Basic Keypad Click Hit-Testing ---
    # col = (x - kp_x0) / kp_stride_x (valid cols: 0..3)
    mov %ecx, %eax
    sub kp_x0(%rip), %eax
    js .ui_ret
    xor %edx, %edx
    mov kp_stride_x(%rip), %esi
    div %esi
    cmp $4, %eax
    jge .ui_ret
    mov %eax, %r14d

    # row = (y - kp_y0) / kp_stride_y (valid rows: 0..5)
    mov ptr_y(%rip), %eax
    sub kp_y0(%rip), %eax
    js .ui_ret
    xor %edx, %edx
    mov kp_stride_y(%rip), %esi
    div %esi
    cmp $6, %eax
    jge .ui_ret
    mov %eax, %r13d

    # key_index = row * 4 + col (0..23)
    imul $4, %r13d, %eax
    add %r14d, %eax
    call exec_basic_key
    movl $1, dirty(%rip)
    jmp .ui_ret

.click_adv:
    # --- Scientific Keypad Click Hit-Testing ---
    # col = (x - kp_x0) / kp_stride_x (valid cols: 0..5)
    mov %ecx, %eax
    sub kp_x0(%rip), %eax
    js .ui_ret
    xor %edx, %edx
    mov kp_stride_x(%rip), %esi
    div %esi
    cmp $6, %eax
    jge .ui_ret
    mov %eax, %r14d

    # row = (y - kp_y0) / kp_stride_y (valid rows: 0..5)
    mov ptr_y(%rip), %eax
    sub kp_y0(%rip), %eax
    js .ui_ret
    xor %edx, %edx
    mov kp_stride_y(%rip), %esi
    div %esi
    cmp $6, %eax
    jge .ui_ret
    mov %eax, %r13d

    # key_index = row * 6 + col (0..35)
    imul $6, %r13d, %eax
    add %r14d, %eax
    call exec_adv_key
    movl $1, dirty(%rip)
    jmp .ui_ret

.click_prog:
    # --- Programmer Keypad Click Hit-Testing ---
    # col = (x - kp_x0) / kp_stride_x (valid cols: 0..4)
    mov %ecx, %eax
    sub kp_x0(%rip), %eax
    js .ui_ret
    xor %edx, %edx
    mov kp_stride_x(%rip), %esi
    div %esi
    cmp $5, %eax
    jge .ui_ret
    mov %eax, %r14d

    # row = (y - kp_y0) / kp_stride_y (valid rows: 0..5)
    mov ptr_y(%rip), %eax
    sub kp_y0(%rip), %eax
    js .ui_ret
    xor %edx, %edx
    mov kp_stride_y(%rip), %esi
    div %esi
    cmp $6, %eax
    jge .ui_ret
    mov %eax, %r13d

    # key_index = row * 5 + col
    imul $5, %r13d, %eax
    add %r14d, %eax
    call exec_prog_key
    movl $1, dirty(%rip)
    jmp .ui_ret

.ev_brelease:
    movl $-1, active_btn(%rip)
    movl $1, dirty(%rip)
    jmp .h_done

.ev_key:
    movzbq ev_packet+1(%rip), %rax
    call ui_handle_keycode
    jmp .ui_ret

.ui_ret:
    leave
    ret

ui_handle_keycode:
    push %rbp
    mov %rsp, %rbp
    cmp $9, %rax                         # Escape (key 9) -> Clear
    je .k_clear
    cmp $54, %rax                        # 'c' key -> Clear (or 'C' in Hex)
    je .k_c_key

    # Hexadecimal keys A-F in Programmer Mode (HEX base)
    mov curr_mode(%rip), %edx
    cmp $2, %edx
    jne .k_not_hex
    mov curr_base(%rip), %edx
    cmp $0, %edx
    jne .k_not_hex

    cmp $38, %rax; je .k_hex_a
    cmp $56, %rax; je .k_hex_b
    cmp $40, %rax; je .k_hex_d
    cmp $26, %rax; je .k_hex_e
    cmp $41, %rax; je .k_hex_f

.k_not_hex:
    cmp $36, %rax                        # Return / Enter -> Evaluate
    je .k_eval
    cmp $104, %rax                       # Numpad Enter -> Evaluate
    je .k_eval
    cmp $22, %rax                        # BackSpace -> Bksp
    je .k_bksp

    # Number keys 1-9 (keycodes 10..18 -> digits '1'..'9')
    cmp $10, %rax
    jl .k_chk_sym
    cmp $18, %rax
    jg .k_chk_zero
    sub $9, %rax
    add $'0', %al
    call append_disp_char
    movl $1, dirty(%rip)
    jmp .ui_ret

.k_chk_zero:
    cmp $19, %rax                        # Keycode 19 = '0'
    jne .k_chk_sym
    movb $'0', %al
    call append_disp_char
    movl $1, dirty(%rip)
    jmp .ui_ret

.k_chk_sym:
    cmp $60, %rax                        # Keycode 60 = '.'
    je .k_dot
    cmp $61, %rax                        # Keycode 61 = '/'
    je .k_div
    cmp $106, %rax                       # Numpad '/'
    je .k_div
    cmp $20, %rax                        # Keycode 20 = '-'
    je .k_sub
    cmp $82, %rax                        # Numpad '-'
    je .k_sub
    cmp $86, %rax                        # Numpad '+'
    je .k_add
    cmp $63, %rax                        # Numpad '*'
    je .k_mul
    cmp $21, %rax                        # Keycode 21 = '='
    je .k_eval
    cmp $91, %rax                        # Numpad '.'
    je .k_dot
    cmp $90, %rax                        # Numpad '0'
    je .k_kp0
    cmp $87, %rax                        # Numpad '1'
    je .k_kp1
    cmp $88, %rax                        # Numpad '2'
    je .k_kp2
    cmp $89, %rax                        # Numpad '3'
    je .k_kp3
    cmp $83, %rax                        # Numpad '4'
    je .k_kp4
    cmp $84, %rax                        # Numpad '5'
    je .k_kp5
    cmp $85, %rax                        # Numpad '6'
    je .k_kp6
    cmp $79, %rax                        # Numpad '7'
    je .k_kp7
    cmp $80, %rax                        # Numpad '8'
    je .k_kp8
    cmp $81, %rax                        # Numpad '9'
    je .k_kp9
    jmp .ui_ret

.k_kp0: movb $'0', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_kp1: movb $'1', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_kp2: movb $'2', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_kp3: movb $'3', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_kp4: movb $'4', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_kp5: movb $'5', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_kp6: movb $'6', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_kp7: movb $'7', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_kp8: movb $'8', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_kp9: movb $'9', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret

.k_dot:
    movb $'.', %al
    call append_disp_char
    movl $1, dirty(%rip)
    jmp .ui_ret
.k_add:
    call op_add
    movl $1, dirty(%rip)
    jmp .ui_ret
.k_sub:
    call op_sub
    movl $1, dirty(%rip)
    jmp .ui_ret
.k_mul:
    call op_mul
    movl $1, dirty(%rip)
    jmp .ui_ret
.k_div:
    call op_div
    movl $1, dirty(%rip)
    jmp .ui_ret
.k_c_key:
    mov curr_mode(%rip), %edx
    cmp $2, %edx
    jne .k_clear
    mov curr_base(%rip), %edx
    cmp $0, %edx
    jne .k_clear
    movb $'C', %al
    call append_disp_char
    movl $1, dirty(%rip)
    jmp .ui_ret

.k_hex_a: movb $'A', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_hex_b: movb $'B', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_hex_d: movb $'D', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_hex_e: movb $'E', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret
.k_hex_f: movb $'F', %al; call append_disp_char; movl $1, dirty(%rip); jmp .ui_ret

.k_clear:
    call clear_disp
    movl $1, dirty(%rip)
    jmp .ui_ret
.k_eval:
    call eval_expression
    movl $1, dirty(%rip)
    jmp .ui_ret
.k_bksp:
    call bksp_disp
    movl $1, dirty(%rip)
    jmp .ui_ret

.ev_cmsg:
    # ClientMessage: check if data.l[0] (offset 12) matches atom_wm_del
    mov ev_packet+12(%rip), %eax
    cmp atom_wm_del(%rip), %eax
    je exit_clean                        # User closed window via window manager
    jmp .h_done

.h_done:
    leave
    ret

# ------------------------------------------------------------------------------
# parse_ascii_uint:
# Parses an ASCII decimal string pointed by %rdi into an unsigned integer in %eax.
# ------------------------------------------------------------------------------
parse_ascii_uint:
    xor %eax, %eax
.pau_loop:
    movzbq (%rdi), %rdx
    test %dl, %dl
    jz .pau_done
    cmp $'0', %dl
    jl .pau_done
    cmp $'9', %dl
    jg .pau_done
    imul $10, %eax, %eax
    sub $'0', %edx
    add %edx, %eax
    inc %rdi
    jmp .pau_loop
.pau_done:
    ret

# ------------------------------------------------------------------------------
# append_dec_uint:
# Formats %eax as decimal ASCII digits into memory at %rdi, advancing %rdi.
# ------------------------------------------------------------------------------
append_dec_uint:
    push %rbx
    push %rcx
    push %rdx
    sub $16, %rsp
    mov %rsp, %rcx
.adu_div:
    xor %edx, %edx
    mov $10, %ebx
    div %ebx
    add $'0', %dl
    movb %dl, (%rcx)
    inc %rcx
    test %eax, %eax
    jnz .adu_div
.adu_rev:
    dec %rcx
    movb (%rcx), %al
    movb %al, (%rdi)
    inc %rdi
    cmp %rsp, %rcx
    jg .adu_rev
    add $16, %rsp
    pop %rdx
    pop %rcx
    pop %rbx
    ret

# ==============================================================================
# Native Wayland Wire Protocol Driver (Zero libc, Direct Linux Syscalls)
# ==============================================================================

# ------------------------------------------------------------------------------
# find_env_var:
# Searches envp for a prefix (%rdi, length %esi). Returns pointer after prefix
# in %rax, or 0 if not found.
# ------------------------------------------------------------------------------
find_env_var:
    push %rbx
    mov initial_rsp(%rip), %rax
    test %rax, %rax
    jz .fev_none
    mov (%rax), %rcx                     # argc
    lea 16(%rax, %rcx, 8), %rbx          # %rbx = envp array
    mov %rdi, %r8                        # target prefix
    mov %esi, %r9d                       # prefix len
.fev_loop:
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz .fev_none
    mov %r8, %rsi
    mov %r9d, %ecx
    repe cmpsb
    je .fev_found
    add $8, %rbx
    jmp .fev_loop
.fev_found:
    mov (%rbx), %rax
    add %r9, %rax                        # advance past prefix
    pop %rbx
    ret
.fev_none:
    xor %rax, %rax
    pop %rbx
    ret

# ------------------------------------------------------------------------------
# streq:
# Compares null-terminated strings %rdi and %rsi. Returns 1 if equal, 0 else.
# ------------------------------------------------------------------------------
streq:
.sq_cmp:
    movb (%rdi), %al
    movb (%rsi), %cl
    cmp %cl, %al
    jne .sq_ne
    test %al, %al
    jz .sq_eq
    inc %rdi
    inc %rsi
    jmp .sq_cmp
.sq_eq:
    mov $1, %eax
    ret
.sq_ne:
    xor %eax, %eax
    ret

# ------------------------------------------------------------------------------
# wl_alloc_id:
# Returns next sequential Wayland client object ID in %eax.
# ------------------------------------------------------------------------------
wl_alloc_id:
    mov wl_next_id(%rip), %eax
    lea 1(%eax), %ecx
    mov %ecx, wl_next_id(%rip)
    ret

# ------------------------------------------------------------------------------
# wl_send_fd_msg:
# Sends a Wayland wire message (%rdi = buf, %esi = len) with 1 fd (%edx = fd)
# via SYS_SENDMSG + SCM_RIGHTS.
# ------------------------------------------------------------------------------
wl_send_fd_msg:
    push %rbp
    mov %rsp, %rbp
    sub $128, %rsp

    # struct iovec at 0(%rsp)
    mov %rdi, 0(%rsp)
    mov %esi, %eax
    mov %rax, 8(%rsp)

    # struct cmsghdr at 16(%rsp)
    movq $20, 16(%rsp)                   # cmsg_len = 16 + 4 = 20
    movl $1, 24(%rsp)                    # cmsg_level = SOL_SOCKET (1)
    movl $1, 28(%rsp)                    # cmsg_type = SCM_RIGHTS (1)
    movl %edx, 32(%rsp)                  # fd
    movl $0, 36(%rsp)

    # struct msghdr at 48(%rsp)
    movq $0, 48(%rsp)                    # msg_name
    movq $0, 56(%rsp)                    # msg_namelen + pad
    mov %rsp, 64(%rsp)                   # msg_iov
    movq $1, 72(%rsp)                    # msg_iovlen
    lea 16(%rsp), %rax
    mov %rax, 80(%rsp)                   # msg_control
    movq $20, 88(%rsp)                   # msg_controllen
    movq $0, 96(%rsp)                    # msg_flags + pad

    mov $SYS_SENDMSG, %rax
    mov sock_fd(%rip), %rdi
    lea 48(%rsp), %rsi
    xor %rdx, %rdx
    syscall

    leave
    ret

# ------------------------------------------------------------------------------
# wl_try_connect:
# Checks WAYLAND_DISPLAY / XDG_RUNTIME_DIR and connects to Wayland socket.
# Returns 1 on success (sets is_wayland = 1, sock_fd), 0 on failure/unavailable.
# ------------------------------------------------------------------------------
wl_try_connect:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13

    lea str_wl_disp_env(%rip), %rdi
    mov $16, %esi
    call find_env_var
    test %rax, %rax
    jz .wtc_fail
    cmpb $0, (%rax)
    je .wtc_fail
    mov %rax, %r12                       # %r12 = $WAYLAND_DISPLAY

    # Zero out sock_addr (128 bytes)
    lea sock_addr(%rip), %rdi
    xor %eax, %eax
    mov $32, %ecx
    rep stosl

    lea sock_addr(%rip), %rdi
    movw $1, (%rdi)                      # sun_family = AF_UNIX (1)
    lea 2(%rdi), %rdi                    # %rdi = sun_path

    # If WAYLAND_DISPLAY starts with '/', use directly; else join $XDG_RUNTIME_DIR / $WAYLAND_DISPLAY
    cmpb $'/', (%r12)
    je .wtc_copy_disp

    push %rdi
    lea str_xdg_run_env(%rip), %rdi
    mov $16, %esi
    call find_env_var
    pop %rdi
    test %rax, %rax
    jz .wtc_fail
    cmpb $0, (%rax)
    je .wtc_fail
    mov %rax, %r13                       # %r13 = $XDG_RUNTIME_DIR

    xor %ecx, %ecx                       # path len guard (< 106)
.wtc_cp_xdg:
    movb (%r13), %al
    test %al, %al
    jz .wtc_slash
    cmp $100, %ecx
    jge .wtc_fail
    movb %al, (%rdi)
    inc %r13
    inc %rdi
    inc %ecx
    jmp .wtc_cp_xdg

.wtc_slash:
    movb $'/', (%rdi)
    inc %rdi
    inc %ecx

.wtc_copy_disp:
    xor %ecx, %ecx
.wtc_cp_d:
    movb (%r12), %al
    test %al, %al
    jz .wtc_path_done
    cmp $90, %ecx
    jge .wtc_fail
    movb %al, (%rdi)
    inc %r12
    inc %rdi
    inc %ecx
    jmp .wtc_cp_d

.wtc_path_done:
    movb $0, (%rdi)

    mov $SYS_SOCKET, %rax
    mov $1, %rdi                         # AF_UNIX
    mov $1, %rsi                         # SOCK_STREAM
    xor %rdx, %rdx
    syscall
    cmp $0, %rax
    jl .wtc_fail
    mov %rax, sock_fd(%rip)

    mov $SYS_CONNECT, %rax
    mov sock_fd(%rip), %rdi
    lea sock_addr(%rip), %rsi
    mov $110, %rdx
    syscall
    cmp $0, %rax
    jl .wtc_close_fail

    movl $1, is_wayland(%rip)
    mov $1, %rax
    pop %r13
    pop %r12
    leave
    ret

.wtc_close_fail:
    mov $SYS_CLOSE, %rax
    mov sock_fd(%rip), %rdi
    syscall
.wtc_fail:
    xor %rax, %rax
    pop %r13
    pop %r12
    leave
    ret

# ------------------------------------------------------------------------------
# wl_bind_global:
# Sends wl_registry::bind(name=%edi, iface=%rsi, version=%edx, new_id).
# Returns allocated new_id in %eax.
# ------------------------------------------------------------------------------
wl_bind_global:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13
    push %r14
    push %rbx
    sub $96, %rsp

    mov %edi, %r12d                      # name
    mov %rsi, %r13                       # iface_str
    mov %edx, %r14d                      # version

    # Compute strlen(iface_str) + 1
    xor %ecx, %ecx
.wbg_len:
    cmpb $0, (%r13, %rcx)
    je .wbg_len_done
    inc %ecx
    jmp .wbg_len
.wbg_len_done:
    inc %ecx                             # str_len including NUL
    mov %ecx, %ebx                       # %ebx = str_len
    lea 3(%rbx), %r8d
    and $-4, %r8d                        # %r8d = padded_len

    # Zero stack buffer
    mov %rsp, %rdi
    xor %eax, %eax
    push %rcx
    mov $20, %ecx
    rep stosl
    pop %rcx

    lea 24(%r8), %r9d                   # total message size
    movl $2, 0(%rsp)                     # obj = wl_registry (2)
    mov %r9d, %eax
    shl $16, %eax                        # opcode = 0 (bind)
    mov %eax, 4(%rsp)
    mov %r12d, 8(%rsp)                   # name
    mov %ebx, 12(%rsp)                   # str_len

    # Copy iface_str
    lea 16(%rsp), %rdi
    mov %r13, %rsi
    mov %ebx, %ecx
    rep movsb

    call wl_alloc_id
    mov %eax, %r12d                      # %r12d = new_id
    mov %r14d, 16(%rsp, %r8)             # version
    mov %r12d, 20(%rsp, %r8)             # new_id

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov %r9d, %edx
    syscall

    mov %r12d, %eax
    add $96, %rsp
    pop %rbx
    pop %r14
    pop %r13
    pop %r12
    leave
    ret

# ------------------------------------------------------------------------------
# wl_init:
# Negotiates Wayland globals, creates xdg_toplevel window, waits for initial
# configure, and sets up double-buffered wl_shm_pool via memfd_create.
# Returns 1 on success, 0 on failure.
# ------------------------------------------------------------------------------
wl_init:
    push %rbp
    mov %rsp, %rbp
    sub $96, %rsp

    movl $4, wl_next_id(%rip)            # 2 = registry, 3 = sync1
    movl $3, wl_sync_id(%rip)
    movl $0, wl_sync_done(%rip)
    movl $0, wl_configured(%rip)
    movl $0, wl_rx_len(%rip)

    # 1. wl_display::get_registry(2) + wl_display::sync(3)
    movl $1, 0(%rsp)
    movl $0x000C0001, 4(%rsp)            # size=12, op=1 (get_registry)
    movl $2, 8(%rsp)
    movl $1, 12(%rsp)
    movl $0x000C0000, 16(%rsp)           # size=12, op=0 (sync)
    movl $3, 20(%rsp)

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $24, %rdx
    syscall

.wi_wait_sync:
    call wl_recv_and_dispatch
    test %rax, %rax
    jz .wi_fail
    cmpl $0, wl_sync_done(%rip)
    je .wi_wait_sync

    # Verify mandatory globals were advertised
    cmpl $0, wl_reg_comp_name(%rip); je .wi_fail
    cmpl $0, wl_reg_shm_name(%rip);  je .wi_fail
    cmpl $0, wl_reg_xdg_name(%rip);  je .wi_fail

    # 2. Bind globals sequentially
    mov wl_reg_comp_name(%rip), %edi
    lea str_wl_comp(%rip), %rsi
    mov wl_reg_comp_ver(%rip), %edx
    cmp $4, %edx
    jle 1f
    mov $4, %edx
1:  call wl_bind_global
    mov %eax, wl_comp_id(%rip)

    mov wl_reg_shm_name(%rip), %edi
    lea str_wl_shm(%rip), %rsi
    mov $1, %edx
    call wl_bind_global
    mov %eax, wl_shm_id(%rip)

    mov wl_reg_xdg_name(%rip), %edi
    lea str_wl_xdg(%rip), %rsi
    mov wl_reg_xdg_ver(%rip), %edx
    cmp $2, %edx
    jle 1f
    mov $2, %edx
1:  call wl_bind_global
    mov %eax, wl_xdg_id(%rip)

    cmpl $0, wl_reg_seat_name(%rip)
    je .wi_chk_cur
    mov wl_reg_seat_name(%rip), %edi
    lea str_wl_seat(%rip), %rsi
    mov wl_reg_seat_ver(%rip), %edx
    cmp $5, %edx
    jle 1f
    mov $5, %edx
1:  call wl_bind_global
    mov %eax, wl_seat_id(%rip)

.wi_chk_cur:
    cmpl $0, wl_reg_cur_name(%rip)
    je .wi_create_surf
    mov wl_reg_cur_name(%rip), %edi
    lea str_wl_cur_mgr(%rip), %rsi
    mov $1, %edx
    call wl_bind_global
    mov %eax, wl_cur_mgr_id(%rip)

.wi_create_surf:
    # 3. Create wl_surface, xdg_surface, xdg_toplevel
    call wl_alloc_id
    mov %eax, wl_surf_id(%rip)
    mov wl_comp_id(%rip), %ecx
    mov %ecx, 0(%rsp)
    movl $0x000C0000, 4(%rsp)            # wl_compositor::create_surface (op 0, len 12)
    mov %eax, 8(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $12, %rdx
    syscall

    call wl_alloc_id
    mov %eax, wl_xdg_surf_id(%rip)
    mov wl_xdg_id(%rip), %ecx
    mov %ecx, 0(%rsp)
    movl $0x00100002, 4(%rsp)            # xdg_wm_base::get_xdg_surface (op 2, len 16)
    mov %eax, 8(%rsp)
    mov wl_surf_id(%rip), %ecx
    mov %ecx, 12(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $16, %rdx
    syscall

    call wl_alloc_id
    mov %eax, wl_toplevel_id(%rip)
    mov wl_xdg_surf_id(%rip), %ecx
    mov %ecx, 0(%rsp)
    movl $0x000C0001, 4(%rsp)            # xdg_surface::get_toplevel (op 1, len 12)
    mov %eax, 8(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $12, %rdx
    syscall

    # xdg_toplevel::set_title("Calculator") (op 2, size 24)
    mov wl_toplevel_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x00180002, 4(%rsp)
    movl $11, 8(%rsp)
    movl $0x636C6143, 12(%rsp)           # "Calc"
    movl $0x74616C75, 16(%rsp)           # "ulat"
    movl $0x0000726F, 20(%rsp)           # "or  "
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $24, %rdx
    syscall

    # xdg_toplevel::set_app_id("assembly-calculator") (op 3, size 32)
    mov wl_toplevel_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x00200003, 4(%rsp)
    movl $20, 8(%rsp)
    lea 12(%rsp), %rdi
    lea str_wl_app_id(%rip), %rsi
    mov $20, %ecx
    rep movsb
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $32, %rdx
    syscall

    # xdg_toplevel::set_min_size(360, 500) (op 8, size 16)
    mov wl_toplevel_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x00100008, 4(%rsp)
    movl $MIN_WIN_W, 8(%rsp)
    movl $MIN_WIN_H, 12(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $16, %rdx
    syscall

    # xdg_toplevel::set_max_size(3840, 2160) (op 7, size 16)
    mov wl_toplevel_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x00100007, 4(%rsp)
    movl $MAX_WIN_W, 8(%rsp)
    movl $MAX_WIN_H, 12(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $16, %rdx
    syscall

    # Initial wl_surface::commit() (op 6, size 8)
    mov wl_surf_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x00080006, 4(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $8, %rdx
    syscall

    # 4. Wait for initial xdg_surface::configure
.wi_wait_cfg:
    call wl_recv_and_dispatch
    test %rax, %rax
    jz .wi_fail
    cmpl $0, wl_configured(%rip)
    je .wi_wait_cfg

    # 5. Allocate double-buffered SHM via memfd_create + wl_shm::create_pool
    mov $SYS_MEMFD_CREATE, %rax
    lea str_wl_shm_name(%rip), %rdi
    mov $1, %rsi                         # MFD_CLOEXEC
    syscall
    cmp $0, %rax
    jl .wi_fail
    mov %eax, %r12d                      # %r12d = shm_fd

    mov $SYS_FTRUNCATE, %rax
    mov %r12d, %edi
    mov $(2 * MAX_FB_SIZE), %rsi
    syscall
    cmp $0, %rax
    jl .wi_close_shm_fail

    mov $SYS_MMAP, %rax
    xor %rdi, %rdi
    mov $(2 * MAX_FB_SIZE), %rsi
    mov $3, %rdx                         # PROT_READ | PROT_WRITE
    mov $1, %r10                         # MAP_SHARED
    mov %r12d, %r8d
    xor %r9, %r9
    syscall
    cmp $0, %rax
    jl .wi_close_shm_fail
    mov %rax, wl_shm_ptr(%rip)

    call wl_alloc_id
    mov %eax, wl_pool_id(%rip)
    mov wl_shm_id(%rip), %ecx
    mov %ecx, 0(%rsp)
    movl $0x00100000, 4(%rsp)            # wl_shm::create_pool (op 0, len 16)
    mov %eax, 8(%rsp)
    movl $(2 * MAX_FB_SIZE), 12(%rsp)
    mov %rsp, %rdi
    mov $16, %esi
    mov %r12d, %edx
    call wl_send_fd_msg

    mov $SYS_CLOSE, %rax
    mov %r12d, %edi
    syscall

    mov $1, %rax
    leave
    ret

.wi_close_shm_fail:
    mov $SYS_CLOSE, %rax
    mov %r12d, %edi
    syscall
.wi_fail:
    xor %rax, %rax
    leave
    ret

# ------------------------------------------------------------------------------
# wl_recv_and_dispatch:
# Reads Wayland wire messages via SYS_RECVMSG, closes any received SCM_RIGHTS
# fds (e.g. wl_keyboard::keymap), and dispatches all complete messages.
# Returns 1 on success, 0 on disconnect/EOF.
# ------------------------------------------------------------------------------
wl_recv_and_dispatch:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13
    push %r14
    push %rbx
    sub $192, %rsp

    mov wl_rx_len(%rip), %eax
    mov $16384, %ecx
    sub %eax, %ecx
    jle .wrd_dispatch                    # Buffer full, drain existing messages first

    # struct iovec at 0(%rsp)
    lea wl_rx_buf(%rip), %rdi
    add %rax, %rdi
    mov %rdi, 0(%rsp)
    mov %rcx, 8(%rsp)

    # struct msghdr at 112(%rsp), cmsg_buf at 16(%rsp)
    movq $0, 112(%rsp)
    movq $0, 120(%rsp)
    mov %rsp, 128(%rsp)
    movq $1, 136(%rsp)
    lea 16(%rsp), %rax
    mov %rax, 144(%rsp)
    movq $96, 152(%rsp)                  # msg_controllen = 96
    movq $0, 160(%rsp)

    mov $SYS_RECVMSG, %rax
    mov sock_fd(%rip), %rdi
    lea 112(%rsp), %rsi
    xor %rdx, %rdx
    syscall
    cmp $0, %rax
    jle .wrd_eof

    add %eax, wl_rx_len(%rip)

    # Close any SCM_RIGHTS fds passed in cmsg_buf (e.g. wl_keyboard::keymap)
    mov 152(%rsp), %r13                  # msg_controllen
    xor %rbx, %rbx                       # offset into cmsg_buf
.wrd_cmsg_loop:
    lea 16(%rbx), %rax
    cmp %r13, %rax
    jg .wrd_dispatch
    lea 16(%rsp, %rbx), %r14             # cmsghdr*
    mov 0(%r14), %rcx                    # cmsg_len
    cmp $16, %rcx
    jl .wrd_dispatch
    cmpl $1, 8(%r14)                     # SOL_SOCKET
    jne .wrd_cmsg_next
    cmpl $1, 12(%r14)                    # SCM_RIGHTS
    jne .wrd_cmsg_next

    mov $16, %r12
.wrd_fd_loop:
    lea 4(%r12), %rax
    cmp %rcx, %rax
    jg .wrd_cmsg_next
    mov (%r14, %r12), %edi
    push %rcx
    mov $SYS_CLOSE, %rax
    syscall
    pop %rcx
    add $4, %r12
    jmp .wrd_fd_loop

.wrd_cmsg_next:
    add $7, %rcx
    and $-8, %rcx
    add %rcx, %rbx
    jmp .wrd_cmsg_loop

.wrd_dispatch:
    xor %r12d, %r12d                     # cursor = 0
.wrd_msg_loop:
    lea 8(%r12), %eax
    cmp wl_rx_len(%rip), %eax
    jg .wrd_shift

    lea wl_rx_buf(%rip), %rdx
    add %r12, %rdx
    mov (%rdx), %edi                     # obj_id
    mov 4(%rdx), %eax                    # size_op
    mov %eax, %esi
    and $0xFFFF, %esi                    # opcode
    shr $16, %eax                        # msg_size
    cmp $8, %eax
    jl .wrd_shift
    lea (%r12, %rax), %ecx
    cmp wl_rx_len(%rip), %ecx
    jg .wrd_shift

    mov %eax, %r13d                      # save msg_size
    call wl_dispatch_msg
    add %r13d, %r12d
    jmp .wrd_msg_loop

.wrd_shift:
    mov wl_rx_len(%rip), %ecx
    sub %r12d, %ecx
    mov %ecx, wl_rx_len(%rip)
    test %ecx, %ecx
    jle .wrd_ok
    test %r12d, %r12d
    jz .wrd_ok
    lea wl_rx_buf(%rip), %rdi
    lea (%rdi, %r12), %rsi
    rep movsb

.wrd_ok:
    mov $1, %rax
    add $192, %rsp
    pop %rbx
    pop %r14
    pop %r13
    pop %r12
    leave
    ret

.wrd_eof:
    xor %rax, %rax
    add $192, %rsp
    pop %rbx
    pop %r14
    pop %r13
    pop %r12
    leave
    ret

# ------------------------------------------------------------------------------
# wl_dispatch_msg:
# Inputs: %edi = obj_id, %esi = opcode, %rdx = msg_ptr
# ------------------------------------------------------------------------------
wl_dispatch_msg:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13
    push %r14
    push %rbx
    sub $48, %rsp

    mov %edi, %r12d                      # obj_id
    mov %esi, %r13d                      # opcode
    mov %rdx, %r8                        # msg_ptr

    # 1. wl_display (id = 1)
    cmp $1, %r12d
    jne .wd_chk_reg
    test %r13d, %r13d                    # error (op 0)
    je exit_fail
    jmp .wd_done

.wd_chk_reg:
    # 2. wl_registry (id = 2)
    cmp $2, %r12d
    jne .wd_chk_sync
    test %r13d, %r13d                    # global (op 0)
    jne .wd_done

    mov 8(%r8), %eax                     # global name
    mov 12(%r8), %ecx                    # str_len
    lea 3(%rcx), %edx
    and $-4, %edx                        # padded_len
    mov 16(%r8, %rdx), %ecx              # version
    mov %eax, -20(%rbp)                  # save name
    mov %ecx, -24(%rbp)                  # save version
    lea 16(%r8), %r9                     # iface ptr
    mov %r9, -32(%rbp)

    mov %r9, %rdi; lea str_wl_comp(%rip), %rsi; call streq
    test %eax, %eax
    jnz .wd_got_comp
    mov -32(%rbp), %rdi; lea str_wl_shm(%rip), %rsi; call streq
    test %eax, %eax
    jnz .wd_got_shm
    mov -32(%rbp), %rdi; lea str_wl_xdg(%rip), %rsi; call streq
    test %eax, %eax
    jnz .wd_got_xdg
    mov -32(%rbp), %rdi; lea str_wl_seat(%rip), %rsi; call streq
    test %eax, %eax
    jnz .wd_got_seat
    mov -32(%rbp), %rdi; lea str_wl_cur_mgr(%rip), %rsi; call streq
    test %eax, %eax
    jnz .wd_got_cur
    jmp .wd_done

.wd_got_comp:
    mov -20(%rbp), %eax; mov %eax, wl_reg_comp_name(%rip)
    mov -24(%rbp), %eax; mov %eax, wl_reg_comp_ver(%rip)
    jmp .wd_done
.wd_got_shm:
    mov -20(%rbp), %eax; mov %eax, wl_reg_shm_name(%rip)
    mov -24(%rbp), %eax; mov %eax, wl_reg_shm_ver(%rip)
    jmp .wd_done
.wd_got_xdg:
    mov -20(%rbp), %eax; mov %eax, wl_reg_xdg_name(%rip)
    mov -24(%rbp), %eax; mov %eax, wl_reg_xdg_ver(%rip)
    jmp .wd_done
.wd_got_seat:
    mov -20(%rbp), %eax; mov %eax, wl_reg_seat_name(%rip)
    mov -24(%rbp), %eax; mov %eax, wl_reg_seat_ver(%rip)
    jmp .wd_done
.wd_got_cur:
    mov -20(%rbp), %eax; mov %eax, wl_reg_cur_name(%rip)
    mov -24(%rbp), %eax; mov %eax, wl_reg_cur_ver(%rip)
    jmp .wd_done

.wd_chk_sync:
    cmp wl_sync_id(%rip), %r12d
    jne .wd_chk_xdg
    test %r13d, %r13d                    # done (op 0)
    jne .wd_done
    movl $1, wl_sync_done(%rip)
    jmp .wd_done

.wd_chk_xdg:
    cmp wl_xdg_id(%rip), %r12d
    jne .wd_chk_xdg_surf
    test %r13d, %r13d                    # ping (op 0)
    jne .wd_done
    # Reply with xdg_wm_base::pong(serial) (op 3, len 12)
    mov wl_xdg_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x000C0003, 4(%rsp)
    mov 8(%r8), %eax
    mov %eax, 8(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $12, %rdx
    syscall
    jmp .wd_done

.wd_chk_xdg_surf:
    cmp wl_xdg_surf_id(%rip), %r12d
    jne .wd_chk_toplevel
    test %r13d, %r13d                    # configure (op 0)
    jne .wd_done
    mov 8(%r8), %r9d                     # serial

    # Apply pending toplevel dimensions if non-zero
    mov wl_pending_w(%rip), %eax
    mov wl_pending_h(%rip), %edx
    test %eax, %eax
    jle .wxs_ack
    test %edx, %edx
    jle .wxs_ack

    cmp $MIN_WIN_W, %eax; jge 1f; mov $MIN_WIN_W, %eax
1:  cmp $MAX_WIN_W, %eax; jle 1f; mov $MAX_WIN_W, %eax
1:  cmp $MIN_WIN_H, %edx; jge 1f; mov $MIN_WIN_H, %edx
1:  cmp $MAX_WIN_H, %edx; jle 1f; mov $MAX_WIN_H, %edx
1:  mov %eax, win_w(%rip)
    mov %edx, win_h(%rip)

.wxs_ack:
    movl $0, wl_pending_w(%rip)
    movl $0, wl_pending_h(%rip)

    # xdg_surface::set_window_geometry(0, 0, win_w, win_h) (op 3, len 24)
    mov wl_xdg_surf_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x00180003, 4(%rsp)
    movl $0, 8(%rsp)
    movl $0, 12(%rsp)
    mov win_w(%rip), %eax
    mov %eax, 16(%rsp)
    mov win_h(%rip), %eax
    mov %eax, 20(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $24, %rdx
    syscall

    # xdg_surface::ack_configure(serial) (op 4, len 12)
    mov wl_xdg_surf_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x000C0004, 4(%rsp)
    mov %r9d, 8(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $12, %rdx
    syscall

    movl $1, wl_configured(%rip)
    movl $1, dirty(%rip)
    jmp .wd_done

.wd_chk_toplevel:
    cmp wl_toplevel_id(%rip), %r12d
    jne .wd_chk_seat
    cmp $1, %r13d                        # close (op 1)
    je exit_clean
    test %r13d, %r13d                    # configure (op 0)
    jne .wd_done

    mov 8(%r8), %eax
    mov %eax, wl_pending_w(%rip)
    mov 12(%r8), %eax
    mov %eax, wl_pending_h(%rip)

    # Scan states array for maximized(1) or fullscreen(2)
    mov 16(%r8), %ecx                    # byte length
    shr $2, %ecx                         # dword count
    xor %edx, %edx                       # new_fullmax = 0
    xor %r9d, %r9d                       # i = 0
.wt_st_loop:
    cmp %ecx, %r9d
    jge .wt_st_done
    mov 20(%r8, %r9, 4), %eax
    cmp $1, %eax
    je .wt_st_hit
    cmp $2, %eax
    je .wt_st_hit
    inc %r9d
    jmp .wt_st_loop
.wt_st_hit:
    mov $1, %edx
.wt_st_done:
    cmp wl_is_fullmax(%rip), %edx
    je .wd_done
    mov %edx, wl_is_fullmax(%rip)
    movl $1, dirty(%rip)
    jmp .wd_done

.wd_chk_seat:
    cmp wl_seat_id(%rip), %r12d
    jne .wd_chk_ptr
    test %r13d, %r13d                    # capabilities (op 0)
    jne .wd_done
    mov 8(%r8), %r9d                     # caps

    test $1, %r9d                        # WL_SEAT_CAPABILITY_POINTER
    jz .ws_chk_kbd
    cmpl $0, wl_pointer_id(%rip)
    jne .ws_chk_kbd

    call wl_alloc_id
    mov %eax, wl_pointer_id(%rip)
    mov wl_seat_id(%rip), %ecx
    mov %ecx, 0(%rsp)
    movl $0x000C0000, 4(%rsp)            # wl_seat::get_pointer (op 0, len 12)
    mov %eax, 8(%rsp)
    push %r9
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    add $8, %rsi                         # compensate push %r9
    mov $12, %rdx
    syscall
    pop %r9

    cmpl $0, wl_cur_mgr_id(%rip)
    je .ws_chk_kbd
    call wl_alloc_id
    mov %eax, wl_cur_dev_id(%rip)
    mov wl_cur_mgr_id(%rip), %ecx
    mov %ecx, 0(%rsp)
    movl $0x00100001, 4(%rsp)            # wp_cursor_shape_manager_v1::get_pointer (op 1, len 16)
    mov %eax, 8(%rsp)
    mov wl_pointer_id(%rip), %ecx
    mov %ecx, 12(%rsp)
    push %r9
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    add $8, %rsi
    mov $16, %rdx
    syscall
    pop %r9

.ws_chk_kbd:
    test $2, %r9d                        # WL_SEAT_CAPABILITY_KEYBOARD
    jz .wd_done
    cmpl $0, wl_keyboard_id(%rip)
    jne .wd_done

    call wl_alloc_id
    mov %eax, wl_keyboard_id(%rip)
    mov wl_seat_id(%rip), %ecx
    mov %ecx, 0(%rsp)
    movl $0x000C0001, 4(%rsp)            # wl_seat::get_keyboard (op 1, len 12)
    mov %eax, 8(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $12, %rdx
    syscall
    jmp .wd_done

.wd_chk_ptr:
    cmp wl_pointer_id(%rip), %r12d
    jne .wd_chk_kbd
    test %r13d, %r13d                    # enter (op 0)
    je .wp_enter
    cmp $1, %r13d                        # leave (op 1)
    je .wp_leave
    cmp $2, %r13d                        # motion (op 2)
    je .wp_motion
    cmp $3, %r13d                        # button (op 3)
    je .wp_button
    jmp .wd_done

.wp_enter:
    mov 8(%r8), %eax
    mov %eax, wl_ptr_serial(%rip)
    movl $-1, active_cursor(%rip)
    mov 16(%r8), %ecx
    sar $8, %ecx
    mov 20(%r8), %edx
    sar $8, %edx
    call ui_handle_motion
    jmp .wd_done

.wp_leave:
    movl $-1, hover_btn(%rip)
    movl $-1, active_btn(%rip)
    movl $-1, active_cursor(%rip)
    movl $1, dirty(%rip)
    jmp .wd_done

.wp_motion:
    mov 12(%r8), %ecx
    sar $8, %ecx
    mov 16(%r8), %edx
    sar $8, %edx
    call ui_handle_motion
    jmp .wd_done

.wp_button:
    mov 8(%r8), %eax
    mov %eax, wl_btn_serial(%rip)
    cmpl $272, 16(%r8)                   # BTN_LEFT (0x110)
    jne .wd_done
    cmpl $1, 20(%r8)                     # pressed (1)
    jne .wp_brel
    mov ptr_x(%rip), %ecx
    mov ptr_y(%rip), %edx
    call ui_handle_bpress
    jmp .wd_done
.wp_brel:
    movl $-1, active_btn(%rip)
    movl $1, dirty(%rip)
    jmp .wd_done

.wd_chk_kbd:
    cmp wl_keyboard_id(%rip), %r12d
    jne .wd_done
    cmp $4, %r13d                        # modifiers (op 4)
    je .wk_mods
    cmp $3, %r13d                        # key (op 3)
    jne .wd_done

    mov 20(%r8), %eax                    # state: 1=pressed, 2=repeat
    cmp $1, %eax
    je .wk_pressed
    cmp $2, %eax
    jne .wd_done
.wk_pressed:
    mov 16(%r8), %eax                    # evdev keycode
    cmpl $0, wl_shift_down(%rip)
    je .wk_unshifted

    cmp $13, %eax; je .wk_sh_add         # Shift + '=' -> '+'
    cmp $9, %eax;  je .wk_sh_mul         # Shift + '8' -> '*'
    cmp $10, %eax; je .wk_sh_lparen      # Shift + '9' -> '('
    cmp $11, %eax; je .wk_sh_rparen      # Shift + '0' -> ')'
    cmp $6, %eax;  je .wk_sh_pct         # Shift + '5' -> '%'

.wk_unshifted:
    add $8, %eax                         # Linux X11 keycode = evdev + 8
    call ui_handle_keycode
    jmp .wd_done

.wk_sh_add:    call op_add;     movl $1, dirty(%rip); jmp .wd_done
.wk_sh_mul:    call op_mul;     movl $1, dirty(%rip); jmp .wd_done
.wk_sh_lparen: call op_lparen;  movl $1, dirty(%rip); jmp .wd_done
.wk_sh_rparen: call op_rparen;  movl $1, dirty(%rip); jmp .wd_done
.wk_sh_pct:    call op_percent; movl $1, dirty(%rip); jmp .wd_done

.wk_mods:
    mov 12(%r8), %eax                    # mods_depressed
    and $1, %eax                         # Shift mask (bit 0)
    mov %eax, wl_shift_down(%rip)

.wd_done:
    add $48, %rsp
    pop %rbx
    pop %r14
    pop %r13
    pop %r12
    leave
    ret

# ------------------------------------------------------------------------------
# wl_set_cursor_kind:
# Inputs: %edi = cursor kind (0=default, 1=ew, 2=ns, 3=nw, 4=ne, 5=sw, 6=se)
# ------------------------------------------------------------------------------
wl_set_cursor_kind:
    cmpl $0, wl_cur_dev_id(%rip)
    je .wsc_ret
    sub $32, %rsp
    lea wl_cursor_shape_map(%rip), %rax
    mov (%rax, %rdi, 4), %ecx            # shape enum
    mov wl_cur_dev_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x00100001, 4(%rsp)            # set_shape (op 1, len 16)
    mov wl_ptr_serial(%rip), %eax
    mov %eax, 8(%rsp)
    mov %ecx, 12(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $16, %rdx
    syscall
    add $32, %rsp
.wsc_ret:
    ret

# ------------------------------------------------------------------------------
# wl_start_drag / wl_start_resize:
# Interactive move and resize via xdg_toplevel::move / xdg_toplevel::resize.
# ------------------------------------------------------------------------------
wl_start_drag:
    cmpl $0, wl_seat_id(%rip)
    je .wsd_ret
    sub $32, %rsp
    mov wl_toplevel_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x00100005, 4(%rsp)            # xdg_toplevel::move (op 5, len 16)
    mov wl_seat_id(%rip), %eax
    mov %eax, 8(%rsp)
    mov wl_btn_serial(%rip), %eax
    mov %eax, 12(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $16, %rdx
    syscall
    add $32, %rsp
.wsd_ret:
    ret

wl_start_resize:
    cmpl $0, wl_seat_id(%rip)
    je .wsr_ret
    sub $32, %rsp
    lea wl_resize_edge_map(%rip), %rax
    movzbq (%rax, %rdi), %rcx            # xdg_toplevel::resize_edge
    mov wl_toplevel_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x00140006, 4(%rsp)            # xdg_toplevel::resize (op 6, len 20)
    mov wl_seat_id(%rip), %eax
    mov %eax, 8(%rsp)
    mov wl_btn_serial(%rip), %eax
    mov %eax, 12(%rsp)
    mov %ecx, 16(%rsp)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $20, %rdx
    syscall
    add $32, %rsp
.wsr_ret:
    ret

# ------------------------------------------------------------------------------
# wl_blit_fb:
# Copies fb_ptr into double-buffered wl_shm_pool slot with ARGB8888 alpha
# corner masking, attaches buffer, damages surface, and commits.
# ------------------------------------------------------------------------------
wl_blit_fb:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13
    push %r14
    push %rbx
    sub $48, %rsp

    # Flip ping-pong slot (0 <-> 1)
    mov wl_cur_slot(%rip), %r12d
    xor $1, %r12d
    mov %r12d, wl_cur_slot(%rip)

    # Offset = slot * MAX_FB_SIZE
    xor %r13, %r13
    test %r12d, %r12d
    jz 1f
    mov $MAX_FB_SIZE, %r13d
1:
    # Check if wl_buffer in this slot matches (win_w, win_h)
    lea wl_buf_ids(%rip), %rax
    mov (%rax, %r12, 4), %ebx
    test %ebx, %ebx
    jz .wb_need_buf
    lea wl_buf_w(%rip), %rax
    mov (%rax, %r12, 4), %ecx
    cmp win_w(%rip), %ecx
    jne .wb_destroy_old
    lea wl_buf_h(%rip), %rax
    mov (%rax, %r12, 4), %ecx
    cmp win_h(%rip), %ecx
    je .wb_copy_pixels

.wb_destroy_old:
    mov %ebx, 0(%rsp)
    movl $0x00080000, 4(%rsp)            # wl_buffer::destroy (op 0, len 8)
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $8, %rdx
    syscall

.wb_need_buf:
    call wl_alloc_id
    mov %eax, %ebx
    lea wl_buf_ids(%rip), %rcx
    mov %ebx, (%rcx, %r12, 4)
    lea wl_buf_w(%rip), %rcx
    mov win_w(%rip), %eax
    mov %eax, (%rcx, %r12, 4)
    lea wl_buf_h(%rip), %rcx
    mov win_h(%rip), %eax
    mov %eax, (%rcx, %r12, 4)

    # wl_shm_pool::create_buffer(id, offset, w, h, w*4, format=0 ARGB8888) (op 0, len 32)
    mov wl_pool_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x00200000, 4(%rsp)
    mov %ebx, 8(%rsp)
    mov %r13d, 12(%rsp)
    mov win_w(%rip), %eax
    mov %eax, 16(%rsp)
    mov win_h(%rip), %ecx
    mov %ecx, 20(%rsp)
    shl $2, %eax
    mov %eax, 24(%rsp)                   # stride = win_w * 4
    movl $0, 28(%rsp)                    # format 0 = ARGB8888
    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $32, %rdx
    syscall

.wb_copy_pixels:
    # %r14 = dest shm buffer base = wl_shm_ptr + offset
    mov wl_shm_ptr(%rip), %r14
    add %r13, %r14
    mov fb_ptr(%rip), %rsi
    mov %r14, %rdi
    mov win_w(%rip), %ecx
    imul win_h(%rip), %ecx
.wb_px_loop:
    mov (%rsi), %eax
    or $0xFF000000, %eax                 # Opaque alpha for interior
    mov %eax, (%rdi)
    add $4, %rsi
    add $4, %rdi
    dec %ecx
    jnz .wb_px_loop

    # Apply 16px rounded-corner alpha transparency if floating (not maximized/fullscreen)
    cmpl $0, wl_is_fullmax(%rip)
    jne .wb_commit

    lea corner_insets(%rip), %rsi
    xor %r8d, %r8d                       # y = 0..15
.wb_top_mask:
    movzwl (%rsi, %r8, 2), %ecx          # inset
    test %ecx, %ecx
    jle .wb_top_next
    mov %r8d, %eax
    imul win_w(%rip), %eax
    shl $2, %rax
    add %r14, %rax
    mov %rax, %rdi
    push %rcx
    xor %eax, %eax
    rep stosl                            # mask left corner
    pop %rcx
    mov %r8d, %eax
    imul win_w(%rip), %eax
    add win_w(%rip), %eax
    sub %ecx, %eax
    shl $2, %rax
    add %r14, %rax
    mov %rax, %rdi
    xor %eax, %eax
    rep stosl                            # mask right corner
.wb_top_next:
    inc %r8d
    cmp $16, %r8d
    jl .wb_top_mask

    xor %r8d, %r8d                       # i = 0..15
.wb_bot_mask:
    mov $15, %eax
    sub %r8d, %eax
    movzwl (%rsi, %rax, 2), %ecx         # inset
    test %ecx, %ecx
    jle .wb_bot_next
    mov win_h(%rip), %edx
    sub $16, %edx
    add %r8d, %edx                       # row y = win_h - 16 + i
    mov %edx, %eax
    imul win_w(%rip), %eax
    shl $2, %rax
    add %r14, %rax
    mov %rax, %rdi
    push %rcx
    xor %eax, %eax
    rep stosl
    pop %rcx
    mov %edx, %eax
    imul win_w(%rip), %eax
    add win_w(%rip), %eax
    sub %ecx, %eax
    shl $2, %rax
    add %r14, %rax
    mov %rax, %rdi
    xor %eax, %eax
    rep stosl
.wb_bot_next:
    inc %r8d
    cmp $16, %r8d
    jl .wb_bot_mask

.wb_commit:
    # wl_surface::attach(buf, 0, 0) (op 1, len 20)
    mov wl_surf_id(%rip), %eax
    mov %eax, 0(%rsp)
    movl $0x00140001, 4(%rsp)
    mov %ebx, 8(%rsp)
    movl $0, 12(%rsp)
    movl $0, 16(%rsp)

    # wl_surface::damage_buffer(0, 0, win_w, win_h) (op 9, len 24)
    mov %eax, 20(%rsp)
    movl $0x00180009, 24(%rsp)
    movl $0, 28(%rsp)
    movl $0, 32(%rsp)
    mov win_w(%rip), %ecx
    mov %ecx, 36(%rsp)
    mov win_h(%rip), %ecx
    mov %ecx, 40(%rsp)

    # wl_surface::commit() (op 6, len 8)
    mov %eax, 44(%rsp)
    movl $0x00080006, 48(%rsp)

    mov $SYS_WRITE, %rax
    mov sock_fd(%rip), %rdi
    mov %rsp, %rsi
    mov $52, %rdx
    syscall

    add $48, %rsp
    pop %rbx
    pop %r14
    pop %r13
    pop %r12
    leave
    ret
