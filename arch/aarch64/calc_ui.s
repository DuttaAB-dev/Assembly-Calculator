// ==============================================================================
// Assembly-Calculator - Application UI & Event Layer (ARMv8 / AArch64)
//
// Built on top of the assembly-ui framework (../assembly-ui):
//   - Uses assembly-ui for windowing (Wayland + X11), event loop, edge resizing,
//     cursors, 2D squircle rasterizer, antialiased font rendering, and PPM dumps.
//   - Implements calculator layout, Basic/Scientific/Programmer keypads,
//     mode popover, calculation history popover, and keyboard/mouse dispatch.
// ==============================================================================
.include "src/include/ui_defs.inc"
.include "src/aarch64/linux/linux_defs.inc"

.global _start
.global curr_mode, curr_base, pending_op, clr_next, acc_val, acc_int
.global disp_buf, hist_buf, hex_buf, dec_buf, oct_buf, bin_buf
.global preview_buf, paren_depth, paren_stack_acc, paren_stack_op
.global history_count, history_open, history_hover, history_entries
.global commit_history, clear_history, render_ui, calc_current_layout

// External Symbols from assembly-ui
.extern ui_run, ui_quit, ui_request_redraw
.extern ui_start_drag, ui_headerbar_hit, ui_parse_uint
.extern gfx_draw_window_bg, gfx_draw_headerbar, gfx_measure_glyph, gfx_measure_string
.extern draw_rect, draw_squircle, draw_glyph, draw_string, draw_clock_icon
.extern win_w, win_h

// External Symbols from calc_core.s
.extern append_disp_char, clear_disp, bksp_disp, toggle_sign
.extern exec_basic_key, exec_adv_key, exec_prog_key
.extern eval_expression, update_prog_readouts
.extern parse_int64, format_current_base
.extern op_add, op_sub, op_mul, op_div, op_percent, op_pow, op_lparen, op_rparen
.extern build_live_preview

// ==============================================================================
// Application Geometry & Theme Constants
// ==============================================================================
.equ DEFAULT_WIN_W,   420
.equ DEFAULT_WIN_H,   680
.equ MIN_WIN_W,       360
.equ MIN_WIN_H,       500
.equ COL_EQUALS,      COL_AMBER
.equ COL_EQUALS_TEXT, COL_TEXT_PRI

// ==============================================================================
// Read-Only Data Section (.rodata)
// ==============================================================================
.section .rodata

str_version:
    .ascii "Assembly-Calculator v1.4.1 (aarch64-linux, pure assembly, assembly-ui)\n"
    .equ STR_VERSION_LEN, . - str_version

str_help:
    .ascii "Assembly-Calculator v1.4.1 - Standalone ARMv8 (aarch64) Linux Desktop Calculator\n"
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

str_basic_title:  .asciz "Basic Calculator"
str_adv_title:    .asciz "Scientific Calculator"
str_prog_title:   .asciz "Programmer Calculator"

str_menu_basic:   .asciz "Basic Mode"
str_menu_adv:     .asciz "Scientific Mode"
str_menu_prog:    .asciz "Programmer Mode"
str_menu_clear:   .asciz "Clear History"

str_hex_lbl:      .asciz "HEX:"
str_dec_lbl:      .asciz "DEC:"
str_oct_lbl:      .asciz "OCT:"
str_bin_lbl:      .asciz "BIN:"

str_hist_title:   .asciz "Calculation History"
str_hist_empty:   .asciz "No History Yet"
str_hist_clear:   .asciz "Clear All History"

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

// Glyph IDs: 128 = π, 129 = √, 130 = ⌫, 131 = ÷, 132 = ×, 133 = ±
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

// ==============================================================================
// Mutable Data Section (.data)
// ==============================================================================
.section .data
.align 3

app_desc:
    .quad str_app_title                      // APP_DESC_TITLE (0)
    .quad str_wl_app_id                      // APP_DESC_APP_ID (8)
    .word DEFAULT_WIN_W                      // APP_DESC_INIT_W (16)
    .word DEFAULT_WIN_H                      // APP_DESC_INIT_H (20)
    .word MIN_WIN_W                          // APP_DESC_MIN_W (24)
    .word MIN_WIN_H                          // APP_DESC_MIN_H (28)
    .word 0                                  // APP_DESC_MAX_W (32)
    .word 0                                  // APP_DESC_MAX_H (36)
    .quad calc_on_init                       // APP_DESC_ON_INIT (40)
    .quad render_ui                          // APP_DESC_ON_RENDER (48)
    .quad calc_on_motion                     // APP_DESC_ON_MOTION (56)
    .quad calc_on_bpress                     // APP_DESC_ON_BPRESS (64)
    .quad calc_on_brelease                   // APP_DESC_ON_BREL (72)
    .quad calc_on_key                        // APP_DESC_ON_KEY (80)
    .quad calc_on_resize                     // APP_DESC_ON_RESIZE (88)

kp_btn_w:       .word 89
kp_btn_h:       .word 66
kp_stride_x:    .word 99
kp_stride_y:    .word 74
kp_x0:          .word 17
kp_y0:          .word 218
card_h:         .word 140

curr_mode:      .word 0                      // 0=Basic, 1=Scientific, 2=Programmer
curr_base:      .word 0                      // 0=HEX, 1=DEC, 2=OCT, 3=BIN
menu_open:      .word 0
hover_menu:     .word -1
hb_hover_mask:  .word 0
hist_btn_hover: .word 0
active_btn:     .word -1
dump_mock:      .word 0

history_count:  .word 0
history_open:   .word 0
history_hover:  .word -1
history_entries:.skip 8 * 64

pending_op:     .word 0
clr_next:       .word 0
.align 3
acc_val:        .double 0.0
acc_int:        .quad 0

disp_buf:       .skip 64
hist_buf:       .skip 128
hex_buf:        .skip 32
dec_buf:        .skip 32
oct_buf:        .skip 32
bin_buf:        .skip 64
preview_buf:    .skip 256
.align 2
paren_depth:    .word 0
.align 3
paren_stack_acc:.skip 16 * 8
paren_stack_op: .skip 16 * 4

// ==============================================================================
// Text Section (.text)
// ==============================================================================
.section .text
.align 2

// ------------------------------------------------------------------------------
// _start:
// Parses CLI flags (-v/--version, -h/--help, extended --dump) and invokes ui_run.
// ------------------------------------------------------------------------------
_start:
    mov  x19, sp                             // x19 = initial [argc, argv...]
    ldr  x20, [x19]                          // x20 = argc
    cmp  x20, #2
    b.lt .launch_ui

    ldr  x21, [x19, #16]                     // argv[1]
    ldrb w0, [x21]
    cmp  w0, #'-'
    b.ne .launch_ui

    // -v
    ldrb w0, [x21, #1]
    cmp  w0, #'v'
    b.ne .chk_long_v
    ldrb w0, [x21, #2]
    cbz  w0, .print_version

.chk_long_v:
    ldrb w0, [x21, #1]
    cmp  w0, #'-'
    b.ne .chk_h
    ldrb w0, [x21, #2]
    cmp  w0, #'v'
    b.ne .chk_long_dump
    ldrb w0, [x21, #3]; cmp w0, #'e'; b.ne .chk_long_h
    ldrb w0, [x21, #4]; cmp w0, #'r'; b.ne .chk_long_h
    ldrb w0, [x21, #5]; cmp w0, #'s'; b.ne .chk_long_h
    ldrb w0, [x21, #6]; cmp w0, #'i'; b.ne .chk_long_h
    ldrb w0, [x21, #7]; cmp w0, #'o'; b.ne .chk_long_h
    ldrb w0, [x21, #8]; cmp w0, #'n'; b.ne .chk_long_h
    ldrb w0, [x21, #9]; cbz w0, .print_version
    b    .launch_ui

.chk_h:
    ldrb w0, [x21, #1]
    cmp  w0, #'h'
    b.ne .launch_ui
    ldrb w0, [x21, #2]
    cbz  w0, .print_help
    b    .launch_ui

.chk_long_h:
    ldrb w0, [x21, #2]; cmp w0, #'h'; b.ne .launch_ui
    ldrb w0, [x21, #3]; cmp w0, #'e'; b.ne .launch_ui
    ldrb w0, [x21, #4]; cmp w0, #'l'; b.ne .launch_ui
    ldrb w0, [x21, #5]; cmp w0, #'p'; b.ne .launch_ui
    ldrb w0, [x21, #6]; cbz w0, .print_help
    b    .launch_ui

.chk_long_dump:
    ldrb w0, [x21, #2]; cmp w0, #'d'; b.ne .chk_long_h
    ldrb w0, [x21, #3]; cmp w0, #'u'; b.ne .chk_long_h
    ldrb w0, [x21, #4]; cmp w0, #'m'; b.ne .chk_long_h
    ldrb w0, [x21, #5]; cmp w0, #'p'; b.ne .chk_long_h
    ldrb w0, [x21, #6]; cbnz w0, .chk_long_h

    cmp  x20, #3
    b.lt .launch_ui

    mov  w0, #1
    adrp x1, dump_mock
    str  w0, [x1, :lo12:dump_mock]

    // Optional mode in argv[3] (0=Basic, 1=Scientific, 2=Programmer)
    cmp  x20, #4
    b.lt .dump_prep_stack
    ldr  x1, [x19, #32]
    ldrb w2, [x1]
    sub  w2, w2, #'0'
    cmp  w2, #0; b.lt .chk_dump_pop
    cmp  w2, #2; b.gt .chk_dump_pop
    adrp x3, curr_mode
    str  w2, [x3, :lo12:curr_mode]

.chk_dump_pop:
    // Optional popover flag in argv[4] ('m' or 'h')
    cmp  x20, #5
    b.lt .dump_prep_stack
    ldr  x1, [x19, #40]
    ldrb w2, [x1]
    cmp  w2, #'m'; b.eq .dump_set_menu
    cmp  w2, #'h'; b.eq .dump_set_hist
    b    .chk_dump_size

.dump_set_menu:
    mov  w0, #1
    adrp x1, menu_open
    str  w0, [x1, :lo12:menu_open]
    b    .chk_dump_size

.dump_set_hist:
    mov  w0, #1
    adrp x1, history_open
    str  w0, [x1, :lo12:history_open]
    mov  w0, #3
    adrp x1, history_count
    str  w0, [x1, :lo12:history_count]

    adrp x0, history_entries
    add  x0, x0, :lo12:history_entries
    // Entry 0: "12 + 4 =" -> "16"
    mov w1, #'1'; strb w1, [x0, #0]
    mov w1, #'2'; strb w1, [x0, #1]
    mov w1, #' '; strb w1, [x0, #2]
    mov w1, #'+'; strb w1, [x0, #3]
    mov w1, #' '; strb w1, [x0, #4]
    mov w1, #'4'; strb w1, [x0, #5]
    mov w1, #' '; strb w1, [x0, #6]
    mov w1, #'='; strb w1, [x0, #7]
    strb wzr, [x0, #8]
    mov w1, #'1'; strb w1, [x0, #32]
    mov w1, #'6'; strb w1, [x0, #33]
    strb wzr, [x0, #34]

    // Entry 1: "sin(45) =" -> "0.7071"
    add  x0, x0, #64
    mov w1, #'s'; strb w1, [x0, #0]
    mov w1, #'i'; strb w1, [x0, #1]
    mov w1, #'n'; strb w1, [x0, #2]
    mov w1, #'('; strb w1, [x0, #3]
    mov w1, #'4'; strb w1, [x0, #4]
    mov w1, #'5'; strb w1, [x0, #5]
    mov w1, #')'; strb w1, [x0, #6]
    mov w1, #' '; strb w1, [x0, #7]
    mov w1, #'='; strb w1, [x0, #8]
    strb wzr, [x0, #9]
    mov w1, #'0'; strb w1, [x0, #32]
    mov w1, #'.'; strb w1, [x0, #33]
    mov w1, #'7'; strb w1, [x0, #34]
    mov w1, #'0'; strb w1, [x0, #35]
    mov w1, #'7'; strb w1, [x0, #36]
    mov w1, #'1'; strb w1, [x0, #37]
    strb wzr, [x0, #38]

    // Entry 2: "710 + 710 =" -> "1420"
    add  x0, x0, #64
    mov w1, #'7'; strb w1, [x0, #0]
    mov w1, #'1'; strb w1, [x0, #1]
    mov w1, #'0'; strb w1, [x0, #2]
    mov w1, #' '; strb w1, [x0, #3]
    mov w1, #'+'; strb w1, [x0, #4]
    mov w1, #' '; strb w1, [x0, #5]
    mov w1, #'7'; strb w1, [x0, #6]
    mov w1, #'1'; strb w1, [x0, #7]
    mov w1, #'0'; strb w1, [x0, #8]
    mov w1, #' '; strb w1, [x0, #9]
    mov w1, #'='; strb w1, [x0, #10]
    strb wzr, [x0, #11]
    mov w1, #'1'; strb w1, [x0, #32]
    mov w1, #'4'; strb w1, [x0, #33]
    mov w1, #'2'; strb w1, [x0, #34]
    mov w1, #'0'; strb w1, [x0, #35]
    strb wzr, [x0, #36]

.chk_dump_size:
    cmp  x20, #7
    b.lt .dump_prep_stack
    ldr  x0, [x19, #48]
    bl   ui_parse_uint
    cmp  w0, #MIN_WIN_W; b.lt 1f
    ldr  w1, =UI_MAX_WIN_W
    cmp  w0, w1; b.gt 1f
    adrp x2, app_desc
    add  x2, x2, :lo12:app_desc
    str  w0, [x2, #APP_DESC_INIT_W]
1:
    ldr  x0, [x19, #56]
    bl   ui_parse_uint
    cmp  w0, #MIN_WIN_H; b.lt .dump_prep_stack
    ldr  w1, =UI_MAX_WIN_H
    cmp  w0, w1; b.gt .dump_prep_stack
    adrp x2, app_desc
    add  x2, x2, :lo12:app_desc
    str  w0, [x2, #APP_DESC_INIT_H]

.dump_prep_stack:
    // Forward normalized [3, argv[0], "--dump", argv[2], 0, 0] to ui_run
    sub  sp, sp, #48
    mov  x0, #3
    str  x0, [sp, #0]
    ldr  x0, [x19, #8]
    str  x0, [sp, #8]
    adrp x0, str_dump_flag
    add  x0, x0, :lo12:str_dump_flag
    str  x0, [sp, #16]
    ldr  x0, [x19, #24]
    str  x0, [sp, #24]
    str  xzr, [sp, #32]
    str  xzr, [sp, #40]
    mov  x0, sp
    adrp x1, app_desc
    add  x1, x1, :lo12:app_desc
    b    ui_run

.launch_ui:
    mov  x0, x19
    adrp x1, app_desc
    add  x1, x1, :lo12:app_desc
    b    ui_run

.print_version:
    mov  x0, #1
    adrp x1, str_version
    add  x1, x1, :lo12:str_version
    ldr  x2, =STR_VERSION_LEN
    mov  x8, #SYS_WRITE
    svc  #0
    b    ui_quit

.print_help:
    mov  x0, #1
    adrp x1, str_help
    add  x1, x1, :lo12:str_help
    ldr  x2, =STR_HELP_LEN
    mov  x8, #SYS_WRITE
    svc  #0
    b    ui_quit

// ------------------------------------------------------------------------------
// calc_on_init()
// ------------------------------------------------------------------------------
calc_on_init:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp

    adrp x0, dump_mock
    ldr  w0, [x0, :lo12:dump_mock]
    cbz  w0, .coi_normal

    adrp x0, disp_buf; add x0, x0, :lo12:disp_buf
    adrp x1, curr_mode; ldr w1, [x1, :lo12:curr_mode]
    cmp  w1, #1; b.eq .mock_adv
    cmp  w1, #2; b.eq .mock_prog

    // Basic mock: "1420", history "710 + 710 = 1420"
    mov w2, #'1'; strb w2, [x0, #0]
    mov w2, #'4'; strb w2, [x0, #1]
    mov w2, #'2'; strb w2, [x0, #2]
    mov w2, #'0'; strb w2, [x0, #3]
    strb wzr, [x0, #4]

    adrp x1, hist_buf; add x1, x1, :lo12:hist_buf
    mov w2, #'7'; strb w2, [x1, #0]
    mov w2, #'1'; strb w2, [x1, #1]
    mov w2, #'0'; strb w2, [x1, #2]
    mov w2, #' '; strb w2, [x1, #3]
    mov w2, #'+'; strb w2, [x1, #4]
    mov w2, #' '; strb w2, [x1, #5]
    mov w2, #'7'; strb w2, [x1, #6]
    mov w2, #'1'; strb w2, [x1, #7]
    mov w2, #'0'; strb w2, [x1, #8]
    mov w2, #' '; strb w2, [x1, #9]
    mov w2, #'='; strb w2, [x1, #10]
    mov w2, #' '; strb w2, [x1, #11]
    mov w2, #'1'; strb w2, [x1, #12]
    mov w2, #'4'; strb w2, [x1, #13]
    mov w2, #'2'; strb w2, [x1, #14]
    mov w2, #'0'; strb w2, [x1, #15]
    strb wzr, [x1, #16]
    b    .coi_layout

.mock_adv:
    mov w2, #'0'; strb w2, [x0, #0]
    mov w2, #'.'; strb w2, [x0, #1]
    mov w2, #'7'; strb w2, [x0, #2]
    mov w2, #'0'; strb w2, [x0, #3]
    mov w2, #'7'; strb w2, [x0, #4]
    mov w2, #'1'; strb w2, [x0, #5]
    strb wzr, [x0, #6]

    adrp x1, hist_buf; add x1, x1, :lo12:hist_buf
    mov w2, #'s'; strb w2, [x1, #0]
    mov w2, #'i'; strb w2, [x1, #1]
    mov w2, #'n'; strb w2, [x1, #2]
    mov w2, #'('; strb w2, [x1, #3]
    mov w2, #'4'; strb w2, [x1, #4]
    mov w2, #'5'; strb w2, [x1, #5]
    mov w2, #')'; strb w2, [x1, #6]
    mov w2, #' '; strb w2, [x1, #7]
    mov w2, #'='; strb w2, [x1, #8]
    mov w2, #' '; strb w2, [x1, #9]
    mov w2, #'0'; strb w2, [x1, #10]
    mov w2, #'.'; strb w2, [x1, #11]
    mov w2, #'7'; strb w2, [x1, #12]
    mov w2, #'0'; strb w2, [x1, #13]
    mov w2, #'7'; strb w2, [x1, #14]
    mov w2, #'1'; strb w2, [x1, #15]
    strb wzr, [x1, #16]
    b    .coi_layout

.mock_prog:
    mov w2, #'2'; strb w2, [x0, #0]
    mov w2, #'5'; strb w2, [x0, #1]
    mov w2, #'5'; strb w2, [x0, #2]
    strb wzr, [x0, #3]
    bl   update_prog_readouts
    b    .coi_layout

.coi_normal:
    adrp x0, disp_buf; add x0, x0, :lo12:disp_buf
    mov w1, #'0'; strb w1, [x0]
    strb wzr, [x0, #1]
    bl   update_prog_readouts

.coi_layout:
    bl   calc_current_layout
    ldp  x29, x30, [sp], #16
    ret

calc_on_resize:
    b    calc_current_layout

// ------------------------------------------------------------------------------
// calc_current_layout()
// Computes kp_btn_w, kp_btn_h, kp_stride_x, kp_stride_y, kp_x0, kp_y0, card_h.
// ------------------------------------------------------------------------------
calc_current_layout:
    adrp x9, curr_mode
    ldr  w0, [x9, :lo12:curr_mode]
    cmp  w0, #1; b.eq .ly_adv
    cmp  w0, #2; b.eq .ly_prog

    mov  w1, #4                              // cols
    mov  w2, #16                             // margin
    mov  w3, #10                             // gap_x
    b    .ly_calc_x
.ly_adv:
    mov  w1, #6
    mov  w2, #11
    mov  w3, #10
    b    .ly_calc_x
.ly_prog:
    mov  w1, #5
    mov  w2, #16
    mov  w3, #8

.ly_calc_x:
    adrp x9, win_w
    ldr  w4, [x9, :lo12:win_w]
    lsl  w5, w2, #1
    sub  w4, w4, w5                          // avail_w = win_w - 2 * margin

    sub  w5, w1, #1
    mul  w5, w5, w3                          // total_gaps = (cols - 1) * gap_x

    sub  w6, w4, w5
    udiv w6, w6, w1                          // btn_w = (avail_w - total_gaps) / cols
    adrp x9, kp_btn_w
    str  w6, [x9, :lo12:kp_btn_w]

    add  w7, w6, w3
    adrp x9, kp_stride_x
    str  w7, [x9, :lo12:kp_stride_x]

    mul  w7, w6, w1
    add  w7, w7, w5                          // used_w = cols * btn_w + total_gaps
    sub  w7, w4, w7
    asr  w7, w7, #1
    add  w7, w7, w2
    adrp x9, kp_x0
    str  w7, [x9, :lo12:kp_x0]

    adrp x9, win_h
    ldr  w0, [x9, :lo12:win_h]
    cmp  w0, #660
    b.lt .ly_vert_small
    mov  w1, #74
    mov  w2, #66
    b    .ly_store_y
.ly_vert_small:
    sub  w0, w0, #210
    mov  w3, #6
    udiv w1, w0, w3
    cmp  w1, #42
    b.ge 1f
    mov  w1, #42
1:  sub  w2, w1, #8
.ly_store_y:
    adrp x9, kp_stride_y
    str  w1, [x9, :lo12:kp_stride_y]
    adrp x9, kp_btn_h
    str  w2, [x9, :lo12:kp_btn_h]

    mov  w3, #6
    mul  w1, w1, w3
    add  w1, w1, #18
    adrp x9, win_h
    ldr  w0, [x9, :lo12:win_h]
    sub  w0, w0, w1
    adrp x9, kp_y0
    str  w0, [x9, :lo12:kp_y0]

    sub  w0, w0, #78
    adrp x9, card_h
    str  w0, [x9, :lo12:card_h]
    ret

// ------------------------------------------------------------------------------
// render_ui()
// ------------------------------------------------------------------------------
render_ui:
    stp  x29, x30, [sp, #-32]!
    mov  x29, sp
    str  x19, [sp, #16]

    bl   calc_current_layout

    // 1. Window background
    ldr  w0, =COL_BG
    ldr  w1, =COL_WIN_BORDER
    bl   gfx_draw_window_bg

    // 2. HeaderBar
    adrp x9, curr_mode
    ldr  w0, [x9, :lo12:curr_mode]
    cmp  w0, #1; b.eq .t_adv
    cmp  w0, #2; b.eq .t_prog
    adrp x0, str_basic_title; add x0, x0, :lo12:str_basic_title
    b    .t_draw
.t_adv:
    adrp x0, str_adv_title;   add x0, x0, :lo12:str_adv_title
    b    .t_draw
.t_prog:
    adrp x0, str_prog_title;  add x0, x0, :lo12:str_prog_title
.t_draw:
    mov  w1, #1
    adrp x9, hb_hover_mask
    ldr  w2, [x9, :lo12:hb_hover_mask]
    bl   gfx_draw_headerbar

    // 3. History button
    adrp x9, win_w
    ldr  w0, [x9, :lo12:win_w]
    sub  w0, w0, #92
    mov  w1, #8
    mov  w2, #36
    mov  w3, #34
    ldr  w4, =COL_BTN_IDLE
    adrp x9, history_open
    ldr  w7, [x9, :lo12:history_open]
    cmp  w7, #1
    b.ne .hb_chk_hov
    ldr  w4, =COL_ACCENT
    b    .hb_draw
.hb_chk_hov:
    adrp x9, hist_btn_hover
    ldr  w7, [x9, :lo12:hist_btn_hover]
    cbz  w7, .hb_draw
    ldr  w4, =COL_BTN_HOVER
.hb_draw:
    ldr  w5, =COL_BTN_BORDER
    mov  w6, #10
    bl   draw_squircle

    adrp x9, win_w
    ldr  w0, [x9, :lo12:win_w]
    sub  w0, w0, #74
    mov  w1, #25
    bl   draw_clock_icon

    // 4. Inset display card
    mov  w0, #16
    mov  w1, #62
    adrp x9, win_w
    ldr  w2, [x9, :lo12:win_w]
    sub  w2, w2, #32
    adrp x9, card_h
    ldr  w3, [x9, :lo12:card_h]
    ldr  w4, =COL_CARD_BG
    ldr  w5, =COL_CARD_BORDER
    mov  w6, #14
    bl   draw_squircle

    // 5. Display content
    adrp x9, curr_mode
    ldr  w0, [x9, :lo12:curr_mode]
    cmp  w0, #2
    b.eq .render_disp_prog

    // Basic / Scientific mode: history or live preview line
    adrp x2, hist_buf; add x2, x2, :lo12:hist_buf
    adrp x9, pending_op; ldr w0, [x9, :lo12:pending_op]
    cbz  w0, .draw_hist_static
    adrp x9, disp_buf; ldrb w0, [x9, :lo12:disp_buf]
    cbz  w0, .draw_hist_static
    adrp x9, clr_next; ldr w0, [x9, :lo12:clr_next]
    cbnz w0, .draw_hist_static
    bl   build_live_preview
    adrp x2, preview_buf; add x2, x2, :lo12:preview_buf
.draw_hist_static:
    mov  w0, #32
    mov  w1, #76
    ldr  w3, =COL_TEXT_SEC
    mov  w4, #1
    bl   draw_string

    // Main active input display (scale 3 if fits inside display card, else scale 2)
    adrp x0, disp_buf; add x0, x0, :lo12:disp_buf
    mov  w1, #3
    bl   gfx_measure_string
    adrp x9, win_w; ldr w5, [x9, :lo12:win_w]
    sub  w6, w5, #68
    cmp  w0, w6
    b.gt .scale2_disp

    sub  w0, w5, w0
    sub  w0, w0, #36
    cmp  w0, #32
    b.ge .x3_ok
    mov  w0, #32
.x3_ok:
    adrp x9, card_h; ldr w1, [x9, :lo12:card_h]
    add  w1, w1, #62
    sub  w1, w1, #70
    adrp x2, disp_buf; add x2, x2, :lo12:disp_buf
    ldr  w3, =COL_TEXT_PRI
    mov  w4, #3
    bl   draw_string
    b    .render_keypad

.scale2_disp:
    adrp x0, disp_buf; add x0, x0, :lo12:disp_buf
    mov  w1, #2
    bl   gfx_measure_string
    adrp x9, win_w; ldr w5, [x9, :lo12:win_w]
    sub  w0, w5, w0
    sub  w0, w0, #36
    cmp  w0, #32
    b.ge .x2_ok
    mov  w0, #32
.x2_ok:
    adrp x9, card_h; ldr w1, [x9, :lo12:card_h]
    add  w1, w1, #62
    sub  w1, w1, #62
    adrp x2, disp_buf; add x2, x2, :lo12:disp_buf
    ldr  w3, =COL_TEXT_PRI
    mov  w4, #2
    bl   draw_string
    b    .render_keypad

.render_disp_prog:
    mov w0, #32; mov w1, #72
    adrp x2, disp_buf; add x2, x2, :lo12:disp_buf
    ldr w3, =COL_TEXT_PRI; mov w4, #2; bl draw_string

    // HEX row (y=114)
    adrp x9, curr_base; ldr w19, [x9, :lo12:curr_base]
    mov w0, #32; mov w1, #114; adrp x2, str_hex_lbl; add x2, x2, :lo12:str_hex_lbl
    ldr w3, =COL_TEXT_SEC; cbnz w19, 1f; ldr w3, =COL_ACCENT
1:  mov w4, #1; bl draw_string
    mov w0, #74; mov w1, #114; adrp x2, hex_buf; add x2, x2, :lo12:hex_buf
    ldr w3, =COL_TEXT_SEC; cbnz w19, 1f; ldr w3, =COL_TEXT_PRI
1:  mov w4, #1; bl draw_string

    // DEC row (y=134)
    mov w0, #32; mov w1, #134; adrp x2, str_dec_lbl; add x2, x2, :lo12:str_dec_lbl
    ldr w3, =COL_TEXT_SEC; cmp w19, #1; b.ne 1f; ldr w3, =COL_ACCENT
1:  mov w4, #1; bl draw_string
    mov w0, #74; mov w1, #134; adrp x2, dec_buf; add x2, x2, :lo12:dec_buf
    ldr w3, =COL_TEXT_SEC; cmp w19, #1; b.ne 1f; ldr w3, =COL_TEXT_PRI
1:  mov w4, #1; bl draw_string

    // OCT row (y=154)
    mov w0, #32; mov w1, #154; adrp x2, str_oct_lbl; add x2, x2, :lo12:str_oct_lbl
    ldr w3, =COL_TEXT_SEC; cmp w19, #2; b.ne 1f; ldr w3, =COL_ACCENT
1:  mov w4, #1; bl draw_string
    mov w0, #74; mov w1, #154; adrp x2, oct_buf; add x2, x2, :lo12:oct_buf
    ldr w3, =COL_TEXT_SEC; cmp w19, #2; b.ne 1f; ldr w3, =COL_TEXT_PRI
1:  mov w4, #1; bl draw_string

    // BIN row (y=174)
    mov w0, #32; mov w1, #174; adrp x2, str_bin_lbl; add x2, x2, :lo12:str_bin_lbl
    ldr w3, =COL_TEXT_SEC; cmp w19, #3; b.ne 1f; ldr w3, =COL_ACCENT
1:  mov w4, #1; bl draw_string
    mov w0, #74; mov w1, #174; adrp x2, bin_buf; add x2, x2, :lo12:bin_buf
    ldr w3, =COL_TEXT_SEC; cmp w19, #3; b.ne 1f; ldr w3, =COL_TEXT_PRI
1:  mov w4, #1; bl draw_string

.render_keypad:
    adrp x9, curr_mode
    ldr  w0, [x9, :lo12:curr_mode]
    cmp  w0, #1; b.eq .draw_adv_keys
    cmp  w0, #2; b.eq .draw_prog_keys
    bl   render_basic_keys
    b    .check_popover
.draw_adv_keys:
    bl   render_adv_keys
    b    .check_popover
.draw_prog_keys:
    bl   render_prog_keys

.check_popover:
    adrp x9, history_open
    ldr  w0, [x9, :lo12:history_open]
    cbz  w0, .chk_m_pop
    bl   render_history_popover
.chk_m_pop:
    adrp x9, menu_open
    ldr  w0, [x9, :lo12:menu_open]
    cbz  w0, .ui_done
    bl   render_popover
.ui_done:
    ldr  x19, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

// ------------------------------------------------------------------------------
// Keypad Grid Renderers
// ------------------------------------------------------------------------------
render_basic_keys:
    stp  x29, x30, [sp, #-48]!
    mov  x29, sp
    stp  x19, x20, [sp, #16]
    stp  x21, x22, [sp, #32]

    mov  w19, #0
.bk_loop:
    cmp  w19, #24
    b.ge .bk_done

    mov  w2, #4
    udiv w0, w19, w2                         // row
    msub w1, w0, w2, w19                     // col

    adrp x9, kp_stride_x; ldr w3, [x9, :lo12:kp_stride_x]
    adrp x9, kp_x0;       ldr w4, [x9, :lo12:kp_x0]
    madd w20, w1, w3, w4                     // bx

    adrp x9, kp_stride_y; ldr w3, [x9, :lo12:kp_stride_y]
    adrp x9, kp_y0;       ldr w4, [x9, :lo12:kp_y0]
    madd w21, w0, w3, w4                     // by

    mov  w0, w20
    mov  w1, w21
    adrp x9, kp_btn_w; ldr w2, [x9, :lo12:kp_btn_w]
    adrp x9, kp_btn_h; ldr w3, [x9, :lo12:kp_btn_h]

    ldr  w4, =COL_BTN_IDLE
    ldr  w5, =COL_BTN_BORDER
    cbnz w19, .b_not_c
    ldr  w4, =COL_DEST
    b    .b_col_ok
.b_not_c:
    cmp  w19, #23; b.eq .b_is_eq
    cmp  w19, #7;  b.eq .b_is_acc
    cmp  w19, #11; b.eq .b_is_acc
    cmp  w19, #15; b.eq .b_is_acc
    cmp  w19, #19; b.eq .b_is_acc
    b    .b_col_ok
.b_is_eq:
    ldr  w4, =COL_EQUALS
    b    .b_col_ok
.b_is_acc:
    ldr  w4, =COL_ACCENT
.b_col_ok:
    mov  w6, #12
    bl   draw_squircle

    cmp  w19, #6
    b.eq .bk_lbl_sqr

    adrp x9, basic_key_labels
    add  x9, x9, :lo12:basic_key_labels
    ldrb w22, [x9, w19, uxtw]

    mov  w0, w22
    mov  w1, #2
    bl   gfx_measure_glyph
    adrp x9, kp_btn_w; ldr w3, [x9, :lo12:kp_btn_w]
    sub  w3, w3, w0
    lsr  w3, w3, #1
    add  w0, w20, w3

    adrp x9, kp_btn_h; ldr w3, [x9, :lo12:kp_btn_h]
    sub  w3, w3, #32
    lsr  w3, w3, #1
    add  w1, w21, w3

    mov  w2, w22
    ldr  w3, =COL_TEXT_PRI
    mov  w4, #2
    bl   draw_glyph
    b    .bk_next

.bk_lbl_sqr:
    adrp x22, str_lbl_sqr; add x22, x22, :lo12:str_lbl_sqr
    mov  x0, x22
    mov  w1, #1
    bl   gfx_measure_string
    adrp x9, kp_btn_w; ldr w3, [x9, :lo12:kp_btn_w]
    sub  w3, w3, w0
    lsr  w3, w3, #1
    add  w0, w20, w3

    adrp x9, kp_btn_h; ldr w3, [x9, :lo12:kp_btn_h]
    sub  w3, w3, #16
    lsr  w3, w3, #1
    add  w1, w21, w3

    mov  x2, x22
    ldr  w3, =COL_TEXT_PRI
    mov  w4, #1
    bl   draw_string

.bk_next:
    add  w19, w19, #1
    b    .bk_loop

.bk_done:
    ldp  x21, x22, [sp, #32]
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #48
    ret

render_adv_keys:
    stp  x29, x30, [sp, #-48]!
    mov  x29, sp
    stp  x19, x20, [sp, #16]
    stp  x21, x22, [sp, #32]

    mov  w19, #0
.ak_loop:
    cmp  w19, #36
    b.ge .ak_done

    mov  w2, #6
    udiv w0, w19, w2
    msub w1, w0, w2, w19

    adrp x9, kp_stride_x; ldr w3, [x9, :lo12:kp_stride_x]
    adrp x9, kp_x0;       ldr w4, [x9, :lo12:kp_x0]
    madd w20, w1, w3, w4

    adrp x9, kp_stride_y; ldr w3, [x9, :lo12:kp_stride_y]
    adrp x9, kp_y0;       ldr w4, [x9, :lo12:kp_y0]
    madd w21, w0, w3, w4

    mov  w0, w20
    mov  w1, w21
    adrp x9, kp_btn_w; ldr w2, [x9, :lo12:kp_btn_w]
    adrp x9, kp_btn_h; ldr w3, [x9, :lo12:kp_btn_h]

    ldr  w4, =COL_BTN_IDLE
    ldr  w5, =COL_BTN_BORDER
    cmp  w19, #2; b.ne .ak_not_c
    ldr  w4, =COL_DEST
    b    .ak_col_ok
.ak_not_c:
    cmp  w19, #35; b.eq .ak_is_eq
    cmp  w19, #11; b.eq .ak_is_acc
    cmp  w19, #17; b.eq .ak_is_acc
    cmp  w19, #23; b.eq .ak_is_acc
    cmp  w19, #29; b.eq .ak_is_acc
    b    .ak_col_ok
.ak_is_eq:
    ldr  w4, =COL_EQUALS
    b    .ak_col_ok
.ak_is_acc:
    ldr  w4, =COL_ACCENT
.ak_col_ok:
    mov  w6, #12
    bl   draw_squircle

    cmp  w19, #0;  b.eq .ak_lbl_sin
    cmp  w19, #1;  b.eq .ak_lbl_ln
    cmp  w19, #6;  b.eq .ak_lbl_cos
    cmp  w19, #7;  b.eq .ak_lbl_log
    cmp  w19, #10; b.eq .ak_lbl_sqr
    cmp  w19, #12; b.eq .ak_lbl_tan
    cmp  w19, #24; b.eq .ak_lbl_inv
    cmp  w19, #25; b.eq .ak_lbl_abs
    cmp  w19, #30; b.eq .ak_lbl_fact
    cmp  w19, #31; b.eq .ak_lbl_10x

    adrp x9, adv_key_types; add x9, x9, :lo12:adv_key_types
    ldrb w22, [x9, w19, uxtw]

    mov  w0, w22
    mov  w1, #2
    bl   gfx_measure_glyph
    adrp x9, kp_btn_w; ldr w3, [x9, :lo12:kp_btn_w]
    sub  w3, w3, w0
    lsr  w3, w3, #1
    add  w0, w20, w3

    adrp x9, kp_btn_h; ldr w3, [x9, :lo12:kp_btn_h]
    sub  w3, w3, #32
    lsr  w3, w3, #1
    add  w1, w21, w3

    mov  w2, w22
    ldr  w3, =COL_TEXT_PRI
    mov  w4, #2
    bl   draw_glyph
    b    .ak_next

.ak_lbl_sin:  adrp x22, str_lbl_sin;  add x22, x22, :lo12:str_lbl_sin;  b .ak_draw_str
.ak_lbl_cos:  adrp x22, str_lbl_cos;  add x22, x22, :lo12:str_lbl_cos;  b .ak_draw_str
.ak_lbl_tan:  adrp x22, str_lbl_tan;  add x22, x22, :lo12:str_lbl_tan;  b .ak_draw_str
.ak_lbl_log:  adrp x22, str_lbl_log;  add x22, x22, :lo12:str_lbl_log;  b .ak_draw_str
.ak_lbl_sqr:  adrp x22, str_lbl_sqr;  add x22, x22, :lo12:str_lbl_sqr;  b .ak_draw_str
.ak_lbl_inv:  adrp x22, str_lbl_inv;  add x22, x22, :lo12:str_lbl_inv;  b .ak_draw_str
.ak_lbl_abs:  adrp x22, str_lbl_abs;  add x22, x22, :lo12:str_lbl_abs;  b .ak_draw_str
.ak_lbl_ln:   adrp x22, str_lbl_ln;   add x22, x22, :lo12:str_lbl_ln;   b .ak_draw_str
.ak_lbl_fact: adrp x22, str_lbl_fact; add x22, x22, :lo12:str_lbl_fact; b .ak_draw_str
.ak_lbl_10x:  adrp x22, str_lbl_10x;  add x22, x22, :lo12:str_lbl_10x
.ak_draw_str:
    mov  x0, x22
    mov  w1, #1
    bl   gfx_measure_string
    adrp x9, kp_btn_w; ldr w3, [x9, :lo12:kp_btn_w]
    sub  w3, w3, w0
    lsr  w3, w3, #1
    add  w0, w20, w3
    adrp x9, kp_btn_h; ldr w3, [x9, :lo12:kp_btn_h]
    sub  w3, w3, #16
    lsr  w3, w3, #1
    add  w1, w21, w3
    mov  x2, x22
    ldr  w3, =COL_TEXT_PRI; mov w4, #1; bl draw_string

.ak_next:
    add  w19, w19, #1
    b    .ak_loop
.ak_done:
    ldp  x21, x22, [sp, #32]
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #48
    ret

render_prog_keys:
    stp  x29, x30, [sp, #-48]!
    mov  x29, sp
    stp  x19, x20, [sp, #16]
    stp  x21, x22, [sp, #32]

    mov  w19, #0
.pk_loop:
    cmp  w19, #30
    b.ge .pk_done

    mov  w2, #5
    udiv w0, w19, w2
    msub w1, w0, w2, w19

    adrp x9, kp_stride_x; ldr w3, [x9, :lo12:kp_stride_x]
    adrp x9, kp_x0;       ldr w4, [x9, :lo12:kp_x0]
    madd w20, w1, w3, w4

    adrp x9, kp_stride_y; ldr w3, [x9, :lo12:kp_stride_y]
    adrp x9, kp_y0;       ldr w4, [x9, :lo12:kp_y0]
    madd w21, w0, w3, w4

    mov  w0, w20
    mov  w1, w21
    adrp x9, kp_btn_w; ldr w2, [x9, :lo12:kp_btn_w]
    adrp x9, kp_btn_h; ldr w3, [x9, :lo12:kp_btn_h]

    ldr  w4, =COL_BTN_IDLE
    ldr  w5, =COL_BTN_BORDER
    cmp  w19, #4; b.ne .pk_not_c
    ldr  w4, =COL_DEST
    b    .pk_col_ok
.pk_not_c:
    cmp  w19, #27; b.eq .pk_is_eq
    cmp  w19, #14; b.eq .pk_is_acc
    cmp  w19, #19; b.eq .pk_is_acc
    cmp  w19, #24; b.eq .pk_is_acc
    cmp  w19, #29; b.eq .pk_is_acc
    b    .pk_col_ok
.pk_is_eq:
    ldr  w4, =COL_EQUALS
    b    .pk_col_ok
.pk_is_acc:
    ldr  w4, =COL_ACCENT
.pk_col_ok:
    mov  w6, #12
    bl   draw_squircle

    cmp  w19, #5; b.eq .pk_lbl_shl
    cmp  w19, #6; b.eq .pk_lbl_shr

    adrp x9, prog_key_types; add x9, x9, :lo12:prog_key_types
    ldrb w22, [x9, w19, uxtw]

    mov  w0, w22
    mov  w1, #2
    bl   gfx_measure_glyph
    adrp x9, kp_btn_w; ldr w3, [x9, :lo12:kp_btn_w]
    sub  w3, w3, w0
    lsr  w3, w3, #1
    add  w0, w20, w3
    adrp x9, kp_btn_h; ldr w3, [x9, :lo12:kp_btn_h]
    sub  w3, w3, #32
    lsr  w3, w3, #1
    add  w1, w21, w3
    mov  w2, w22
    ldr  w3, =COL_TEXT_PRI; mov w4, #2; bl draw_glyph
    b    .pk_next

.pk_lbl_shl: adrp x22, str_lbl_shl; add x22, x22, :lo12:str_lbl_shl; b .pk_draw_2
.pk_lbl_shr: adrp x22, str_lbl_shr; add x22, x22, :lo12:str_lbl_shr
.pk_draw_2:
    mov  x0, x22
    mov  w1, #2
    bl   gfx_measure_string
    adrp x9, kp_btn_w; ldr w3, [x9, :lo12:kp_btn_w]
    sub  w3, w3, w0
    lsr  w3, w3, #1
    add  w0, w20, w3
    adrp x9, kp_btn_h; ldr w3, [x9, :lo12:kp_btn_h]
    sub  w3, w3, #32
    lsr  w3, w3, #1
    add  w1, w21, w3
    mov  x2, x22
    ldr  w3, =COL_TEXT_PRI; mov w4, #2; bl draw_string

.pk_next:
    add  w19, w19, #1
    b    .pk_loop
.pk_done:
    ldp  x21, x22, [sp, #32]
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #48
    ret

// ------------------------------------------------------------------------------
// Mode Popover Menu
// ------------------------------------------------------------------------------
render_popover:
    stp  x29, x30, [sp, #-32]!
    mov  x29, sp
    stp  x19, x20, [sp, #16]

    mov w0, #12; mov w1, #52; mov w2, #230; mov w3, #176
    ldr w4, =COL_POPOVER_BG; ldr w5, =COL_POPOVER_BRD; mov w6, #14
    bl  draw_squircle

    adrp x9, hover_menu; ldr w19, [x9, :lo12:hover_menu]
    adrp x9, curr_mode;  ldr w20, [x9, :lo12:curr_mode]

    // Item 0: Basic Mode
    cbnz w19, .m0_nh
    mov w0, #16; mov w1, #56; mov w2, #222; mov w3, #36
    ldr w4, =COL_POPOVER_HOV; mov w5, w4; mov w6, #8; bl draw_squircle
.m0_nh:
    mov w2, #135; cbnz w20, 1f; mov w2, #134
1:  mov w0, #24; mov w1, #66; ldr w3, =COL_ACCENT; mov w4, #1; bl draw_glyph
    mov w0, #44; mov w1, #66; adrp x2, str_menu_basic; add x2, x2, :lo12:str_menu_basic
    ldr w3, =COL_TEXT_PRI; mov w4, #1; bl draw_string

    // Item 1: Scientific Mode
    cmp w19, #1; b.ne .m1_nh
    mov w0, #16; mov w1, #94; mov w2, #222; mov w3, #36
    ldr w4, =COL_POPOVER_HOV; mov w5, w4; mov w6, #8; bl draw_squircle
.m1_nh:
    mov w2, #135; cmp w20, #1; b.ne 1f; mov w2, #134
1:  mov w0, #24; mov w1, #104; ldr w3, =COL_ACCENT; mov w4, #1; bl draw_glyph
    mov w0, #44; mov w1, #104; adrp x2, str_menu_adv; add x2, x2, :lo12:str_menu_adv
    ldr w3, =COL_TEXT_PRI; mov w4, #1; bl draw_string

    // Item 2: Programmer Mode
    cmp w19, #2; b.ne .m2_nh
    mov w0, #16; mov w1, #132; mov w2, #222; mov w3, #36
    ldr w4, =COL_POPOVER_HOV; mov w5, w4; mov w6, #8; bl draw_squircle
.m2_nh:
    mov w2, #135; cmp w20, #2; b.ne 1f; mov w2, #134
1:  mov w0, #24; mov w1, #142; ldr w3, =COL_ACCENT; mov w4, #1; bl draw_glyph
    mov w0, #44; mov w1, #142; adrp x2, str_menu_prog; add x2, x2, :lo12:str_menu_prog
    ldr w3, =COL_TEXT_PRI; mov w4, #1; bl draw_string

    // Separator
    mov w0, #20; mov w1, #172; mov w2, #214; mov w3, #1
    ldr w4, =COL_POPOVER_BRD; bl draw_rect

    // Item 3: Clear History
    cmp w19, #3; b.ne .m3_nh
    mov w0, #16; mov w1, #178; mov w2, #222; mov w3, #36
    ldr w4, =COL_POPOVER_HOV; mov w5, w4; mov w6, #8; bl draw_squircle
.m3_nh:
    mov w0, #44; mov w1, #188; adrp x2, str_menu_clear; add x2, x2, :lo12:str_menu_clear
    ldr w3, =COL_DEST; mov w4, #1; bl draw_string

    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

// ------------------------------------------------------------------------------
// Calculation History Journal & Popover
// ------------------------------------------------------------------------------
commit_history:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp

    adrp x9, hist_buf
    ldrb w0, [x9, :lo12:hist_buf]
    cbz  w0, .ch_done

    adrp x9, history_count
    ldr  w0, [x9, :lo12:history_count]
    cmp  w0, #8
    b.ge .ch_shift
    add  w0, w0, #1
    str  w0, [x9, :lo12:history_count]

.ch_shift:
    mov  w1, #7
    adrp x2, history_entries
    add  x2, x2, :lo12:history_entries
.ch_s_loop:
    cmp  w1, #0
    b.le .ch_insert
    sub  w3, w1, #1
    add  x4, x2, x1, lsl #6                 // dst
    add  x5, x2, x3, lsl #6                 // src
    mov  w6, #8
1:  ldr  x7, [x5], #8
    str  x7, [x4], #8
    subs w6, w6, #1
    b.ne 1b
    sub  w1, w1, #1
    b    .ch_s_loop

.ch_insert:
    adrp x0, history_entries; add x0, x0, :lo12:history_entries
    adrp x1, hist_buf;        add x1, x1, :lo12:hist_buf
    mov  w2, #31
.ch_cp_expr:
    ldrb w3, [x1], #1
    strb w3, [x0], #1
    cbz  w3, .ch_expr_done
    subs w2, w2, #1
    b.ne .ch_cp_expr
    strb wzr, [x0]
.ch_expr_done:

    adrp x0, history_entries; add x0, x0, :lo12:history_entries
    add  x0, x0, #32
    adrp x1, disp_buf;        add x1, x1, :lo12:disp_buf
    mov  w2, #31
.ch_cp_res:
    ldrb w3, [x1], #1
    strb w3, [x0], #1
    cbz  w3, .ch_res_done
    subs w2, w2, #1
    b.ne .ch_cp_res
    strb wzr, [x0]
.ch_res_done:
    bl   ui_request_redraw
.ch_done:
    ldp  x29, x30, [sp], #16
    ret

clear_history:
    adrp x9, history_count; str wzr, [x9, :lo12:history_count]
    mov  w0, #-1
    adrp x9, history_hover; str w0, [x9, :lo12:history_hover]
    adrp x9, hist_buf;      add x9, x9, :lo12:hist_buf
    strb wzr, [x9]
    b    ui_request_redraw

render_history_popover:
    stp  x29, x30, [sp, #-48]!
    mov  x29, sp
    stp  x19, x20, [sp, #16]
    str  x21, [sp, #32]

    adrp x9, win_w
    ldr  w19, [x9, :lo12:win_w]
    sub  w19, w19, #376                      // w19 = px

    mov  w0, w19; mov w1, #52; mov w2, #364; mov w3, #310
    ldr  w4, =COL_POPOVER_BG; ldr w5, =COL_POPOVER_BRD; mov w6, #14
    bl   draw_squircle

    add  w0, w19, #20; mov w1, #66
    adrp x2, str_hist_title; add x2, x2, :lo12:str_hist_title
    ldr  w3, =COL_TEXT_PRI; mov w4, #1; bl draw_string

    add  w0, w19, #12; mov w1, #88; mov w2, #340; mov w3, #1
    ldr  w4, =COL_SEP; bl draw_rect

    adrp x9, history_count; ldr w0, [x9, :lo12:history_count]
    cbnz w0, .rhp_has_items

    adrp x0, str_hist_empty; add x0, x0, :lo12:str_hist_empty
    mov  w1, #1; bl gfx_measure_string
    mov  w3, #364; sub w0, w3, w0; lsr w0, w0, #1; add w0, w19, w0
    mov  w1, #160; adrp x2, str_hist_empty; add x2, x2, :lo12:str_hist_empty
    ldr  w3, =COL_TEXT_SEC; mov w4, #1; bl draw_string
    b    .rhp_bottom

.rhp_has_items:
    mov  w20, #0
.rhp_loop:
    adrp x9, history_count; ldr w0, [x9, :lo12:history_count]
    cmp  w20, w0; b.ge .rhp_bottom
    cmp  w20, #4; b.ge .rhp_bottom

    mov  w1, #42
    mul  w21, w20, w1
    add  w21, w21, #94                       // item_y

    adrp x9, history_hover; ldr w0, [x9, :lo12:history_hover]
    cmp  w20, w0; b.ne .rhp_no_hov
    add  w0, w19, #8; mov w1, w21; mov w2, #348; mov w3, #38
    ldr  w4, =COL_POPOVER_HOV; mov w5, w4; mov w6, #8; bl draw_squircle
.rhp_no_hov:
    add  w0, w19, #20
    add  w1, w21, #4
    adrp x2, history_entries; add x2, x2, :lo12:history_entries
    add  x2, x2, x20, lsl #6
    ldr  w3, =COL_TEXT_SEC; mov w4, #1; bl draw_string

    add  w0, w19, #20
    add  w1, w21, #20
    adrp x2, history_entries; add x2, x2, :lo12:history_entries
    add  x2, x2, #32
    add  x2, x2, x20, lsl #6
    ldr  w3, =COL_TEXT_PRI; mov w4, #1; bl draw_string

    add  w20, w20, #1
    b    .rhp_loop

.rhp_bottom:
    add  w0, w19, #12; mov w1, #268; mov w2, #340; mov w3, #1
    ldr  w4, =COL_SEP; bl draw_rect

    adrp x9, history_hover; ldr w0, [x9, :lo12:history_hover]
    cmp  w0, #10; b.ne .rhp_no_clrhov
    add  w0, w19, #8; mov w1, #274; mov w2, #348; mov w3, #32
    ldr  w4, =COL_POPOVER_HOV; mov w5, w4; mov w6, #8; bl draw_squircle
.rhp_no_clrhov:
    adrp x0, str_hist_clear; add x0, x0, :lo12:str_hist_clear
    mov  w1, #1; bl gfx_measure_string
    mov  w3, #364; sub w0, w3, w0; lsr w0, w0, #1; add w0, w19, w0
    mov  w1, #282; adrp x2, str_hist_clear; add x2, x2, :lo12:str_hist_clear
    ldr  w3, =COL_DEST; mov w4, #1; bl draw_string

    ldr  x21, [sp, #32]
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #48
    ret

// ==============================================================================
// Application Input Callbacks (Dispatched by assembly-ui)
// ==============================================================================

// calc_on_motion(w0=x, w1=y)
calc_on_motion:
    stp  x29, x30, [sp, #-32]!
    mov  x29, sp
    stp  x19, x20, [sp, #16]
    mov  w19, w0
    mov  w20, w1

    cmp  w19, #0
    b.lt .cm_leave

    adrp x9, hb_hover_mask;  str wzr, [x9, :lo12:hb_hover_mask]
    adrp x9, hist_btn_hover; str wzr, [x9, :lo12:hist_btn_hover]
    cmp  w20, #50
    b.ge .cm_chk_popovers

    mov  w0, w19
    mov  w1, w20
    mov  w2, #1
    bl   ui_headerbar_hit
    cmp  w0, #HB_HIT_MENU;  b.ne 1f; mov w1, #1; adrp x9, hb_hover_mask; str w1, [x9, :lo12:hb_hover_mask]; b .cm_chk_popovers
1:  cmp  w0, #HB_HIT_CLOSE; b.ne 2f; mov w1, #2; adrp x9, hb_hover_mask; str w1, [x9, :lo12:hb_hover_mask]; b .cm_chk_popovers
2:
    adrp x9, win_w; ldr w0, [x9, :lo12:win_w]
    sub  w0, w0, #92
    cmp  w19, w0; b.lt .cm_chk_popovers
    add  w0, w0, #36
    cmp  w19, w0; b.gt .cm_chk_popovers
    cmp  w20, #8;  b.lt .cm_chk_popovers
    cmp  w20, #42; b.gt .cm_chk_popovers
    mov  w1, #1
    adrp x9, hist_btn_hover; str w1, [x9, :lo12:hist_btn_hover]

.cm_chk_popovers:
    adrp x9, history_open; ldr w0, [x9, :lo12:history_open]
    cbz  w0, .cm_chk_menu

    adrp x9, win_w; ldr w0, [x9, :lo12:win_w]
    sub  w0, w0, #376
    cmp  w19, w0; b.lt .cm_no_h_hov
    add  w0, w0, #364
    cmp  w19, w0; b.gt .cm_no_h_hov
    cmp  w20, #94;  b.lt .cm_chk_h_clr
    cmp  w20, #262; b.ge .cm_chk_h_clr

    sub  w0, w20, #94
    mov  w1, #42
    udiv w0, w0, w1
    adrp x9, history_hover; str w0, [x9, :lo12:history_hover]
    b    .cm_redraw

.cm_chk_h_clr:
    cmp  w20, #268; b.lt .cm_no_h_hov
    cmp  w20, #310; b.gt .cm_no_h_hov
    mov  w0, #10
    adrp x9, history_hover; str w0, [x9, :lo12:history_hover]
    b    .cm_redraw

.cm_no_h_hov:
    mov  w0, #-1
    adrp x9, history_hover; str w0, [x9, :lo12:history_hover]
    b    .cm_redraw

.cm_chk_menu:
    adrp x9, menu_open; ldr w0, [x9, :lo12:menu_open]
    cbz  w0, .cm_redraw

    cmp  w19, #12;  b.lt .cm_no_m_hov
    cmp  w19, #242; b.gt .cm_no_m_hov
    cmp  w20, #56;  b.lt .cm_no_m_hov
    cmp  w20, #214; b.gt .cm_no_m_hov

    sub  w0, w20, #56
    mov  w1, #38
    udiv w0, w0, w1
    adrp x9, hover_menu; str w0, [x9, :lo12:hover_menu]
    b    .cm_redraw

.cm_no_m_hov:
    mov  w0, #-1
    adrp x9, hover_menu; str w0, [x9, :lo12:hover_menu]
    b    .cm_redraw

.cm_leave:
    adrp x9, hb_hover_mask;  str wzr, [x9, :lo12:hb_hover_mask]
    adrp x9, hist_btn_hover; str wzr, [x9, :lo12:hist_btn_hover]
    mov  w0, #-1
    adrp x9, hover_menu;     str w0,  [x9, :lo12:hover_menu]
    adrp x9, history_hover;  str w0,  [x9, :lo12:history_hover]

.cm_redraw:
    bl   ui_request_redraw
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

// calc_on_bpress(w0=x, w1=y)
calc_on_bpress:
    stp  x29, x30, [sp, #-32]!
    mov  x29, sp
    stp  x19, x20, [sp, #16]
    mov  w19, w0
    mov  w20, w1

    // 1. History Popover
    adrp x9, history_open; ldr w0, [x9, :lo12:history_open]
    cbz  w0, .cbp_chk_menu

    adrp x9, win_w; ldr w0, [x9, :lo12:win_w]
    sub  w0, w0, #376
    cmp  w19, w0; b.lt .cbp_close_hist
    add  w0, w0, #364
    cmp  w19, w0; b.gt .cbp_close_hist
    cmp  w20, #52;  b.lt .cbp_close_hist
    cmp  w20, #362; b.gt .cbp_close_hist

    cmp  w20, #94;  b.lt .cbp_chk_hist_clr
    cmp  w20, #262; b.ge .cbp_chk_hist_clr

    sub  w0, w20, #94
    mov  w1, #42
    udiv w0, w0, w1
    adrp x9, history_count; ldr w1, [x9, :lo12:history_count]
    cmp  w0, w1; b.ge .cbp_close_hist

    adrp x1, history_entries; add x1, x1, :lo12:history_entries
    add  x1, x1, #32
    add  x1, x1, x0, lsl #6
    adrp x2, disp_buf; add x2, x2, :lo12:disp_buf
.cbp_h_copy:
    ldrb w3, [x1], #1
    strb w3, [x2], #1
    cbnz w3, .cbp_h_copy

    adrp x9, curr_mode; ldr w0, [x9, :lo12:curr_mode]
    cmp  w0, #2; b.ne 1f
    bl   update_prog_readouts
1:  mov  w0, #1
    adrp x9, clr_next; str w0, [x9, :lo12:clr_next]
    b    .cbp_close_hist

.cbp_chk_hist_clr:
    cmp  w20, #268; b.lt .cbp_close_hist
    cmp  w20, #310; b.gt .cbp_close_hist
    bl   clear_history

.cbp_close_hist:
    adrp x9, history_open; str wzr, [x9, :lo12:history_open]
    bl   ui_request_redraw
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

.cbp_chk_menu:
    // 2. Mode Popover
    adrp x9, menu_open; ldr w0, [x9, :lo12:menu_open]
    cbz  w0, .cbp_chk_header

    cmp  w19, #12;  b.lt .cbp_close_menu
    cmp  w19, #242; b.gt .cbp_close_menu
    cmp  w20, #56;  b.lt .cbp_close_menu
    cmp  w20, #214; b.gt .cbp_close_menu

    sub  w0, w20, #56
    mov  w1, #38
    udiv w0, w0, w1
    cbz  w0, .cbp_set_basic
    cmp  w0, #1; b.eq .cbp_set_adv
    cmp  w0, #2; b.eq .cbp_set_prog
    cmp  w0, #3; b.eq .cbp_clr_hist
    b    .cbp_close_menu

.cbp_set_basic: adrp x9, curr_mode; str wzr, [x9, :lo12:curr_mode]; b .cbp_close_menu
.cbp_set_adv:   mov w0, #1; adrp x9, curr_mode; str w0, [x9, :lo12:curr_mode]; b .cbp_close_menu
.cbp_set_prog:  mov w0, #2; adrp x9, curr_mode; str w0, [x9, :lo12:curr_mode]; b .cbp_close_menu
.cbp_clr_hist:  adrp x9, hist_buf; add x9, x9, :lo12:hist_buf; strb wzr, [x9]
.cbp_close_menu:
    adrp x9, menu_open; str wzr, [x9, :lo12:menu_open]
    bl   ui_request_redraw
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

.cbp_chk_header:
    cmp  w20, #50
    b.ge .cbp_chk_display

    adrp x9, win_w; ldr w0, [x9, :lo12:win_w]
    sub  w0, w0, #92
    cmp  w19, w0; b.lt .cbp_hb_hit
    add  w0, w0, #36
    cmp  w19, w0; b.gt .cbp_hb_hit
    cmp  w20, #8;  b.lt .cbp_hb_hit
    cmp  w20, #42; b.gt .cbp_hb_hit
    adrp x9, menu_open; str wzr, [x9, :lo12:menu_open]
    adrp x9, history_open
    ldr  w0, [x9, :lo12:history_open]
    eor  w0, w0, #1
    str  w0, [x9, :lo12:history_open]
    bl   ui_request_redraw
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

.cbp_hb_hit:
    mov  w0, w19
    mov  w1, w20
    mov  w2, #1
    bl   ui_headerbar_hit
    cmp  w0, #HB_HIT_CLOSE; b.eq .cbp_quit
    cmp  w0, #HB_HIT_MENU;  b.eq .cbp_toggle_menu
    cmp  w0, #HB_HIT_DRAG;  b.eq .cbp_drag
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

.cbp_quit:
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    b    ui_quit

.cbp_toggle_menu:
    adrp x9, history_open; str wzr, [x9, :lo12:history_open]
    adrp x9, menu_open
    ldr  w0, [x9, :lo12:menu_open]
    eor  w0, w0, #1
    str  w0, [x9, :lo12:menu_open]
    bl   ui_request_redraw
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

.cbp_drag:
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    b    ui_start_drag

.cbp_chk_display:
    cmp  w20, #62; b.lt .cbp_chk_prog_bases
    cmp  w20, #96; b.ge .cbp_chk_prog_bases
    adrp x9, menu_open; str wzr, [x9, :lo12:menu_open]
    mov  w0, #1
    adrp x9, history_open; str w0, [x9, :lo12:history_open]
    bl   ui_request_redraw
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

.cbp_chk_prog_bases:
    adrp x9, curr_mode; ldr w0, [x9, :lo12:curr_mode]
    cmp  w0, #2; b.ne .cbp_chk_keypad
    cmp  w20, #108; b.lt .cbp_chk_keypad
    cmp  w20, #192; b.ge .cbp_chk_keypad

    sub  w0, w20, #108
    mov  w1, #20
    udiv w19, w0, w1                         // new_base
    cmp  w19, #3; b.le 1f
    mov  w19, #3
1:
    bl   parse_int64                         // x0 = current integer
    adrp x9, curr_base; str w19, [x9, :lo12:curr_base]
    adrp x1, disp_buf;  add x1, x1, :lo12:disp_buf
    bl   format_current_base
    bl   update_prog_readouts
    bl   ui_request_redraw
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

.cbp_chk_keypad:
    adrp x9, kp_y0; ldr w0, [x9, :lo12:kp_y0]
    cmp  w20, w0
    b.lt .cbp_ret

    adrp x9, kp_x0; ldr w1, [x9, :lo12:kp_x0]
    sub  w2, w19, w1                         // x - kp_x0
    cmp  w2, #0; b.lt .cbp_ret
    adrp x9, kp_stride_x; ldr w3, [x9, :lo12:kp_stride_x]
    udiv w2, w2, w3                          // col

    sub  w4, w20, w0                         // y - kp_y0
    cmp  w4, #0; b.lt .cbp_ret
    adrp x9, kp_stride_y; ldr w5, [x9, :lo12:kp_stride_y]
    udiv w4, w4, w5                          // row
    cmp  w4, #6; b.ge .cbp_ret

    adrp x9, curr_mode; ldr w0, [x9, :lo12:curr_mode]
    cmp  w0, #1; b.eq .cbp_click_adv
    cmp  w0, #2; b.eq .cbp_click_prog

    // Basic 4x6
    cmp  w2, #4; b.ge .cbp_ret
    mov  w3, #4
    madd w0, w4, w3, w2
    bl   exec_basic_key
    bl   ui_request_redraw
    b    .cbp_ret

.cbp_click_adv:
    // Scientific 6x6
    cmp  w2, #6; b.ge .cbp_ret
    mov  w3, #6
    madd w0, w4, w3, w2
    bl   exec_adv_key
    bl   ui_request_redraw
    b    .cbp_ret

.cbp_click_prog:
    // Programmer 5x6
    cmp  w2, #5; b.ge .cbp_ret
    mov  w3, #5
    madd w0, w4, w3, w2
    bl   exec_prog_key
    bl   ui_request_redraw

.cbp_ret:
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

// calc_on_brelease()
calc_on_brelease:
    mov  w0, #-1
    adrp x9, active_btn
    str  w0, [x9, :lo12:active_btn]
    b    ui_request_redraw

// calc_on_key(w0=x11_keycode, w1=shift)
calc_on_key:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp

    cbz  w1, .ck_unshifted
    cmp  w0, #21; b.eq .k_add                // Shift + '=' -> '+'
    cmp  w0, #17; b.eq .k_mul                // Shift + '8' -> '*'
    cmp  w0, #18; b.eq .k_lparen             // Shift + '9' -> '('
    cmp  w0, #19; b.eq .k_rparen             // Shift + '0' -> ')'
    cmp  w0, #14; b.eq .k_pct                // Shift + '5' -> '%'

.ck_unshifted:
    cmp  w0, #9;  b.eq .k_clear              // Esc
    cmp  w0, #54; b.eq .k_c_key              // 'c'

    adrp x9, curr_mode; ldr w2, [x9, :lo12:curr_mode]
    cmp  w2, #2; b.ne .k_not_hex
    adrp x9, curr_base; ldr w2, [x9, :lo12:curr_base]
    cbnz w2, .k_not_hex
    cmp  w0, #38; b.eq .k_hex_a
    cmp  w0, #56; b.eq .k_hex_b
    cmp  w0, #40; b.eq .k_hex_d
    cmp  w0, #26; b.eq .k_hex_e
    cmp  w0, #41; b.eq .k_hex_f

.k_not_hex:
    cmp  w0, #36;  b.eq .k_eval
    cmp  w0, #104; b.eq .k_eval
    cmp  w0, #22;  b.eq .k_bksp

    cmp  w0, #10; b.lt .k_chk_sym
    cmp  w0, #18; b.gt .k_chk_zero
    sub  w0, w0, #9
    add  w0, w0, #'0'
    bl   append_disp_char
    b    .ck_redraw

.k_chk_zero:
    cmp  w0, #19; b.ne .k_chk_sym
    mov  w0, #'0'
    bl   append_disp_char
    b    .ck_redraw

.k_chk_sym:
    cmp  w0, #60;  b.eq .k_dot
    cmp  w0, #61;  b.eq .k_div
    cmp  w0, #106; b.eq .k_div
    cmp  w0, #20;  b.eq .k_sub
    cmp  w0, #82;  b.eq .k_sub
    cmp  w0, #86;  b.eq .k_add
    cmp  w0, #63;  b.eq .k_mul
    cmp  w0, #21;  b.eq .k_eval
    cmp  w0, #91;  b.eq .k_dot
    cmp  w0, #90;  b.eq .k_kp0
    cmp  w0, #87;  b.eq .k_kp1
    cmp  w0, #88;  b.eq .k_kp2
    cmp  w0, #89;  b.eq .k_kp3
    cmp  w0, #83;  b.eq .k_kp4
    cmp  w0, #84;  b.eq .k_kp5
    cmp  w0, #85;  b.eq .k_kp6
    cmp  w0, #79;  b.eq .k_kp7
    cmp  w0, #80;  b.eq .k_kp8
    cmp  w0, #81;  b.eq .k_kp9
    ldp  x29, x30, [sp], #16
    ret

.k_kp0: mov w0, #'0'; bl append_disp_char; b .ck_redraw
.k_kp1: mov w0, #'1'; bl append_disp_char; b .ck_redraw
.k_kp2: mov w0, #'2'; bl append_disp_char; b .ck_redraw
.k_kp3: mov w0, #'3'; bl append_disp_char; b .ck_redraw
.k_kp4: mov w0, #'4'; bl append_disp_char; b .ck_redraw
.k_kp5: mov w0, #'5'; bl append_disp_char; b .ck_redraw
.k_kp6: mov w0, #'6'; bl append_disp_char; b .ck_redraw
.k_kp7: mov w0, #'7'; bl append_disp_char; b .ck_redraw
.k_kp8: mov w0, #'8'; bl append_disp_char; b .ck_redraw
.k_kp9: mov w0, #'9'; bl append_disp_char; b .ck_redraw
.k_dot: mov w0, #'.'; bl append_disp_char; b .ck_redraw

.k_add:    bl op_add;     b .ck_redraw
.k_sub:    bl op_sub;     b .ck_redraw
.k_mul:    bl op_mul;     b .ck_redraw
.k_div:    bl op_div;     b .ck_redraw
.k_lparen: bl op_lparen;  b .ck_redraw
.k_rparen: bl op_rparen;  b .ck_redraw
.k_pct:    bl op_percent; b .ck_redraw

.k_c_key:
    adrp x9, curr_mode; ldr w2, [x9, :lo12:curr_mode]
    cmp  w2, #2; b.ne .k_clear
    adrp x9, curr_base; ldr w2, [x9, :lo12:curr_base]
    cbnz w2, .k_clear
    mov  w0, #'C'
    bl   append_disp_char
    b    .ck_redraw

.k_hex_a: mov w0, #'A'; bl append_disp_char; b .ck_redraw
.k_hex_b: mov w0, #'B'; bl append_disp_char; b .ck_redraw
.k_hex_d: mov w0, #'D'; bl append_disp_char; b .ck_redraw
.k_hex_e: mov w0, #'E'; bl append_disp_char; b .ck_redraw
.k_hex_f: mov w0, #'F'; bl append_disp_char; b .ck_redraw

.k_clear: bl clear_disp;      b .ck_redraw
.k_eval:  bl eval_expression; b .ck_redraw
.k_bksp:  bl bksp_disp

.ck_redraw:
    bl   ui_request_redraw
    ldp  x29, x30, [sp], #16
    ret
