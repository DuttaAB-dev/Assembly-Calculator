# ==============================================================================
# Assembly-Calculator - Application UI & Event Layer (x86_64)
#
# Built on top of the assembly-ui framework (../assembly-ui):
#   - Uses assembly-ui for windowing (Wayland + X11), event loop, edge resizing,
#     cursors, 2D squircle rasterizer, antialiased font rendering, and PPM dumps.
#   - Implements calculator layout, Basic/Scientific/Programmer keypads,
#     mode popover, calculation history popover, and keyboard/mouse dispatch.
# ==============================================================================
.include "src/include/ui_defs.inc"
.include "src/x86_64/linux/linux_defs.inc"

.global _start
.global curr_mode, curr_base, pending_op, clr_next, acc_val, acc_int
.global disp_buf, hist_buf, hex_buf, dec_buf, oct_buf, bin_buf
.global preview_buf, paren_depth, paren_stack_acc, paren_stack_op
.global history_count, history_open, history_hover, history_entries
.global commit_history, clear_history, render_ui, calc_current_layout

# ------------------------------------------------------------------------------
# External Symbols from assembly-ui
# ------------------------------------------------------------------------------
.extern ui_run, ui_quit, ui_request_redraw
.extern ui_start_drag, ui_headerbar_hit, ui_parse_uint
.extern gfx_draw_window_bg, gfx_draw_headerbar, gfx_measure_glyph, gfx_measure_string
.extern draw_rect, draw_squircle, draw_glyph, draw_string, draw_clock_icon
.extern win_w, win_h

# ------------------------------------------------------------------------------
# External Symbols from calc_core.s
# ------------------------------------------------------------------------------
.extern append_disp_char, clear_disp, bksp_disp, toggle_sign
.extern exec_basic_key, exec_adv_key, exec_prog_key
.extern eval_expression, update_prog_readouts
.extern parse_int64, format_current_base
.extern op_add, op_sub, op_mul, op_div, op_percent, op_pow, op_lparen, op_rparen
.extern build_live_preview

# ==============================================================================
# Application Geometry & Theme Constants
# ==============================================================================
.equ DEFAULT_WIN_W,   420
.equ DEFAULT_WIN_H,   680
.equ MIN_WIN_W,       360
.equ MIN_WIN_H,       500
.equ COL_EQUALS,      COL_AMBER
.equ COL_EQUALS_TEXT, COL_TEXT_PRI

# ==============================================================================
# Read-Only Data Section (.rodata)
# ==============================================================================
.section .rodata

str_version:
    .ascii "Assembly-Calculator v1.4.1 (x86_64-linux, pure assembly, assembly-ui)\n"
    .equ STR_VERSION_LEN, . - str_version

str_help:
    .ascii "Assembly-Calculator v1.4.1 - Standalone x86_64 Linux Desktop Calculator\n"
    .ascii "Usage: calculator [OPTIONS]\n\n"
    .ascii "Options:\n"
    .ascii "  -v, --version               Print version information and exit\n"
    .ascii "  -h, --help                  Print this help message and exit\n"
    .ascii "  --x11                       Force X11 backend instead of Wayland\n"
    .ascii "  --dump <file.ppm> [mode] [m|h] [w] [h]\n"
    .ascii "                              Render headless frame dump in Netpbm PPM format\n"
    .ascii "                              mode: 0=Basic, 1=Scientific, 2=Programmer\n"
    .ascii "                              m: open menu popover, h: open history popover\n"
    .equ STR_HELP_LEN, . - str_help

str_dump_flag:    .asciz "--dump"
str_app_title:    .asciz "Calculator"
str_wl_app_id:    .asciz "assembly-calculator"

# HeaderBar Mode Titles
str_basic_title:  .asciz "Basic Calculator"
str_adv_title:    .asciz "Scientific Calculator"
str_prog_title:   .asciz "Programmer Calculator"

# Popover Menu Item Labels
str_menu_basic:   .asciz "Basic Mode"
str_menu_adv:     .asciz "Scientific Mode"
str_menu_prog:    .asciz "Programmer Mode"
str_menu_clear:   .asciz "Clear History"

# Programmer Mode Base Inspector Labels
str_hex_lbl:      .asciz "HEX:"
str_dec_lbl:      .asciz "DEC:"
str_oct_lbl:      .asciz "OCT:"
str_bin_lbl:      .asciz "BIN:"

str_hist_title:   .asciz "Calculation History"
str_hist_empty:   .asciz "No History Yet"
str_hist_clear:   .asciz "Clear All History"

# Multi-character button labels
str_lbl_sin:      .asciz "sin"
str_lbl_cos:      .asciz "cos"
str_lbl_tan:      .asciz "tan"
str_lbl_ln:       .asciz "ln"
str_lbl_log:      .asciz "log"
str_lbl_sqr:      .asciz "x^2"
str_lbl_inv:      .asciz "1/x"
str_lbl_shl:      .asciz "<<"
str_lbl_shr:      .asciz ">>"
str_lbl_fact:     .asciz "x!"
str_lbl_abs:      .asciz "abs"
str_lbl_10x:      .asciz "10^x"

# Keypad Grid Layout Tables (ASCII or custom glyph bytes)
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

app_desc:
    .quad str_app_title                  # APP_DESC_TITLE (0)
    .quad str_wl_app_id                  # APP_DESC_APP_ID (8)
    .long DEFAULT_WIN_W                  # APP_DESC_INIT_W (16)
    .long DEFAULT_WIN_H                  # APP_DESC_INIT_H (20)
    .long MIN_WIN_W                      # APP_DESC_MIN_W (24)
    .long MIN_WIN_H                      # APP_DESC_MIN_H (28)
    .long 0                              # APP_DESC_MAX_W (32) -> default 3840
    .long 0                              # APP_DESC_MAX_H (36) -> default 2160
    .quad calc_on_init                   # APP_DESC_ON_INIT (40)
    .quad render_ui                      # APP_DESC_ON_RENDER (48)
    .quad calc_on_motion                 # APP_DESC_ON_MOTION (56)
    .quad calc_on_bpress                 # APP_DESC_ON_BPRESS (64)
    .quad calc_on_brelease               # APP_DESC_ON_BREL (72)
    .quad calc_on_key                    # APP_DESC_ON_KEY (80)
    .quad calc_on_resize                 # APP_DESC_ON_RESIZE (88)

# Dynamic Keypad & Display Card Layout Geometry
kp_btn_w:       .long 89
kp_btn_h:       .long 66
kp_stride_x:    .long 99
kp_stride_y:    .long 74
kp_x0:          .long 17
kp_y0:          .long 218
card_h:         .long 140

# UI & Mode State
curr_mode:      .long 0                  # 0=Basic, 1=Scientific, 2=Programmer
curr_base:      .long 0                  # 0=HEX, 1=DEC, 2=OCT, 3=BIN
menu_open:      .long 0
hover_menu:     .long -1
hb_hover_mask:  .long 0
hist_btn_hover: .long 0
active_btn:     .long -1
dump_mock:      .long 0

history_count:  .long 0
history_open:   .long 0
history_hover:  .long -1
history_entries:.skip 8 * 64

# Calculator Core State
pending_op:     .long 0
clr_next:       .long 0
acc_val:        .double 0.0
acc_int:        .quad 0

disp_buf:       .skip 64
hist_buf:       .skip 128
hex_buf:        .skip 32
dec_buf:        .skip 32
oct_buf:        .skip 32
bin_buf:        .skip 64
preview_buf:    .skip 256
paren_depth:    .long 0
paren_stack_acc:.skip 16 * 8
paren_stack_op: .skip 16 * 4

# ==============================================================================
# Text Section (.text)
# ==============================================================================
.section .text

# ------------------------------------------------------------------------------
# _start:
# Handles app-specific CLI flags (-v/--version, -h/--help, extended --dump)
# and hands execution off to assembly-ui's ui_run.
# ------------------------------------------------------------------------------
_start:
    mov %rsp, %r12                       # %r12 = original stack ptr (argc/argv/envp)
    mov (%r12), %rcx                     # %rcx = argc
    cmp $2, %rcx
    jl .launch_ui

    mov 16(%r12), %rsi                   # argv[1]
    cmpb $'-', (%rsi)
    jne .launch_ui

    # -v
    cmpb $'v', 1(%rsi)
    jne .chk_long_v
    cmpb $0, 2(%rsi)
    je .print_version

.chk_long_v:
    cmpb $'-', 1(%rsi)
    jne .chk_h
    cmpb $'v', 2(%rsi)
    jne .chk_long_dump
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
    jne .launch_ui
    cmpb $0, 2(%rsi)
    je .print_help

.chk_long_h:
    cmpb $'h', 2(%rsi)
    jne .launch_ui
    cmpb $'e', 3(%rsi)
    jne .launch_ui
    cmpb $'l', 4(%rsi)
    jne .launch_ui
    cmpb $'p', 5(%rsi)
    jne .launch_ui
    cmpb $0, 6(%rsi)
    je .print_help
    jmp .launch_ui

.chk_long_dump:
    cmpb $'d', 2(%rsi)
    jne .chk_long_h
    cmpb $'u', 3(%rsi)
    jne .chk_long_h
    cmpb $'m', 4(%rsi)
    jne .chk_long_h
    cmpb $'p', 5(%rsi)
    jne .chk_long_h
    cmpb $0, 6(%rsi)
    jne .chk_long_h

    cmp $3, %rcx
    jl .launch_ui

    movl $1, dump_mock(%rip)

    # Optional mode in argv[3] (0=Basic, 1=Scientific, 2=Programmer)
    cmp $4, %rcx
    jl .dump_prep_stack
    mov 32(%r12), %rsi
    movzbq (%rsi), %rdx
    sub $'0', %rdx
    cmp $0, %edx
    jl .chk_dump_pop
    cmp $2, %edx
    jg .chk_dump_pop
    mov %edx, curr_mode(%rip)

.chk_dump_pop:
    # Optional popover flag in argv[4] ('m' or 'h')
    cmp $5, %rcx
    jl .dump_prep_stack
    mov 40(%r12), %rsi
    cmpb $'m', (%rsi)
    je .dump_set_menu
    cmpb $'h', (%rsi)
    je .dump_set_hist
    jmp .chk_dump_size

.dump_set_menu:
    movl $1, menu_open(%rip)
    jmp .chk_dump_size

.dump_set_hist:
    movl $1, history_open(%rip)
    movl $3, history_count(%rip)
    # Mock entry 0: "12 + 4 =" -> "16"
    lea history_entries(%rip), %rdi
    movb $'1', (%rdi); movb $'2', 1(%rdi); movb $' ', 2(%rdi); movb $'+', 3(%rdi)
    movb $' ', 4(%rdi); movb $'4', 5(%rdi); movb $' ', 6(%rdi); movb $'=', 7(%rdi); movb $0, 8(%rdi)
    lea history_entries+32(%rip), %rdi
    movb $'1', (%rdi); movb $'6', 1(%rdi); movb $0, 2(%rdi)
    # Mock entry 1: "sin(45) =" -> "0.7071"
    lea history_entries+64(%rip), %rdi
    movb $'s', (%rdi); movb $'i', 1(%rdi); movb $'n', 2(%rdi); movb $('('), 3(%rdi)
    movb $'4', 4(%rdi); movb $'5', 5(%rdi); movb $(')'), 6(%rdi); movb $' ', 7(%rdi)
    movb $'=', 8(%rdi); movb $0, 9(%rdi)
    lea history_entries+96(%rip), %rdi
    movb $'0', (%rdi); movb $'.', 1(%rdi); movb $'7', 2(%rdi); movb $'0', 3(%rdi)
    movb $'7', 4(%rdi); movb $'1', 5(%rdi); movb $0, 6(%rdi)
    # Mock entry 2: "710 + 710 =" -> "1420"
    lea history_entries+128(%rip), %rdi
    movb $'7', (%rdi); movb $'1', 1(%rdi); movb $'0', 2(%rdi); movb $' ', 3(%rdi)
    movb $'+', 4(%rdi); movb $' ', 5(%rdi); movb $'7', 6(%rdi); movb $'1', 7(%rdi)
    movb $'0', 8(%rdi); movb $' ', 9(%rdi); movb $'=', 10(%rdi); movb $0, 11(%rdi)
    lea history_entries+160(%rip), %rdi
    movb $'1', (%rdi); movb $'4', 1(%rdi); movb $'2', 2(%rdi); movb $'0', 3(%rdi); movb $0, 4(%rdi)

.chk_dump_size:
    # Optional width/height in argv[5], argv[6]
    mov (%r12), %rcx
    cmp $7, %rcx
    jl .dump_prep_stack
    mov 48(%r12), %rdi
    call ui_parse_uint
    cmp $MIN_WIN_W, %eax; jl 1f
    cmp $UI_MAX_WIN_W, %eax; jg 1f
    mov %eax, app_desc+APP_DESC_INIT_W(%rip)
1:
    mov 56(%r12), %rdi
    call ui_parse_uint
    cmp $MIN_WIN_H, %eax; jl .dump_prep_stack
    cmp $UI_MAX_WIN_H, %eax; jg .dump_prep_stack
    mov %eax, app_desc+APP_DESC_INIT_H(%rip)

.dump_prep_stack:
    # Forward normalized 3-arg stack frame [3, argv[0], "--dump", argv[2], 0, 0] to ui_run
    sub $48, %rsp
    movq $3, 0(%rsp)
    mov 8(%r12), %rax
    mov %rax, 8(%rsp)
    lea str_dump_flag(%rip), %rax
    mov %rax, 16(%rsp)
    mov 24(%r12), %rax
    mov %rax, 24(%rsp)
    movq $0, 32(%rsp)
    movq $0, 40(%rsp)
    mov %rsp, %rdi
    lea app_desc(%rip), %rsi
    jmp ui_run

.launch_ui:
    mov %r12, %rdi
    lea app_desc(%rip), %rsi
    jmp ui_run

.print_version:
    mov $SYS_WRITE, %rax
    mov $1, %rdi
    lea str_version(%rip), %rsi
    mov $STR_VERSION_LEN, %rdx
    syscall
    jmp ui_quit

.print_help:
    mov $SYS_WRITE, %rax
    mov $1, %rdi
    lea str_help(%rip), %rsi
    mov $STR_HELP_LEN, %rdx
    syscall
    jmp ui_quit

# ------------------------------------------------------------------------------
# calc_on_init:
# Initializes calculator buffers (or dump mocks) and initial layout.
# ------------------------------------------------------------------------------
calc_on_init:
    push %rbp
    mov %rsp, %rbp

    cmpl $0, dump_mock(%rip)
    je .coi_normal

    lea disp_buf(%rip), %rdi
    mov curr_mode(%rip), %eax
    cmp $1, %eax
    je .mock_adv
    cmp $2, %eax
    je .mock_prog

    # Basic mode mock: "1420", history "710 + 710 = 1420"
    movb $'1', (%rdi); movb $'4', 1(%rdi); movb $'2', 2(%rdi); movb $'0', 3(%rdi); movb $0, 4(%rdi)
    lea hist_buf(%rip), %rsi
    movb $'7', (%rsi); movb $'1', 1(%rsi); movb $'0', 2(%rsi); movb $' ', 3(%rsi)
    movb $'+', 4(%rsi); movb $' ', 5(%rsi); movb $'7', 6(%rsi); movb $'1', 7(%rsi)
    movb $'0', 8(%rsi); movb $' ', 9(%rsi); movb $'=', 10(%rsi); movb $' ', 11(%rsi)
    movb $'1', 12(%rsi); movb $'4', 13(%rsi); movb $'2', 14(%rsi); movb $'0', 15(%rsi); movb $0, 16(%rsi)
    jmp .coi_layout

.mock_adv:
    # Scientific mode mock: "0.7071", history "sin(45) = 0.7071"
    movb $'0', (%rdi); movb $'.', 1(%rdi); movb $'7', 2(%rdi)
    movb $'0', 3(%rdi); movb $'7', 4(%rdi); movb $'1', 5(%rdi); movb $0, 6(%rdi)
    lea hist_buf(%rip), %rsi
    movb $'s', (%rsi); movb $'i', 1(%rsi); movb $'n', 2(%rsi); movb $('('), 3(%rsi)
    movb $'4', 4(%rsi); movb $'5', 5(%rsi); movb $(')'), 6(%rsi); movb $' ', 7(%rsi)
    movb $'=', 8(%rsi); movb $' ', 9(%rsi); movb $'0', 10(%rsi); movb $'.', 11(%rsi)
    movb $'7', 12(%rsi); movb $'0', 13(%rsi); movb $'7', 14(%rsi); movb $'1', 15(%rsi); movb $0, 16(%rsi)
    jmp .coi_layout

.mock_prog:
    # Programmer mode mock: "255" with synchronous 4-base updates
    movb $'2', (%rdi); movb $'5', 1(%rdi); movb $'5', 2(%rdi); movb $0, 3(%rdi)
    call update_prog_readouts
    jmp .coi_layout

.coi_normal:
    lea disp_buf(%rip), %rdi
    movb $'0', (%rdi)
    movb $0, 1(%rdi)
    call update_prog_readouts

.coi_layout:
    call calc_current_layout
    leave
    ret

calc_on_resize:
    jmp calc_current_layout

# ------------------------------------------------------------------------------
# calc_current_layout:
# Dynamically computes keypad button sizes, strides, grid origin (kp_x0, kp_y0),
# and display card height based on win_w, win_h, and curr_mode.
# ------------------------------------------------------------------------------
calc_current_layout:
    push %rbp
    mov %rsp, %rbp

    mov curr_mode(%rip), %eax
    cmp $1, %eax
    je .ly_adv
    cmp $2, %eax
    je .ly_prog

    # Mode 0 (Basic): cols = 4, margin = 16, gap_x = 10
    mov $4, %r8d
    mov $16, %r9d
    mov $10, %r10d
    jmp .ly_calc_x

.ly_adv:
    # Mode 1 (Scientific): cols = 6, margin = 11, gap_x = 10
    mov $6, %r8d
    mov $11, %r9d
    mov $10, %r10d
    jmp .ly_calc_x

.ly_prog:
    # Mode 2 (Programmer): cols = 5, margin = 16, gap_x = 8
    mov $5, %r8d
    mov $16, %r9d
    mov $8, %r10d

.ly_calc_x:
    mov win_w(%rip), %eax
    mov %r9d, %ecx
    shl $1, %ecx
    sub %ecx, %eax                       # avail_w = win_w - 2 * margin
    mov %eax, %r11d

    lea -1(%r8), %ecx
    imul %r10d, %ecx                     # total_gaps = (cols - 1) * gap_x

    sub %ecx, %eax
    xor %edx, %edx
    div %r8d                             # btn_w = (avail_w - total_gaps) / cols
    mov %eax, kp_btn_w(%rip)

    add %r10d, %eax
    mov %eax, kp_stride_x(%rip)

    mov kp_btn_w(%rip), %eax
    imul %r8d, %eax
    add %ecx, %eax                       # used_w = cols * btn_w + total_gaps

    mov %r11d, %ecx
    sub %eax, %ecx
    sar $1, %ecx
    add %r9d, %ecx
    mov %ecx, kp_x0(%rip)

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
    mov kp_stride_y(%rip), %eax
    imul $6, %eax
    add $18, %eax
    mov win_h(%rip), %ecx
    sub %eax, %ecx
    mov %ecx, kp_y0(%rip)

    sub $78, %ecx
    mov %ecx, card_h(%rip)

    leave
    ret

# ------------------------------------------------------------------------------
# render_ui:
# Master compositor using assembly-ui primitives.
# ------------------------------------------------------------------------------
render_ui:
    push %rbp
    mov %rsp, %rbp

    call calc_current_layout

    # 1. Window background & 16px rounded frame
    mov $COL_BG, %edi
    mov $COL_WIN_BORDER, %esi
    call gfx_draw_window_bg

    # 2. HeaderBar (menu button, centered mode title, close button)
    mov curr_mode(%rip), %eax
    cmp $1, %eax
    je .t_adv
    cmp $2, %eax
    je .t_prog
    lea str_basic_title(%rip), %rdi
    jmp .t_draw
.t_adv:
    lea str_adv_title(%rip), %rdi
    jmp .t_draw
.t_prog:
    lea str_prog_title(%rip), %rdi
.t_draw:
    mov $1, %esi                         # show_menu_btn = 1
    mov hb_hover_mask(%rip), %edx
    call gfx_draw_headerbar

    # 3. History Button (x = win_w - 92, y=8, w=36, h=34, r=10)
    mov win_w(%rip), %edi
    sub $92, %edi
    mov $8, %esi
    mov $36, %edx
    mov $34, %ecx
    mov $COL_BTN_IDLE, %r8d
    cmpl $1, history_open(%rip)
    jne .hb_chk_hov
    mov $COL_ACCENT, %r8d
    jmp .hb_draw
.hb_chk_hov:
    cmpl $0, hist_btn_hover(%rip)
    je .hb_draw
    mov $COL_BTN_HOVER, %r8d
.hb_draw:
    mov $COL_BTN_BORDER, %r9d
    sub $8, %rsp
    movq $10, (%rsp)
    call draw_squircle
    add $8, %rsp

    mov win_w(%rip), %edi
    sub $74, %edi
    mov $25, %esi
    call draw_clock_icon

    # 4. Inset Display Card (x=16, y=62, w=win_w-32, h=card_h, r=14)
    mov $16, %edi
    mov $62, %esi
    mov win_w(%rip), %edx
    sub $32, %edx
    mov card_h(%rip), %ecx
    mov $COL_CARD_BG, %r8d
    mov $COL_CARD_BORDER, %r9d
    sub $8, %rsp
    movq $14, (%rsp)
    call draw_squircle
    add $8, %rsp

    # 5. Render inside Display Card based on Mode
    mov curr_mode(%rip), %eax
    cmp $2, %eax
    je .render_disp_prog

    # --- Basic / Scientific Mode Display ---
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

    # Main active input string (scale 3 if fits inside display card, else scale 2)
    lea disp_buf(%rip), %rdi
    mov $3, %esi
    call gfx_measure_string
    mov win_w(%rip), %ecx
    sub $68, %ecx
    cmp %ecx, %eax
    jg .scale2_disp
    mov win_w(%rip), %edi
    sub $36, %edi
    sub %eax, %edi
    cmp $32, %edi
    jge .x3_ok
    mov $32, %edi
.x3_ok:
    mov $62, %esi
    add card_h(%rip), %esi
    sub $70, %esi
    lea disp_buf(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $3, %r9d
    call draw_string
    jmp .render_keypad

.scale2_disp:
    lea disp_buf(%rip), %rdi
    mov $2, %esi
    call gfx_measure_string
    mov win_w(%rip), %edi
    sub $36, %edi
    sub %eax, %edi
    cmp $32, %edi
    jge .x2_ok
    mov $32, %edi
.x2_ok:
    mov $62, %esi
    add card_h(%rip), %esi
    sub $62, %esi
    lea disp_buf(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $2, %r9d
    call draw_string
    jmp .render_keypad

.render_disp_prog:
    # --- Programmer Mode Live 4-Base Inspector ---
    mov $32, %edi
    mov $72, %esi
    lea disp_buf(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $2, %r9d
    call draw_string

    # HEX row (y=114)
    mov $32, %edi; mov $114, %esi; lea str_hex_lbl(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d; cmpl $0, curr_base(%rip); jne 1f; mov $COL_ACCENT, %r8d
1:  mov $1, %r9d; call draw_string
    mov $74, %edi; mov $114, %esi; lea hex_buf(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d; cmpl $0, curr_base(%rip); jne 1f; mov $COL_TEXT_PRI, %r8d
1:  mov $1, %r9d; call draw_string

    # DEC row (y=134)
    mov $32, %edi; mov $134, %esi; lea str_dec_lbl(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d; cmpl $1, curr_base(%rip); jne 1f; mov $COL_ACCENT, %r8d
1:  mov $1, %r9d; call draw_string
    mov $74, %edi; mov $134, %esi; lea dec_buf(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d; cmpl $1, curr_base(%rip); jne 1f; mov $COL_TEXT_PRI, %r8d
1:  mov $1, %r9d; call draw_string

    # OCT row (y=154)
    mov $32, %edi; mov $154, %esi; lea str_oct_lbl(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d; cmpl $2, curr_base(%rip); jne 1f; mov $COL_ACCENT, %r8d
1:  mov $1, %r9d; call draw_string
    mov $74, %edi; mov $154, %esi; lea oct_buf(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d; cmpl $2, curr_base(%rip); jne 1f; mov $COL_TEXT_PRI, %r8d
1:  mov $1, %r9d; call draw_string

    # BIN row (y=174)
    mov $32, %edi; mov $174, %esi; lea str_bin_lbl(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d; cmpl $3, curr_base(%rip); jne 1f; mov $COL_ACCENT, %r8d
1:  mov $1, %r9d; call draw_string
    mov $74, %edi; mov $174, %esi; lea bin_buf(%rip), %rdx
    mov $COL_TEXT_SEC, %r8d; cmpl $3, curr_base(%rip); jne 1f; mov $COL_TEXT_PRI, %r8d
1:  mov $1, %r9d; call draw_string

.render_keypad:
    mov curr_mode(%rip), %eax
    cmp $1, %eax; je .draw_adv_keys
    cmp $2, %eax; je .draw_prog_keys
    call render_basic_keys
    jmp .check_popover
.draw_adv_keys:
    call render_adv_keys
    jmp .check_popover
.draw_prog_keys:
    call render_prog_keys

.check_popover:
    cmpl $0, history_open(%rip)
    jz .chk_m_pop
    call render_history_popover
.chk_m_pop:
    cmpl $0, menu_open(%rip)
    jz .ui_done
    call render_popover
.ui_done:
    leave
    ret

# ------------------------------------------------------------------------------
# Keypad Grid Renderers
# ------------------------------------------------------------------------------
render_basic_keys:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13
    push %r14
    push %rbx

    xor %r12d, %r12d
.bk_loop:
    cmp $24, %r12d
    jge .bk_done

    mov %r12d, %eax
    xor %edx, %edx
    mov $4, %ecx
    div %ecx
    mov %eax, %r13d                      # row
    mov %edx, %r14d                      # col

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
    mov $COL_DEST, %r8d
    jmp .b_color_ok
.b_not_c:
    cmp $23, %r12d; je .b_is_eq
    cmp $7, %r12d;  je .b_is_acc
    cmp $11, %r12d; je .b_is_acc
    cmp $15, %r12d; je .b_is_acc
    cmp $19, %r12d; je .b_is_acc
    jmp .b_color_ok
.b_is_eq:
    mov $COL_EQUALS, %r8d
    jmp .b_color_ok
.b_is_acc:
    mov $COL_ACCENT, %r8d
.b_color_ok:
    push %rdi
    push %rsi
    sub $8, %rsp
    movq $12, (%rsp)
    call draw_squircle
    add $8, %rsp
    pop %rsi
    pop %rdi

    cmp $6, %r12d
    je .bk_lbl_sqr

    lea basic_key_labels(%rip), %rax
    movzbq (%rax, %r12), %rbx
    push %rdi
    push %rsi
    mov %ebx, %edi
    mov $2, %esi
    call gfx_measure_glyph
    pop %rsi
    pop %rdi
    mov kp_btn_w(%rip), %edx
    sub %eax, %edx
    shr $1, %edx
    add %edx, %edi
    mov kp_btn_h(%rip), %eax
    sub $32, %eax
    shr $1, %eax
    add %eax, %esi
    mov %ebx, %edx
    mov $COL_TEXT_PRI, %r8d
    cmp $23, %r12d
    jne .bk_draw_g
    mov $COL_EQUALS_TEXT, %r8d
.bk_draw_g:
    mov $2, %r9d
    call draw_glyph
    jmp .bk_next

.bk_lbl_sqr:
    push %rdi
    push %rsi
    lea str_lbl_sqr(%rip), %rdi
    mov $1, %esi
    call gfx_measure_string
    pop %rsi
    pop %rdi
    mov kp_btn_w(%rip), %edx
    sub %eax, %edx
    shr $1, %edx
    add %edx, %edi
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
    pop %rbx
    pop %r14
    pop %r13
    pop %r12
    leave
    ret

render_adv_keys:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13
    push %r14
    push %rbx

    xor %r12d, %r12d
.ak_loop:
    cmp $36, %r12d
    jge .ak_done

    mov %r12d, %eax
    xor %edx, %edx
    mov $6, %ecx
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

    cmp $2, %r12d
    jne .ak_not_c
    mov $COL_DEST, %r8d
    jmp .ak_col_ok
.ak_not_c:
    cmp $35, %r12d; je .ak_is_eq
    cmp $11, %r12d; je .ak_is_acc
    cmp $17, %r12d; je .ak_is_acc
    cmp $23, %r12d; je .ak_is_acc
    cmp $29, %r12d; je .ak_is_acc
    jmp .ak_col_ok
.ak_is_eq:
    mov $COL_EQUALS, %r8d
    jmp .ak_col_ok
.ak_is_acc:
    mov $COL_ACCENT, %r8d
.ak_col_ok:
    push %rdi
    push %rsi
    sub $8, %rsp
    movq $12, (%rsp)
    call draw_squircle
    add $8, %rsp
    pop %rsi
    pop %rdi

    cmp $0, %r12d;  je .ak_lbl_sin
    cmp $1, %r12d;  je .ak_lbl_ln
    cmp $6, %r12d;  je .ak_lbl_cos
    cmp $7, %r12d;  je .ak_lbl_log
    cmp $10, %r12d; je .ak_lbl_sqr
    cmp $12, %r12d; je .ak_lbl_tan
    cmp $24, %r12d; je .ak_lbl_inv
    cmp $25, %r12d; je .ak_lbl_abs
    cmp $30, %r12d; je .ak_lbl_fact
    cmp $31, %r12d; je .ak_lbl_10x

    lea adv_key_types(%rip), %rax
    movzbq (%rax, %r12), %rbx
    push %rdi
    push %rsi
    mov %ebx, %edi
    mov $2, %esi
    call gfx_measure_glyph
    pop %rsi
    pop %rdi
    mov kp_btn_w(%rip), %edx
    sub %eax, %edx
    shr $1, %edx
    add %edx, %edi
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

.ak_lbl_sin:  lea str_lbl_sin(%rip), %rbx;  jmp .ak_draw_str
.ak_lbl_cos:  lea str_lbl_cos(%rip), %rbx;  jmp .ak_draw_str
.ak_lbl_tan:  lea str_lbl_tan(%rip), %rbx;  jmp .ak_draw_str
.ak_lbl_log:  lea str_lbl_log(%rip), %rbx;  jmp .ak_draw_str
.ak_lbl_sqr:  lea str_lbl_sqr(%rip), %rbx;  jmp .ak_draw_str
.ak_lbl_inv:  lea str_lbl_inv(%rip), %rbx;  jmp .ak_draw_str
.ak_lbl_abs:  lea str_lbl_abs(%rip), %rbx;  jmp .ak_draw_str
.ak_lbl_ln:   lea str_lbl_ln(%rip), %rbx;   jmp .ak_draw_str
.ak_lbl_fact: lea str_lbl_fact(%rip), %rbx; jmp .ak_draw_str
.ak_lbl_10x:  lea str_lbl_10x(%rip), %rbx

.ak_draw_str:
    push %rdi
    push %rsi
    mov %rbx, %rdi
    mov $1, %esi
    call gfx_measure_string
    pop %rsi
    pop %rdi
    mov kp_btn_w(%rip), %edx
    sub %eax, %edx
    shr $1, %edx
    add %edx, %edi
    mov kp_btn_h(%rip), %eax
    sub $16, %eax
    shr $1, %eax
    add %eax, %esi
    mov %rbx, %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $1, %r9d
    call draw_string

.ak_next:
    inc %r12d
    jmp .ak_loop

.ak_done:
    pop %rbx
    pop %r14
    pop %r13
    pop %r12
    leave
    ret

render_prog_keys:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13
    push %r14
    push %rbx

    xor %r12d, %r12d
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

    cmp $4, %r12d
    jne .pk_not_c
    mov $COL_DEST, %r8d
    jmp .pk_col_ok
.pk_not_c:
    cmp $27, %r12d; je .pk_is_eq
    cmp $14, %r12d; je .pk_is_acc
    cmp $19, %r12d; je .pk_is_acc
    cmp $24, %r12d; je .pk_is_acc
    cmp $29, %r12d; je .pk_is_acc
    jmp .pk_col_ok
.pk_is_eq:
    mov $COL_EQUALS, %r8d
    jmp .pk_col_ok
.pk_is_acc:
    mov $COL_ACCENT, %r8d
.pk_col_ok:
    push %rdi
    push %rsi
    sub $8, %rsp
    movq $12, (%rsp)
    call draw_squircle
    add $8, %rsp
    pop %rsi
    pop %rdi

    cmp $5, %r12d; je .pk_lbl_shl
    cmp $6, %r12d; je .pk_lbl_shr

    lea prog_key_types(%rip), %rax
    movzbq (%rax, %r12), %rbx
    push %rdi
    push %rsi
    mov %ebx, %edi
    mov $2, %esi
    call gfx_measure_glyph
    pop %rsi
    pop %rdi
    mov kp_btn_w(%rip), %edx
    sub %eax, %edx
    shr $1, %edx
    add %edx, %edi
    mov kp_btn_h(%rip), %eax
    sub $32, %eax
    shr $1, %eax
    add %eax, %esi
    mov %ebx, %edx
    mov $COL_TEXT_PRI, %r8d
    cmp $27, %r12d
    jne .pk_draw_g
    mov $COL_EQUALS_TEXT, %r8d
.pk_draw_g:
    mov $2, %r9d
    call draw_glyph
    jmp .pk_next

.pk_lbl_shl: lea str_lbl_shl(%rip), %rbx; jmp .pk_draw_2
.pk_lbl_shr: lea str_lbl_shr(%rip), %rbx
.pk_draw_2:
    push %rdi
    push %rsi
    mov %rbx, %rdi
    mov $2, %esi
    call gfx_measure_string
    pop %rsi
    pop %rdi
    mov kp_btn_w(%rip), %edx
    sub %eax, %edx
    shr $1, %edx
    add %edx, %edi
    mov kp_btn_h(%rip), %eax
    sub $32, %eax
    shr $1, %eax
    add %eax, %esi
    mov %rbx, %rdx
    mov $COL_TEXT_PRI, %r8d
    mov $2, %r9d
    call draw_string

.pk_next:
    inc %r12d
    jmp .pk_loop

.pk_done:
    pop %rbx
    pop %r14
    pop %r13
    pop %r12
    leave
    ret

# ------------------------------------------------------------------------------
# Mode Popover Menu
# ------------------------------------------------------------------------------
render_popover:
    push %rbp
    mov %rsp, %rbp

    mov $12, %edi; mov $52, %esi; mov $230, %edx; mov $176, %ecx
    mov $COL_POPOVER_BG, %r8d; mov $COL_POPOVER_BRD, %r9d
    sub $8, %rsp; movq $14, (%rsp); call draw_squircle; add $8, %rsp

    # Item 0: Basic Mode
    cmpl $0, hover_menu(%rip); jne .m0_nh
    mov $16, %edi; mov $56, %esi; mov $222, %edx; mov $36, %ecx
    mov $COL_POPOVER_HOV, %r8d; mov $COL_POPOVER_HOV, %r9d
    sub $8, %rsp; movq $8, (%rsp); call draw_squircle; add $8, %rsp
.m0_nh:
    mov $135, %edx
    cmpl $0, curr_mode(%rip); jne 1f; mov $134, %edx
1:  mov $24, %edi; mov $66, %esi; mov $COL_ACCENT, %r8d; mov $1, %r9d; call draw_glyph
    mov $44, %edi; mov $66, %esi; lea str_menu_basic(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d; mov $1, %r9d; call draw_string

    # Item 1: Scientific Mode
    cmpl $1, hover_menu(%rip); jne .m1_nh
    mov $16, %edi; mov $94, %esi; mov $222, %edx; mov $36, %ecx
    mov $COL_POPOVER_HOV, %r8d; mov $COL_POPOVER_HOV, %r9d
    sub $8, %rsp; movq $8, (%rsp); call draw_squircle; add $8, %rsp
.m1_nh:
    mov $135, %edx
    cmpl $1, curr_mode(%rip); jne 1f; mov $134, %edx
1:  mov $24, %edi; mov $104, %esi; mov $COL_ACCENT, %r8d; mov $1, %r9d; call draw_glyph
    mov $44, %edi; mov $104, %esi; lea str_menu_adv(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d; mov $1, %r9d; call draw_string

    # Item 2: Programmer Mode
    cmpl $2, hover_menu(%rip); jne .m2_nh
    mov $16, %edi; mov $132, %esi; mov $222, %edx; mov $36, %ecx
    mov $COL_POPOVER_HOV, %r8d; mov $COL_POPOVER_HOV, %r9d
    sub $8, %rsp; movq $8, (%rsp); call draw_squircle; add $8, %rsp
.m2_nh:
    mov $135, %edx
    cmpl $2, curr_mode(%rip); jne 1f; mov $134, %edx
1:  mov $24, %edi; mov $142, %esi; mov $COL_ACCENT, %r8d; mov $1, %r9d; call draw_glyph
    mov $44, %edi; mov $142, %esi; lea str_menu_prog(%rip), %rdx
    mov $COL_TEXT_PRI, %r8d; mov $1, %r9d; call draw_string

    # Separator
    mov $20, %edi; mov $172, %esi; mov $214, %edx; mov $1, %ecx
    mov $COL_POPOVER_BRD, %r8d; call draw_rect

    # Item 3: Clear History
    cmpl $3, hover_menu(%rip); jne .m3_nh
    mov $16, %edi; mov $178, %esi; mov $222, %edx; mov $36, %ecx
    mov $COL_POPOVER_HOV, %r8d; mov $COL_POPOVER_HOV, %r9d
    sub $8, %rsp; movq $8, (%rsp); call draw_squircle; add $8, %rsp
.m3_nh:
    mov $44, %edi; mov $188, %esi; lea str_menu_clear(%rip), %rdx
    mov $COL_DEST, %r8d; mov $1, %r9d; call draw_string

    leave
    ret

# ------------------------------------------------------------------------------
# Calculation History Journal & Popover
# ------------------------------------------------------------------------------
commit_history:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13

    cmpb $0, hist_buf(%rip)
    jz .ch_done

    mov history_count(%rip), %eax
    cmp $8, %eax
    jge .ch_shift
    inc %eax
    mov %eax, history_count(%rip)

.ch_shift:
    mov $7, %ecx
.ch_s_loop:
    cmp $0, %ecx
    jle .ch_insert
    mov %ecx, %eax
    shl $6, %rax
    lea history_entries(%rip), %rdi
    add %rax, %rdi

    mov %ecx, %edx
    dec %edx
    shl $6, %rdx
    lea history_entries(%rip), %rsi
    add %rdx, %rsi

    push %rcx
    mov $16, %ecx
    rep movsl
    pop %rcx

    dec %ecx
    jmp .ch_s_loop

.ch_insert:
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
    call ui_request_redraw

.ch_done:
    pop %r13
    pop %r12
    leave
    ret

clear_history:
    movl $0, history_count(%rip)
    movl $-1, history_hover(%rip)
    movb $0, hist_buf(%rip)
    jmp ui_request_redraw

render_history_popover:
    push %rbp
    mov %rsp, %rbp
    push %r12
    push %r13
    sub $32, %rsp

    mov win_w(%rip), %edi
    sub $376, %edi
    mov %edi, -20(%rbp)

    mov $52, %esi; mov $364, %edx; mov $310, %ecx
    mov $COL_POPOVER_BG, %r8d; mov $COL_POPOVER_BRD, %r9d
    sub $8, %rsp; movq $14, (%rsp); call draw_squircle; add $8, %rsp

    mov -20(%rbp), %edi; add $20, %edi; mov $66, %esi
    lea str_hist_title(%rip), %rdx; mov $COL_TEXT_PRI, %r8d; mov $1, %r9d
    call draw_string

    mov -20(%rbp), %edi; add $12, %edi; mov $88, %esi
    mov $340, %edx; mov $1, %ecx; mov $COL_SEP, %r8d
    call draw_rect

    mov history_count(%rip), %eax
    test %eax, %eax
    jnz .rhp_has_items

    lea str_hist_empty(%rip), %rdi; mov $1, %esi; call gfx_measure_string
    mov $364, %edi; sub %eax, %edi; shr $1, %edi; add -20(%rbp), %edi
    mov $160, %esi; lea str_hist_empty(%rip), %rdx; mov $COL_TEXT_SEC, %r8d; mov $1, %r9d
    call draw_string
    jmp .rhp_bottom

.rhp_has_items:
    xor %r12d, %r12d
.rhp_loop:
    cmp history_count(%rip), %r12d
    jge .rhp_bottom
    cmp $4, %r12d
    jge .rhp_bottom

    mov %r12d, %eax
    imul $42, %eax
    add $94, %eax
    mov %eax, %r13d

    cmp history_hover(%rip), %r12d
    jne .rhp_no_hov
    mov -20(%rbp), %edi; add $8, %edi
    mov %r13d, %esi; mov $348, %edx; mov $38, %ecx
    mov $COL_POPOVER_HOV, %r8d; mov $COL_POPOVER_HOV, %r9d
    sub $8, %rsp; movq $8, (%rsp); call draw_squircle; add $8, %rsp
.rhp_no_hov:

    mov -20(%rbp), %edi; add $20, %edi
    lea 4(%r13), %esi
    mov %r12d, %eax; shl $6, %rax
    lea history_entries(%rip), %rdx; add %rax, %rdx
    mov $COL_TEXT_SEC, %r8d; mov $1, %r9d; call draw_string

    mov -20(%rbp), %edi; add $20, %edi
    lea 20(%r13), %esi
    mov %r12d, %eax; shl $6, %rax
    lea history_entries+32(%rip), %rdx; add %rax, %rdx
    mov $COL_TEXT_PRI, %r8d; mov $1, %r9d; call draw_string

    inc %r12d
    jmp .rhp_loop

.rhp_bottom:
    mov -20(%rbp), %edi; add $12, %edi; mov $268, %esi
    mov $340, %edx; mov $1, %ecx; mov $COL_SEP, %r8d
    call draw_rect

    cmpl $10, history_hover(%rip)
    jne .rhp_no_clrhov
    mov -20(%rbp), %edi; add $8, %edi; mov $274, %esi
    mov $348, %edx; mov $32, %ecx
    mov $COL_POPOVER_HOV, %r8d; mov $COL_POPOVER_HOV, %r9d
    sub $8, %rsp; movq $8, (%rsp); call draw_squircle; add $8, %rsp
.rhp_no_clrhov:

    lea str_hist_clear(%rip), %rdi; mov $1, %esi; call gfx_measure_string
    mov $364, %edi; sub %eax, %edi; shr $1, %edi; add -20(%rbp), %edi
    mov $282, %esi; lea str_hist_clear(%rip), %rdx; mov $COL_DEST, %r8d; mov $1, %r9d
    call draw_string

    add $32, %rsp
    pop %r13
    pop %r12
    leave
    ret

# ==============================================================================
# Application Input Callbacks (Dispatched by assembly-ui)
# ==============================================================================

# ------------------------------------------------------------------------------
# calc_on_motion:
# Inputs: %edi = x, %esi = y (-1, -1 on pointer leave)
# ------------------------------------------------------------------------------
calc_on_motion:
    push %rbp
    mov %rsp, %rbp
    mov %edi, %ecx
    mov %esi, %edx

    # Pointer left window
    cmp $0, %ecx
    jl .cm_leave

    # HeaderBar hover feedback
    movl $0, hb_hover_mask(%rip)
    movl $0, hist_btn_hover(%rip)
    cmp $50, %edx
    jge .cm_chk_popovers

    push %rcx
    push %rdx
    mov $1, %edx
    call ui_headerbar_hit
    pop %rdx
    pop %rcx
    cmp $HB_HIT_MENU, %eax;  jne 1f; movl $1, hb_hover_mask(%rip); jmp .cm_chk_popovers
1:  cmp $HB_HIT_CLOSE, %eax; jne 2f; movl $2, hb_hover_mask(%rip); jmp .cm_chk_popovers
2:
    mov win_w(%rip), %eax
    sub $92, %eax
    cmp %eax, %ecx; jl .cm_chk_popovers
    add $36, %eax
    cmp %eax, %ecx; jg .cm_chk_popovers
    cmp $8, %edx;   jl .cm_chk_popovers
    cmp $42, %edx;  jg .cm_chk_popovers
    movl $1, hist_btn_hover(%rip)

.cm_chk_popovers:
    cmpl $0, history_open(%rip)
    jz .cm_chk_menu

    mov win_w(%rip), %eax
    sub $376, %eax
    cmp %eax, %ecx; jl .cm_no_h_hov
    add $364, %eax
    cmp %eax, %ecx; jg .cm_no_h_hov
    cmp $94, %edx;  jl .cm_chk_h_clr
    cmp $262, %edx; jge .cm_chk_h_clr

    mov %edx, %eax
    sub $94, %eax
    xor %edx, %edx
    mov $42, %esi
    div %esi
    mov %eax, history_hover(%rip)
    jmp .cm_redraw

.cm_chk_h_clr:
    cmp $268, %edx; jl .cm_no_h_hov
    cmp $310, %edx; jg .cm_no_h_hov
    movl $10, history_hover(%rip)
    jmp .cm_redraw

.cm_no_h_hov:
    movl $-1, history_hover(%rip)
    jmp .cm_redraw

.cm_chk_menu:
    cmpl $0, menu_open(%rip)
    jz .cm_redraw

    cmp $12, %ecx;  jl .cm_no_m_hov
    cmp $242, %ecx; jg .cm_no_m_hov
    cmp $56, %edx;  jl .cm_no_m_hov
    cmp $214, %edx; jg .cm_no_m_hov

    mov %edx, %eax
    sub $56, %eax
    xor %edx, %edx
    mov $38, %esi
    div %esi
    mov %eax, hover_menu(%rip)
    jmp .cm_redraw

.cm_no_m_hov:
    movl $-1, hover_menu(%rip)
    jmp .cm_redraw

.cm_leave:
    movl $0, hb_hover_mask(%rip)
    movl $0, hist_btn_hover(%rip)
    movl $-1, hover_menu(%rip)
    movl $-1, history_hover(%rip)

.cm_redraw:
    call ui_request_redraw
    leave
    ret

# ------------------------------------------------------------------------------
# calc_on_bpress:
# Inputs: %edi = x, %esi = y (edge resize already handled by assembly-ui)
# ------------------------------------------------------------------------------
calc_on_bpress:
    push %rbp
    mov %rsp, %rbp
    mov %edi, %ecx
    mov %esi, %edx

    # 1. History Popover Open Check
    cmpl $0, history_open(%rip)
    jz .cbp_chk_menu

    mov win_w(%rip), %eax
    sub $376, %eax
    cmp %eax, %ecx; jl .cbp_close_hist
    add $364, %eax
    cmp %eax, %ecx; jg .cbp_close_hist
    cmp $52, %edx;  jl .cbp_close_hist
    cmp $362, %edx; jg .cbp_close_hist

    cmp $94, %edx;  jl .cbp_chk_hist_clr
    cmp $262, %edx; jge .cbp_chk_hist_clr

    mov %edx, %eax
    sub $94, %eax
    xor %edx, %edx
    mov $42, %esi
    div %esi
    cmp history_count(%rip), %eax
    jge .cbp_close_hist

    shl $6, %rax
    lea history_entries+32(%rip), %rsi
    add %rax, %rsi
    lea disp_buf(%rip), %rdi
.cbp_h_copy:
    movb (%rsi), %al
    movb %al, (%rdi)
    inc %rsi
    inc %rdi
    test %al, %al
    jnz .cbp_h_copy

    cmpl $2, curr_mode(%rip)
    jne 1f
    call update_prog_readouts
1:  movl $1, clr_next(%rip)
    jmp .cbp_close_hist

.cbp_chk_hist_clr:
    cmp $268, %edx; jl .cbp_close_hist
    cmp $310, %edx; jg .cbp_close_hist
    call clear_history

.cbp_close_hist:
    movl $0, history_open(%rip)
    call ui_request_redraw
    leave
    ret

.cbp_chk_menu:
    # 2. Mode Popover Open Check
    cmpl $0, menu_open(%rip)
    jz .cbp_chk_header

    cmp $12, %ecx;  jl .cbp_close_menu
    cmp $242, %ecx; jg .cbp_close_menu
    cmp $56, %edx;  jl .cbp_close_menu
    cmp $214, %edx; jg .cbp_close_menu

    mov %edx, %eax
    sub $56, %eax
    xor %edx, %edx
    mov $38, %esi
    div %esi
    cmp $0, %eax; je .cbp_set_basic
    cmp $1, %eax; je .cbp_set_adv
    cmp $2, %eax; je .cbp_set_prog
    cmp $3, %eax; je .cbp_clr_hist
    jmp .cbp_close_menu

.cbp_set_basic: movl $0, curr_mode(%rip); jmp .cbp_close_menu
.cbp_set_adv:   movl $1, curr_mode(%rip); jmp .cbp_close_menu
.cbp_set_prog:  movl $2, curr_mode(%rip); jmp .cbp_close_menu
.cbp_clr_hist:  movb $0, hist_buf(%rip)
.cbp_close_menu:
    movl $0, menu_open(%rip)
    call ui_request_redraw
    leave
    ret

.cbp_chk_header:
    cmp $50, %edx
    jge .cbp_chk_display

    # History button check (win_w-92 .. win_w-56, y: 8..42)
    mov win_w(%rip), %eax
    sub $92, %eax
    cmp %eax, %ecx; jl .cbp_hb_hit
    add $36, %eax
    cmp %eax, %ecx; jg .cbp_hb_hit
    cmp $8, %edx;   jl .cbp_hb_hit
    cmp $42, %edx;  jg .cbp_hb_hit
    movl $0, menu_open(%rip)
    xorl $1, history_open(%rip)
    call ui_request_redraw
    leave
    ret

.cbp_hb_hit:
    mov %ecx, %edi
    mov %edx, %esi
    mov $1, %edx
    call ui_headerbar_hit
    cmp $HB_HIT_CLOSE, %eax; je ui_quit
    cmp $HB_HIT_MENU, %eax;  je .cbp_toggle_menu
    cmp $HB_HIT_DRAG, %eax;  je .cbp_drag
    leave
    ret

.cbp_toggle_menu:
    movl $0, history_open(%rip)
    xorl $1, menu_open(%rip)
    call ui_request_redraw
    leave
    ret

.cbp_drag:
    leave
    jmp ui_start_drag

.cbp_chk_display:
    # Click on history row inside Display Card (y: 62..96)
    cmp $62, %edx; jl .cbp_chk_prog_bases
    cmp $96, %edx; jge .cbp_chk_prog_bases
    movl $0, menu_open(%rip)
    movl $1, history_open(%rip)
    call ui_request_redraw
    leave
    ret

.cbp_chk_prog_bases:
    cmpl $2, curr_mode(%rip)
    jne .cbp_chk_keypad
    cmp $108, %edx; jl .cbp_chk_keypad
    cmp $192, %edx; jge .cbp_chk_keypad

    mov %edx, %eax
    sub $108, %eax
    xor %edx, %edx
    mov $20, %esi
    div %esi
    cmp $3, %eax
    jle 1f
    mov $3, %eax
1:
    push %rax
    call parse_int64
    pop %rcx
    mov %ecx, curr_base(%rip)
    mov %rax, %rdi
    lea disp_buf(%rip), %rsi
    call format_current_base
    call update_prog_readouts
    call ui_request_redraw
    leave
    ret

.cbp_chk_keypad:
    mov kp_y0(%rip), %eax
    cmp %eax, %edx
    jl .cbp_ret

    mov curr_mode(%rip), %eax
    cmp $1, %eax; je .cbp_click_adv
    cmp $2, %eax; je .cbp_click_prog

    # Basic 4x6 grid
    mov %ecx, %eax
    sub kp_x0(%rip), %eax
    js .cbp_ret
    xor %ecx, %ecx
    mov %edx, %r8d
    xor %edx, %edx
    divl kp_stride_x(%rip)
    cmp $4, %eax
    jge .cbp_ret
    mov %eax, %r9d                       # col

    mov %r8d, %eax
    sub kp_y0(%rip), %eax
    js .cbp_ret
    xor %edx, %edx
    divl kp_stride_y(%rip)
    cmp $6, %eax
    jge .cbp_ret

    imul $4, %eax, %eax
    add %r9d, %eax
    call exec_basic_key
    call ui_request_redraw
    leave
    ret

.cbp_click_adv:
    # Scientific 6x6 grid
    mov %ecx, %eax
    sub kp_x0(%rip), %eax
    js .cbp_ret
    mov %edx, %r8d
    xor %edx, %edx
    divl kp_stride_x(%rip)
    cmp $6, %eax
    jge .cbp_ret
    mov %eax, %r9d

    mov %r8d, %eax
    sub kp_y0(%rip), %eax
    js .cbp_ret
    xor %edx, %edx
    divl kp_stride_y(%rip)
    cmp $6, %eax
    jge .cbp_ret

    imul $6, %eax, %eax
    add %r9d, %eax
    call exec_adv_key
    call ui_request_redraw
    leave
    ret

.cbp_click_prog:
    # Programmer 5x6 grid
    mov %ecx, %eax
    sub kp_x0(%rip), %eax
    js .cbp_ret
    mov %edx, %r8d
    xor %edx, %edx
    divl kp_stride_x(%rip)
    cmp $5, %eax
    jge .cbp_ret
    mov %eax, %r9d

    mov %r8d, %eax
    sub kp_y0(%rip), %eax
    js .cbp_ret
    xor %edx, %edx
    divl kp_stride_y(%rip)
    cmp $6, %eax
    jge .cbp_ret

    imul $5, %eax, %eax
    add %r9d, %eax
    call exec_prog_key
    call ui_request_redraw

.cbp_ret:
    leave
    ret

# ------------------------------------------------------------------------------
# calc_on_brelease:
# ------------------------------------------------------------------------------
calc_on_brelease:
    movl $-1, active_btn(%rip)
    jmp ui_request_redraw

# ------------------------------------------------------------------------------
# calc_on_key:
# Inputs: %edi = X11 keycode (evdev + 8), %esi = shift (0 or 1)
# ------------------------------------------------------------------------------
calc_on_key:
    push %rbp
    mov %rsp, %rbp

    mov %edi, %eax

    # Shifted symbol shortcuts (+, *, (, ), %)
    test %esi, %esi
    jz .ck_unshifted
    cmp $21, %eax; je .k_add             # Shift + '=' -> '+'
    cmp $17, %eax; je .k_mul             # Shift + '8' -> '*'
    cmp $18, %eax; je .k_lparen          # Shift + '9' -> '('
    cmp $19, %eax; je .k_rparen          # Shift + '0' -> ')'
    cmp $14, %eax; je .k_pct             # Shift + '5' -> '%'

.ck_unshifted:
    cmp $9, %eax;  je .k_clear           # Esc
    cmp $54, %eax; je .k_c_key           # 'c'

    cmpl $2, curr_mode(%rip); jne .k_not_hex
    cmpl $0, curr_base(%rip); jne .k_not_hex
    cmp $38, %eax; je .k_hex_a
    cmp $56, %eax; je .k_hex_b
    cmp $40, %eax; je .k_hex_d
    cmp $26, %eax; je .k_hex_e
    cmp $41, %eax; je .k_hex_f

.k_not_hex:
    cmp $36, %eax;  je .k_eval           # Return
    cmp $104, %eax; je .k_eval           # Numpad Enter
    cmp $22, %eax;  je .k_bksp           # BackSpace

    cmp $10, %eax;  jl .k_chk_sym
    cmp $18, %eax;  jg .k_chk_zero
    sub $9, %eax
    add $'0', %al
    call append_disp_char
    jmp .ck_redraw

.k_chk_zero:
    cmp $19, %eax
    jne .k_chk_sym
    movb $'0', %al
    call append_disp_char
    jmp .ck_redraw

.k_chk_sym:
    cmp $60, %eax;  je .k_dot
    cmp $61, %eax;  je .k_div
    cmp $106, %eax; je .k_div
    cmp $20, %eax;  je .k_sub
    cmp $82, %eax;  je .k_sub
    cmp $86, %eax;  je .k_add
    cmp $63, %eax;  je .k_mul
    cmp $21, %eax;  je .k_eval
    cmp $91, %eax;  je .k_dot
    cmp $90, %eax;  je .k_kp0
    cmp $87, %eax;  je .k_kp1
    cmp $88, %eax;  je .k_kp2
    cmp $89, %eax;  je .k_kp3
    cmp $83, %eax;  je .k_kp4
    cmp $84, %eax;  je .k_kp5
    cmp $85, %eax;  je .k_kp6
    cmp $79, %eax;  je .k_kp7
    cmp $80, %eax;  je .k_kp8
    cmp $81, %eax;  je .k_kp9
    leave
    ret

.k_kp0: movb $'0', %al; call append_disp_char; jmp .ck_redraw
.k_kp1: movb $'1', %al; call append_disp_char; jmp .ck_redraw
.k_kp2: movb $'2', %al; call append_disp_char; jmp .ck_redraw
.k_kp3: movb $'3', %al; call append_disp_char; jmp .ck_redraw
.k_kp4: movb $'4', %al; call append_disp_char; jmp .ck_redraw
.k_kp5: movb $'5', %al; call append_disp_char; jmp .ck_redraw
.k_kp6: movb $'6', %al; call append_disp_char; jmp .ck_redraw
.k_kp7: movb $'7', %al; call append_disp_char; jmp .ck_redraw
.k_kp8: movb $'8', %al; call append_disp_char; jmp .ck_redraw
.k_kp9: movb $'9', %al; call append_disp_char; jmp .ck_redraw
.k_dot: movb $'.', %al; call append_disp_char; jmp .ck_redraw

.k_add:    call op_add;     jmp .ck_redraw
.k_sub:    call op_sub;     jmp .ck_redraw
.k_mul:    call op_mul;     jmp .ck_redraw
.k_div:    call op_div;     jmp .ck_redraw
.k_lparen: call op_lparen;  jmp .ck_redraw
.k_rparen: call op_rparen;  jmp .ck_redraw
.k_pct:    call op_percent; jmp .ck_redraw

.k_c_key:
    cmpl $2, curr_mode(%rip); jne .k_clear
    cmpl $0, curr_base(%rip); jne .k_clear
    movb $'C', %al
    call append_disp_char
    jmp .ck_redraw

.k_hex_a: movb $'A', %al; call append_disp_char; jmp .ck_redraw
.k_hex_b: movb $'B', %al; call append_disp_char; jmp .ck_redraw
.k_hex_d: movb $'D', %al; call append_disp_char; jmp .ck_redraw
.k_hex_e: movb $'E', %al; call append_disp_char; jmp .ck_redraw
.k_hex_f: movb $'F', %al; call append_disp_char; jmp .ck_redraw

.k_clear: call clear_disp;      jmp .ck_redraw
.k_eval:  call eval_expression; jmp .ck_redraw
.k_bksp:  call bksp_disp

.ck_redraw:
    call ui_request_redraw
    leave
    ret
