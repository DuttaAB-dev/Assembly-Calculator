// ==============================================================================
// Assembly-Calculator - Core Arithmetic & Computation Engine (ARMv8 / AArch64)
//
// Free of C runtime (libc), dynamic linkers, or external dependencies.
// Direct ARMv8 hardware instructions: IEEE-754 double scalar FPU, 64-bit ALU,
// pure-assembly math routines (sin/cos/tan/ln/log10/exp/pow), & base conversion.
// ==============================================================================

.global append_disp_char, clear_disp, bksp_disp, toggle_sign
.global exec_basic_key, exec_adv_key, exec_prog_key
.global eval_expression, update_prog_readouts
.global parse_double, format_double, parse_int64, format_current_base
.global op_add, op_sub, op_mul, op_div, op_percent, op_pow, op_lparen, op_rparen
.global build_live_preview

.extern disp_buf, hist_buf, hex_buf, dec_buf, oct_buf, bin_buf
.extern curr_mode, curr_base, pending_op, clr_next, acc_val, acc_int
.extern commit_history, clear_history
.extern preview_buf, paren_depth, paren_stack_acc, paren_stack_op

// ==============================================================================
// Read-Only Data Section (.rodata)
// ==============================================================================
.section .rodata
.align 3

// Floating-point constants
fp_zero:      .double 0.0
fp_one:       .double 1.0
fp_half:      .double 0.5
fp_two:       .double 2.0
fp_ten:       .double 10.0
fp_hundred:   .double 100.0
fp_eps:       .double 0.00000001                // 1e-8 fractional cutoff
fp_deg2rad:   .double 0.017453292519943295      // pi / 180
fp_pi:        .double 3.14159265358979323846
fp_e:         .double 2.71828182845904523536
fp_max_i64:   .double 9223372036854774784.0     // largest double <= INT64_MAX

// Cody-Waite pi/2 reduction constants
fp_inv_pio2:  .quad 0x3FE45F306DC9C883          // 2 / pi
fp_pio2_1:    .quad 0x3FF921FB54400000          // pi/2 high bits
fp_pio2_2:    .quad 0x3DD0B4611A600000          // pi/2 mid bits
fp_pio2_3:    .quad 0x3BA3198A2E037073          // pi/2 low bits

// Logarithm / Exponential constants
fp_sqrt2:     .quad 0x3FF6A09E667F3BCD          // sqrt(2)
fp_ln2_hi:    .quad 0x3FE62E42FEE00000          // ln(2) hi
fp_ln2_lo:    .quad 0x3DEA39EF35793C76          // ln(2) lo
fp_log2e:     .quad 0x3FF71547652B82FE          // 1 / ln(2)
fp_log10e:    .quad 0x3FDBCB7B1526E50E          // log10(e)
fp_exp_hi:    .double 709.78
fp_exp_lo:    .double -745.13
fp_two54:     .double 18014398509481984.0       // 2^54 for subnormal normalization

// Sin / Cos Taylor coefficients
fp_s1:        .double -0.16666666666666666      // -1/3!
fp_s2:        .double  0.008333333333333333     //  1/5!
fp_s3:        .double -0.0001984126984126984    // -1/7!
fp_s4:        .double  2.7557319223985893e-6    //  1/9!
fp_s5:        .double -2.505210838544172e-8     // -1/11!
fp_s6:        .double  1.6059043836821613e-10   //  1/13!
fp_s7:        .double -7.647163731819816e-13    // -1/15!
fp_s8:        .double  2.8114572543455206e-15   //  1/17!

fp_c1:        .double -0.5                      // -1/2!
fp_c2:        .double  0.041666666666666664     //  1/4!
fp_c3:        .double -0.001388888888888889     // -1/6!
fp_c4:        .double  2.48015873015873e-5      //  1/8!
fp_c5:        .double -2.7557319223985893e-7    // -1/10!
fp_c6:        .double  2.08767569878681e-9      //  1/12!
fp_c7:        .double -1.1470745597729725e-11   // -1/14!
fp_c8:        .double  4.779477332387385e-14    //  1/16!

// atanh series odd reciprocals: 1/3 .. 1/19
fp_l1:        .double 0.33333333333333333
fp_l2:        .double 0.2
fp_l3:        .double 0.14285714285714285
fp_l4:        .double 0.1111111111111111
fp_l5:        .double 0.09090909090909091
fp_l6:        .double 0.07692307692307693
fp_l7:        .double 0.06666666666666667
fp_l8:        .double 0.058823529411764705
fp_l9:        .double 0.05263157894736842

// exp(r) Taylor 1/k! for k=2..14
fp_e2:        .double 0.5
fp_e3:        .double 0.16666666666666666
fp_e4:        .double 0.041666666666666664
fp_e5:        .double 0.008333333333333333
fp_e6:        .double 0.001388888888888889
fp_e7:        .double 0.0001984126984126984
fp_e8:        .double 2.48015873015873e-5
fp_e9:        .double 2.7557319223985893e-6
fp_e10:       .double 2.7557319223985893e-7
fp_e11:       .double 2.505210838544172e-8
fp_e12:       .double 2.08767569878681e-9
fp_e13:       .double 1.6059043836821613e-10
fp_e14:       .double 1.1470745597729725e-11

// Error & Formatting Strings
str_err_div:  .asciz "Cannot divide by 0"
str_err_nan:  .asciz "Error"

str_fn_sin:   .asciz "sin("
str_fn_cos:   .asciz "cos("
str_fn_tan:   .asciz "tan("
str_fn_sqrt:  .asciz "√("
str_fn_inv:   .asciz "1/("
str_fn_ln:    .asciz "ln("
str_fn_log:   .asciz "log("
str_fn_pi:    .asciz "π ="
str_fn_e:     .asciz "e ="
str_fn_abs:   .asciz "abs("
str_fn_10x:   .asciz "10^("

str_sym_and:  .asciz " & "
str_sym_or:   .asciz " | "
str_sym_xor:  .asciz " ^ "
str_sym_shl:  .asciz " << "
str_sym_shr:  .asciz " >> "

// ==============================================================================
// Executable Code Section (.text)
// ==============================================================================
.section .text
.align 2

// Helper macro-style load for global addresses: uses x9 scratch
// Not needed as macro, we use explicit adrp + add/ldr.

// ------------------------------------------------------------------------------
// append_disp_char(w0=ascii_char)
// Appends a single ASCII character to disp_buf with mode/base validation.
// ------------------------------------------------------------------------------
append_disp_char:
    and  w0, w0, #0xFF
    adrp x9, curr_mode
    ldr  w1, [x9, :lo12:curr_mode]
    cmp  w1, #2
    b.ne .ap_check_dot

    // Programmer Mode: reject decimal point
    cmp  w0, #'.'
    b.eq .ap_ret

    adrp x9, curr_base
    ldr  w1, [x9, :lo12:curr_base]
    cbz  w1, .ap_val_hex
    cmp  w1, #1
    b.eq .ap_val_dec
    cmp  w1, #2
    b.eq .ap_val_oct
    cmp  w1, #3
    b.eq .ap_val_bin
    b    .ap_valid

.ap_val_hex:
    cmp  w0, #'0'
    b.lt .ap_ret
    cmp  w0, #'9'
    b.le .ap_valid
    cmp  w0, #'A'
    b.lt .ap_ret
    cmp  w0, #'F'
    b.le .ap_valid
    cmp  w0, #'a'
    b.lt .ap_ret
    cmp  w0, #'f'
    b.gt .ap_ret
    sub  w0, w0, #('a' - 'A')                // Normalize hex letter to uppercase
    b    .ap_valid

.ap_val_dec:
    cmp  w0, #'0'
    b.lt .ap_ret
    cmp  w0, #'9'
    b.gt .ap_ret
    b    .ap_valid

.ap_val_oct:
    cmp  w0, #'0'
    b.lt .ap_ret
    cmp  w0, #'7'
    b.gt .ap_ret
    b    .ap_valid

.ap_val_bin:
    cmp  w0, #'0'
    b.lt .ap_ret
    cmp  w0, #'1'
    b.gt .ap_ret
    b    .ap_valid

.ap_check_dot:
    // Basic / Scientific Mode: prevent duplicate decimal points
    cmp  w0, #'.'
    b.ne .ap_valid

    adrp x1, disp_buf
    add  x1, x1, :lo12:disp_buf
.ap_dot_scan:
    ldrb w2, [x1], #1
    cbz  w2, .ap_valid
    cmp  w2, #'.'
    b.eq .ap_ret
    b    .ap_dot_scan

.ap_valid:
    adrp x9, clr_next
    ldr  w1, [x9, :lo12:clr_next]
    cbz  w1, .ap_cont
    adrp x2, disp_buf
    add  x2, x2, :lo12:disp_buf
    strb wzr, [x2]
    str  wzr, [x9, :lo12:clr_next]

.ap_cont:
    adrp x1, disp_buf
    add  x1, x1, :lo12:disp_buf
    mov  x2, #0
.ap_len:
    ldrb w3, [x1, x2]
    cbz  w3, .ap_insert
    add  x2, x2, #1
    cmp  x2, #28
    b.ge .ap_ret
    b    .ap_len

.ap_insert:
    cmp  x2, #1
    b.ne .do_ap
    ldrb w3, [x1]
    cmp  w3, #'0'
    b.ne .do_ap
    cmp  w0, #'.'
    b.eq .do_ap
    strb w0, [x1]                            // Replace leading '0'
    b    .ap_sync_prog

.do_ap:
    strb w0, [x1, x2]
    add  x2, x2, #1
    strb wzr, [x1, x2]

.ap_sync_prog:
    adrp x9, curr_mode
    ldr  w1, [x9, :lo12:curr_mode]
    cmp  w1, #2
    b.ne .ap_ret
    b    update_prog_readouts

.ap_ret:
    ret

// ------------------------------------------------------------------------------
// clear_disp()
// Resets display buffer, history expression line, pending operator, and accumulators.
// ------------------------------------------------------------------------------
clear_disp:
    adrp x0, disp_buf
    add  x0, x0, :lo12:disp_buf
    mov  w1, #'0'
    strb w1, [x0]
    strb wzr, [x0, #1]

    adrp x0, hist_buf
    add  x0, x0, :lo12:hist_buf
    strb wzr, [x0]

    adrp x0, pending_op
    str  wzr, [x0, :lo12:pending_op]
    adrp x0, clr_next
    str  wzr, [x0, :lo12:clr_next]
    adrp x0, paren_depth
    str  wzr, [x0, :lo12:paren_depth]
    adrp x0, acc_val
    str  xzr, [x0, :lo12:acc_val]
    adrp x0, acc_int
    str  xzr, [x0, :lo12:acc_int]

    adrp x0, curr_mode
    ldr  w0, [x0, :lo12:curr_mode]
    cmp  w0, #2
    b.ne 1f
    b    update_prog_readouts
1:  ret

// ------------------------------------------------------------------------------
// bksp_disp()
// Removes rightmost character from disp_buf.
// ------------------------------------------------------------------------------
bksp_disp:
    adrp x0, disp_buf
    add  x0, x0, :lo12:disp_buf
    mov  x1, #0
.bkl:
    ldrb w2, [x0, x1]
    cbz  w2, .bk_found
    add  x1, x1, #1
    b    .bkl
.bk_found:
    cmp  x1, #1
    b.le .bk_reset
    sub  x1, x1, #1
    strb wzr, [x0, x1]
    b    .bk_check_prog
.bk_reset:
    mov  w2, #'0'
    strb w2, [x0]
    strb wzr, [x0, #1]
.bk_check_prog:
    adrp x0, curr_mode
    ldr  w0, [x0, :lo12:curr_mode]
    cmp  w0, #2
    b.ne 1f
    b    update_prog_readouts
1:  ret

// ------------------------------------------------------------------------------
// toggle_sign()
// Inverts numeric sign (+/-) of disp_buf.
// ------------------------------------------------------------------------------
toggle_sign:
    adrp x0, disp_buf
    add  x0, x0, :lo12:disp_buf
    ldrb w1, [x0]
    cmp  w1, #'0'
    b.ne .ts_check_neg
    ldrb w2, [x0, #1]
    cbz  w2, .ts_ret

.ts_check_neg:
    cmp  w1, #'-'
    b.ne .ts_add_neg

    add  x1, x0, #1
.ts_copy:
    ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, .ts_copy
    b    .ts_check_prog

.ts_add_neg:
    mov  x1, #30
.ts_shift:
    ldrb w2, [x0, x1]
    add  x3, x1, #1
    strb w2, [x0, x3]
    subs x1, x1, #1
    b.ge .ts_shift
    mov  w2, #'-'
    strb w2, [x0]

.ts_check_prog:
    adrp x0, curr_mode
    ldr  w0, [x0, :lo12:curr_mode]
    cmp  w0, #2
    b.ne .ts_ret
    b    update_prog_readouts
.ts_ret:
    ret

// ------------------------------------------------------------------------------
// op_percent()
// Divides active display value by 100.0 (disabled in Programmer Mode).
// ------------------------------------------------------------------------------
op_percent:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp

    adrp x0, curr_mode
    ldr  w0, [x0, :lo12:curr_mode]
    cmp  w0, #2
    b.eq .pct_ret

    adrp x0, disp_buf
    add  x0, x0, :lo12:disp_buf
    ldrb w1, [x0]
    cbz  w1, .pct_ret

    bl   parse_double
    adrp x0, fp_hundred
    ldr  d1, [x0, :lo12:fp_hundred]
    fdiv d0, d0, d1

    adrp x0, disp_buf
    add  x0, x0, :lo12:disp_buf
    bl   format_double

    mov  w1, #1
    adrp x0, clr_next
    str  w1, [x0, :lo12:clr_next]

.pct_ret:
    ldp  x29, x30, [sp], #16
    ret

// ------------------------------------------------------------------------------
// op_lparen() / op_rparen()
// Parentheses stack for nested grouping.
// ------------------------------------------------------------------------------
op_lparen:
    adrp x9, paren_depth
    ldr  w0, [x9, :lo12:paren_depth]
    cmp  w0, #15
    b.ge .lp_ret

    adrp x1, paren_stack_acc
    add  x1, x1, :lo12:paren_stack_acc
    adrp x2, acc_val
    ldr  d0, [x2, :lo12:acc_val]
    str  d0, [x1, w0, uxtw #3]

    adrp x1, paren_stack_op
    add  x1, x1, :lo12:paren_stack_op
    adrp x3, pending_op
    ldr  w4, [x3, :lo12:pending_op]
    str  w4, [x1, w0, uxtw #2]

    add  w0, w0, #1
    str  w0, [x9, :lo12:paren_depth]

    str  xzr, [x2, :lo12:acc_val]
    str  wzr, [x3, :lo12:pending_op]
    mov  w4, #1
    adrp x5, clr_next
    str  w4, [x5, :lo12:clr_next]

    adrp x0, hist_buf
    add  x0, x0, :lo12:hist_buf
.lp_find:
    ldrb w1, [x0]
    cbz  w1, .lp_app
    add  x0, x0, #1
    b    .lp_find
.lp_app:
    mov  w1, #'('
    strb w1, [x0]
    strb wzr, [x0, #1]
.lp_ret:
    ret

op_rparen:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp

    adrp x9, paren_depth
    ldr  w0, [x9, :lo12:paren_depth]
    cbz  w0, .rp_ret

    adrp x1, pending_op
    ldr  w2, [x1, :lo12:pending_op]
    cbz  w2, .rp_no_eval
    bl   eval_math_only
.rp_no_eval:
    adrp x0, hist_buf
    add  x0, x0, :lo12:hist_buf
.rp_find:
    ldrb w1, [x0]
    cbz  w1, .rp_app
    add  x0, x0, #1
    b    .rp_find
.rp_app:
    mov  w1, #')'
    strb w1, [x0]
    strb wzr, [x0, #1]

    adrp x9, paren_depth
    ldr  w0, [x9, :lo12:paren_depth]
    sub  w0, w0, #1
    str  w0, [x9, :lo12:paren_depth]

    adrp x1, paren_stack_acc
    add  x1, x1, :lo12:paren_stack_acc
    ldr  d0, [x1, w0, uxtw #3]
    adrp x2, acc_val
    str  d0, [x2, :lo12:acc_val]

    adrp x1, paren_stack_op
    add  x1, x1, :lo12:paren_stack_op
    ldr  w3, [x1, w0, uxtw #2]
    adrp x4, pending_op
    str  w3, [x4, :lo12:pending_op]

    mov  w3, #1
    adrp x5, clr_next
    str  w3, [x5, :lo12:clr_next]

.rp_ret:
    ldp  x29, x30, [sp], #16
    ret

// ------------------------------------------------------------------------------
// Keypad Dispatchers
// ------------------------------------------------------------------------------
exec_basic_key:
    cmp  w0, #0;  b.eq clear_disp
    cmp  w0, #1;  b.eq op_lparen
    cmp  w0, #2;  b.eq op_rparen
    cmp  w0, #3;  b.eq bksp_disp
    cmp  w0, #4;  b.eq op_percent
    cmp  w0, #5;  b.eq .f_sqrt
    cmp  w0, #6;  b.eq .f_sq
    cmp  w0, #7;  b.eq op_div
    cmp  w0, #8;  b.eq .d7
    cmp  w0, #9;  b.eq .d8
    cmp  w0, #10; b.eq .d9
    cmp  w0, #11; b.eq op_mul
    cmp  w0, #12; b.eq .d4
    cmp  w0, #13; b.eq .d5
    cmp  w0, #14; b.eq .d6
    cmp  w0, #15; b.eq op_sub
    cmp  w0, #16; b.eq .d1
    cmp  w0, #17; b.eq .d2
    cmp  w0, #18; b.eq .d3
    cmp  w0, #19; b.eq op_add
    cmp  w0, #20; b.eq toggle_sign
    cmp  w0, #21; b.eq .d0
    cmp  w0, #22; b.eq .d_dot
    cmp  w0, #23; b.eq eval_expression
    ret

.d7:    mov w0, #'7'; b append_disp_char
.d8:    mov w0, #'8'; b append_disp_char
.d9:    mov w0, #'9'; b append_disp_char
.d4:    mov w0, #'4'; b append_disp_char
.d5:    mov w0, #'5'; b append_disp_char
.d6:    mov w0, #'6'; b append_disp_char
.d1:    mov w0, #'1'; b append_disp_char
.d2:    mov w0, #'2'; b append_disp_char
.d3:    mov w0, #'3'; b append_disp_char
.d0:    mov w0, #'0'; b append_disp_char
.d_dot: mov w0, #'.'; b append_disp_char

exec_adv_key:
    cmp  w0, #0;  b.eq .f_sin
    cmp  w0, #1;  b.eq .f_ln
    cmp  w0, #2;  b.eq clear_disp
    cmp  w0, #3;  b.eq op_lparen
    cmp  w0, #4;  b.eq op_rparen
    cmp  w0, #5;  b.eq bksp_disp
    cmp  w0, #6;  b.eq .f_cos
    cmp  w0, #7;  b.eq .f_log
    cmp  w0, #8;  b.eq op_percent
    cmp  w0, #9;  b.eq .f_sqrt
    cmp  w0, #10; b.eq .f_sq
    cmp  w0, #11; b.eq op_div
    cmp  w0, #12; b.eq .f_tan
    cmp  w0, #13; b.eq op_pow
    cmp  w0, #14; b.eq .d7
    cmp  w0, #15; b.eq .d8
    cmp  w0, #16; b.eq .d9
    cmp  w0, #17; b.eq op_mul
    cmp  w0, #18; b.eq .f_pi
    cmp  w0, #19; b.eq .f_e
    cmp  w0, #20; b.eq .d4
    cmp  w0, #21; b.eq .d5
    cmp  w0, #22; b.eq .d6
    cmp  w0, #23; b.eq op_sub
    cmp  w0, #24; b.eq .f_inv
    cmp  w0, #25; b.eq .f_abs
    cmp  w0, #26; b.eq .d1
    cmp  w0, #27; b.eq .d2
    cmp  w0, #28; b.eq .d3
    cmp  w0, #29; b.eq op_add
    cmp  w0, #30; b.eq .f_fact
    cmp  w0, #31; b.eq .f_10x
    cmp  w0, #32; b.eq toggle_sign
    cmp  w0, #33; b.eq .d0
    cmp  w0, #34; b.eq .d_dot
    cmp  w0, #35; b.eq eval_expression
    ret

exec_prog_key:
    cmp  w0, #0;  b.eq .p_and
    cmp  w0, #1;  b.eq .p_or
    cmp  w0, #2;  b.eq .p_xor
    cmp  w0, #3;  b.eq .p_not
    cmp  w0, #4;  b.eq clear_disp
    cmp  w0, #5;  b.eq .p_shl
    cmp  w0, #6;  b.eq .p_shr
    cmp  w0, #7;  b.eq .hex_A
    cmp  w0, #8;  b.eq .hex_B
    cmp  w0, #9;  b.eq bksp_disp
    cmp  w0, #10; b.eq .d7
    cmp  w0, #11; b.eq .d8
    cmp  w0, #12; b.eq .d9
    cmp  w0, #13; b.eq .hex_C
    cmp  w0, #14; b.eq op_div
    cmp  w0, #15; b.eq .d4
    cmp  w0, #16; b.eq .d5
    cmp  w0, #17; b.eq .d6
    cmp  w0, #18; b.eq .hex_D
    cmp  w0, #19; b.eq op_mul
    cmp  w0, #20; b.eq .d1
    cmp  w0, #21; b.eq .d2
    cmp  w0, #22; b.eq .d3
    cmp  w0, #23; b.eq .hex_E
    cmp  w0, #24; b.eq op_sub
    cmp  w0, #25; b.eq .d0
    cmp  w0, #26; b.eq toggle_sign
    cmp  w0, #27; b.eq eval_expression
    cmp  w0, #28; b.eq .hex_F
    cmp  w0, #29; b.eq op_add
    ret

.hex_A: mov w0, #'A'; b .hex_do
.hex_B: mov w0, #'B'; b .hex_do
.hex_C: mov w0, #'C'; b .hex_do
.hex_D: mov w0, #'D'; b .hex_do
.hex_E: mov w0, #'E'; b .hex_do
.hex_F: mov w0, #'F'
.hex_do:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    bl   append_disp_char
    bl   update_prog_readouts
    ldp  x29, x30, [sp], #16
    ret

// ------------------------------------------------------------------------------
// Operator Handlers & apply_op
// ------------------------------------------------------------------------------
op_add: mov w0, #1; mov w1, #'+'; b apply_op
op_sub: mov w0, #2; mov w1, #'-'; b apply_op
op_mul: mov w0, #3; mov w1, #132; b apply_op   // '×'
op_div: mov w0, #4; mov w1, #131; b apply_op   // '÷'
op_pow: mov w0, #5; mov w1, #'^'; b apply_op

// apply_op(w0=op_id, w1=sym_byte)
apply_op:
    stp  x29, x30, [sp, #-32]!
    mov  x29, sp
    stp  x19, x20, [sp, #16]
    mov  w19, w0
    mov  w20, w1

    adrp x0, curr_mode
    ldr  w0, [x0, :lo12:curr_mode]
    cmp  w0, #2
    b.eq .ao_prog

    adrp x0, pending_op
    ldr  w0, [x0, :lo12:pending_op]
    cbz  w0, .ao_fresh

    adrp x0, clr_next
    ldr  w0, [x0, :lo12:clr_next]
    cbnz w0, .ao_update_sym

    bl   eval_math_only

.ao_fresh:
    adrp x0, disp_buf
    add  x0, x0, :lo12:disp_buf
    bl   parse_double
    adrp x0, acc_val
    str  d0, [x0, :lo12:acc_val]

.ao_update_sym:
    adrp x0, hist_buf
    add  x0, x0, :lo12:hist_buf
    adrp x1, disp_buf
    add  x1, x1, :lo12:disp_buf
.ao_cpy:
    ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, .ao_cpy
    sub  x0, x0, #1

    mov  w2, #' '
    strb w2, [x0]
    strb w20, [x0, #1]
    strb w2, [x0, #2]
    strb wzr, [x0, #3]

    adrp x0, pending_op
    str  w19, [x0, :lo12:pending_op]
    mov  w2, #1
    adrp x0, clr_next
    str  w2, [x0, :lo12:clr_next]

    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

.ao_prog:
    adrp x0, pending_op
    ldr  w0, [x0, :lo12:pending_op]
    cbz  w0, .ao_prog_fresh

    adrp x0, clr_next
    ldr  w0, [x0, :lo12:clr_next]
    cbnz w0, .ao_prog_sym

    bl   eval_prog_math_only
    adrp x1, acc_int
    str  x0, [x1, :lo12:acc_int]
    adrp x1, disp_buf
    add  x1, x1, :lo12:disp_buf
    bl   format_current_base
    bl   update_prog_readouts
    b    .ao_prog_sym

.ao_prog_fresh:
    bl   parse_int64
    adrp x1, acc_int
    str  x0, [x1, :lo12:acc_int]

.ao_prog_sym:
    adrp x0, hist_buf
    add  x0, x0, :lo12:hist_buf
    adrp x1, disp_buf
    add  x1, x1, :lo12:disp_buf
.ao_prog_cpy:
    ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, .ao_prog_cpy
    sub  x0, x0, #1

    mov  w2, #' '
    strb w2, [x0]
    strb w20, [x0, #1]
    strb w2, [x0, #2]
    strb wzr, [x0, #3]

    adrp x0, pending_op
    str  w19, [x0, :lo12:pending_op]
    mov  w2, #1
    adrp x0, clr_next
    str  w2, [x0, :lo12:clr_next]

    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

// ------------------------------------------------------------------------------
// eval_expression()
// ------------------------------------------------------------------------------
eval_expression:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp

    adrp x0, pending_op
    ldr  w0, [x0, :lo12:pending_op]
    cbz  w0, .ee_ret

    adrp x0, curr_mode
    ldr  w0, [x0, :lo12:curr_mode]
    cmp  w0, #2
    b.eq .ee_prog

    // hist_buf += disp_buf + " ="
    adrp x0, hist_buf
    add  x0, x0, :lo12:hist_buf
.ee_find_end:
    ldrb w1, [x0]
    cbz  w1, .ee_cat_disp
    add  x0, x0, #1
    b    .ee_find_end
.ee_cat_disp:
    adrp x1, disp_buf
    add  x1, x1, :lo12:disp_buf
.ee_cpy2:
    ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, .ee_cpy2
    sub  x0, x0, #1
    mov  w2, #' '
    strb w2, [x0]
    mov  w2, #'='
    strb w2, [x0, #1]
    strb wzr, [x0, #2]

    bl   eval_math_only

.ee_paren_loop:
    adrp x9, paren_depth
    ldr  w0, [x9, :lo12:paren_depth]
    cbz  w0, .ee_paren_done
    sub  w0, w0, #1
    str  w0, [x9, :lo12:paren_depth]

    adrp x1, paren_stack_acc
    add  x1, x1, :lo12:paren_stack_acc
    ldr  d0, [x1, w0, uxtw #3]
    adrp x2, acc_val
    str  d0, [x2, :lo12:acc_val]

    adrp x1, paren_stack_op
    add  x1, x1, :lo12:paren_stack_op
    ldr  w3, [x1, w0, uxtw #2]
    adrp x4, pending_op
    str  w3, [x4, :lo12:pending_op]
    cbz  w3, .ee_paren_loop
    bl   eval_math_only
    b    .ee_paren_loop

.ee_paren_done:
    bl   scifn_append_res
    bl   commit_history
    adrp x0, pending_op
    str  wzr, [x0, :lo12:pending_op]
    mov  w1, #1
    adrp x0, clr_next
    str  w1, [x0, :lo12:clr_next]
.ee_ret:
    ldp  x29, x30, [sp], #16
    ret

.ee_prog:
    ldp  x29, x30, [sp], #16
    b    eval_prog_op

// ------------------------------------------------------------------------------
// eval_math_only()
// Evaluates (acc_val op disp_buf) and stores result in acc_val and disp_buf.
// ------------------------------------------------------------------------------
eval_math_only:
    stp  x29, x30, [sp, #-32]!
    mov  x29, sp
    str  d8, [sp, #16]

    adrp x0, acc_val
    ldr  d8, [x0, :lo12:acc_val]             // d8 = lhs
    adrp x0, disp_buf
    add  x0, x0, :lo12:disp_buf
    bl   parse_double                        // d0 = rhs
    fmov d1, d0                              // d1 = rhs, d0 = lhs
    fmov d0, d8

    adrp x0, pending_op
    ldr  w0, [x0, :lo12:pending_op]
    cmp  w0, #1; b.eq .emo_add
    cmp  w0, #2; b.eq .emo_sub
    cmp  w0, #3; b.eq .emo_mul
    cmp  w0, #4; b.eq .emo_div
    cmp  w0, #5; b.eq .emo_pow
    b    .emo_ret

.emo_add:
    fadd d0, d0, d1
    b    .emo_save
.emo_sub:
    fsub d0, d0, d1
    b    .emo_save
.emo_mul:
    fmul d0, d0, d1
    b    .emo_save
.emo_div:
    fcmp d1, #0.0
    b.ne .emo_do_div
    adrp x0, disp_buf
    add  x0, x0, :lo12:disp_buf
    adrp x1, str_err_div
    add  x1, x1, :lo12:str_err_div
.emo_err_cpy:
    ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, .emo_err_cpy
    b    .emo_ret
.emo_do_div:
    fdiv d0, d0, d1
    b    .emo_save
.emo_pow:
    bl   math_pow

.emo_save:
    adrp x0, acc_val
    str  d0, [x0, :lo12:acc_val]
    adrp x0, disp_buf
    add  x0, x0, :lo12:disp_buf
    bl   format_double

.emo_ret:
    ldr  d8, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

// ------------------------------------------------------------------------------
// parse_double(x0=str) -> d0
// ------------------------------------------------------------------------------
parse_double:
    mov  x1, #0                              // int_acc
    mov  w2, #0                              // is_neg

.pd_skip_ws:
    ldrb w3, [x0]
    cmp  w3, #' '
    b.ne .pd_chk_sign
    add  x0, x0, #1
    b    .pd_skip_ws

.pd_chk_sign:
    cmp  w3, #'-'
    b.ne .pd_int
    mov  w2, #1
    add  x0, x0, #1

.pd_int:
    ldrb w3, [x0]
    cbz  w3, .pd_finish
    cmp  w3, #'.'
    b.eq .pd_frac_start
    cmp  w3, #'0'
    b.lt .pd_finish
    cmp  w3, #'9'
    b.gt .pd_finish

    sub  w3, w3, #'0'
    mov  x4, #10
    mul  x1, x1, x4
    add  x1, x1, x3
    add  x0, x0, #1
    b    .pd_int

.pd_frac_start:
    add  x0, x0, #1
    ucvtf d0, x1
    adrp x9, fp_zero
    ldr  d1, [x9, :lo12:fp_zero]             // frac_sum = 0.0
    adrp x9, fp_one
    ldr  d2, [x9, :lo12:fp_one]              // divisor = 1.0
    adrp x9, fp_ten
    ldr  d3, [x9, :lo12:fp_ten]              // 10.0

.pd_frac:
    ldrb w3, [x0]
    cbz  w3, .pd_frac_end
    cmp  w3, #'0'
    b.lt .pd_frac_end
    cmp  w3, #'9'
    b.gt .pd_frac_end

    sub  w3, w3, #'0'
    fmul d2, d2, d3
    ucvtf d4, w3
    fdiv d4, d4, d2
    fadd d1, d1, d4
    add  x0, x0, #1
    b    .pd_frac

.pd_frac_end:
    fadd d0, d0, d1
    cbz  w2, .pd_ret
    fneg d0, d0
.pd_ret:
    ret

.pd_finish:
    ucvtf d0, x1
    cbz  w2, .pd_ret
    fneg d0, d0
    ret

// ------------------------------------------------------------------------------
// format_double(d0=val, x0=dst)
// Formats IEEE-754 double into ASCII string at dst (NaN/Inf -> "Error", up to 6 frac digits).
// ------------------------------------------------------------------------------
format_double:
    stp  x29, x30, [sp, #-48]!
    mov  x29, sp
    stp  x19, x20, [sp, #16]
    str  x21, [sp, #32]

    mov  x19, x0                             // x19 = start of dst (for strip guard)
    mov  x20, x0                             // x20 = cursor

    // Check NaN or Inf: ((bits >> 52) & 0x7FF) == 0x7FF
    fmov x1, d0
    lsr  x2, x1, #52
    and  x2, x2, #0x7FF
    cmp  x2, #0x7FF
    b.eq .fd_nan

    // Check magnitude >= MAX_I64 (overflow fallback)
    fabs d1, d0
    adrp x9, fp_max_i64
    ldr  d2, [x9, :lo12:fp_max_i64]
    fcmp d1, d2
    b.ge .fd_nan

    // Check negative sign (treat |x| < fp_eps if negative zero as positive zero)
    fcmp d0, #0.0
    b.ge .fd_pos
    mov  w2, #'-'
    strb w2, [x20], #1
    fneg d0, d0

.fd_pos:
    fcvtzu x0, d0
    mov  x21, x0                             // save int_part
    mov  x1, x20
    bl   int_to_str                          // returns updated cursor in x0
    mov  x20, x0

    ucvtf d1, x21
    fsub d0, d0, d1                          // frac = d0 - int_part

    adrp x9, fp_eps
    ldr  d2, [x9, :lo12:fp_eps]
    fcmp d0, d2
    b.ls .fd_null_ret                        // frac <= 1e-8 -> integer output

    mov  w2, #'.'
    strb w2, [x20], #1

    adrp x9, fp_ten
    ldr  d3, [x9, :lo12:fp_ten]
    mov  w4, #6
.fd_frac_loop:
    fmul d0, d0, d3
    fcvtzu x5, d0
    add  w6, w5, #'0'
    strb w6, [x20], #1
    ucvtf d1, x5
    fsub d0, d0, d1
    fcmp d0, d2
    b.ls .fd_frac_done
    subs w4, w4, #1
    b.ne .fd_frac_loop

.fd_frac_done:
    strb wzr, [x20]
    sub  x20, x20, #1
.strip_loop:
    cmp  x20, x19
    b.le .fd_done
    ldrb w2, [x20]
    cmp  w2, #'0'
    b.ne .strip_check_dot
    strb wzr, [x20]
    sub  x20, x20, #1
    b    .strip_loop
.strip_check_dot:
    cmp  w2, #'.'
    b.ne .fd_done
    strb wzr, [x20]
    b    .fd_done

.fd_null_ret:
    strb wzr, [x20]
.fd_done:
    ldr  x21, [sp, #32]
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #48
    ret

.fd_nan:
    adrp x1, str_err_nan
    add  x1, x1, :lo12:str_err_nan
.fd_nan_cpy:
    ldrb w2, [x1], #1
    strb w2, [x20], #1
    cbnz w2, .fd_nan_cpy
    b    .fd_done

// ------------------------------------------------------------------------------
// int_to_str(x0=uint64, x1=dst) -> x0=ptr_to_nul
// ------------------------------------------------------------------------------
int_to_str:
    sub  sp, sp, #32
    cbnz x0, .its_nonzero
    mov  w2, #'0'
    strb w2, [x1]
    strb wzr, [x1, #1]
    add  x0, x1, #1
    add  sp, sp, #32
    ret

.its_nonzero:
    add  x2, sp, #30
    strb wzr, [x2, #1]
    mov  x3, #10
.its_loop:
    udiv x4, x0, x3
    msub x5, x4, x3, x0
    add  w5, w5, #'0'
    strb w5, [x2], #-1
    mov  x0, x4
    cbnz x0, .its_loop

    add  x2, x2, #1
.its_copy:
    ldrb w5, [x2], #1
    strb w5, [x1], #1
    cbnz w5, .its_copy
    sub  x0, x1, #1
    add  sp, sp, #32
    ret

// ==============================================================================
// Pure ARMv8 IEEE-754 Double Transcendental Math Routines
// ==============================================================================

// ------------------------------------------------------------------------------
// math_sin_cos_core(d0=x_rad) -> d0=sin(r), d1=cos(r), w0=quadrant (0..3)
// Range-reduces x modulo pi/2 using 3-part Cody-Waite and evaluates Taylor series.
// ------------------------------------------------------------------------------
math_sin_cos_core:
    adrp x9, fp_inv_pio2
    ldr  d1, [x9, :lo12:fp_inv_pio2]
    fmul d2, d0, d1
    frintn d2, d2                            // k = round(x * 2/pi)
    fcvtzs w0, d2                            // quadrant integer n

    adrp x9, fp_pio2_1
    ldr  d3, [x9, :lo12:fp_pio2_1]
    fmsub d0, d2, d3, d0                     // x - k * PIO2_1
    adrp x9, fp_pio2_2
    ldr  d3, [x9, :lo12:fp_pio2_2]
    fmsub d0, d2, d3, d0                     // - k * PIO2_2
    adrp x9, fp_pio2_3
    ldr  d3, [x9, :lo12:fp_pio2_3]
    fmsub d0, d2, d3, d0                     // d0 = r in [-pi/4, pi/4]

    fmul d4, d0, d0                          // z = r * r

    // Compute S(r) = r * (1 + z*(s1 + z*(s2 + ... + z*s8)))
    adrp x9, fp_s8; ldr d5, [x9, :lo12:fp_s8]
    adrp x9, fp_s7; ldr d6, [x9, :lo12:fp_s7]; fmadd d5, d5, d4, d6
    adrp x9, fp_s6; ldr d6, [x9, :lo12:fp_s6]; fmadd d5, d5, d4, d6
    adrp x9, fp_s5; ldr d6, [x9, :lo12:fp_s5]; fmadd d5, d5, d4, d6
    adrp x9, fp_s4; ldr d6, [x9, :lo12:fp_s4]; fmadd d5, d5, d4, d6
    adrp x9, fp_s3; ldr d6, [x9, :lo12:fp_s3]; fmadd d5, d5, d4, d6
    adrp x9, fp_s2; ldr d6, [x9, :lo12:fp_s2]; fmadd d5, d5, d4, d6
    adrp x9, fp_s1; ldr d6, [x9, :lo12:fp_s1]; fmadd d5, d5, d4, d6
    adrp x9, fp_one; ldr d6, [x9, :lo12:fp_one]
    fmadd d5, d5, d4, d6
    fmul d2, d0, d5                          // d2 = sin(r)

    // Compute C(r) = 1 + z*(c1 + z*(c2 + ... + z*c8))
    adrp x9, fp_c8; ldr d5, [x9, :lo12:fp_c8]
    adrp x9, fp_c7; ldr d7, [x9, :lo12:fp_c7]; fmadd d5, d5, d4, d7
    adrp x9, fp_c6; ldr d7, [x9, :lo12:fp_c6]; fmadd d5, d5, d4, d7
    adrp x9, fp_c5; ldr d7, [x9, :lo12:fp_c5]; fmadd d5, d5, d4, d7
    adrp x9, fp_c4; ldr d7, [x9, :lo12:fp_c4]; fmadd d5, d5, d4, d7
    adrp x9, fp_c3; ldr d7, [x9, :lo12:fp_c3]; fmadd d5, d5, d4, d7
    adrp x9, fp_c2; ldr d7, [x9, :lo12:fp_c2]; fmadd d5, d5, d4, d7
    adrp x9, fp_c1; ldr d7, [x9, :lo12:fp_c1]; fmadd d5, d5, d4, d7
    fmadd d1, d5, d4, d6                     // d1 = cos(r)
    fmov d0, d2                              // d0 = sin(r)
    and  w0, w0, #3
    ret

// math_sin(d0=x_rad) -> d0
math_sin:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    fmov x1, d0
    lsr  x2, x1, #52
    and  x2, x2, #0x7FF
    cmp  x2, #0x7FF
    b.eq .ms_nan
    bl   math_sin_cos_core
    cbz  w0, .ms_done                        // q=0: sin(r)
    cmp  w0, #1; b.eq .ms_q1                 // q=1: cos(r)
    cmp  w0, #2; b.eq .ms_q2                 // q=2: -sin(r)
    fneg d0, d1                              // q=3: -cos(r)
    b    .ms_done
.ms_q1:
    fmov d0, d1
    b    .ms_done
.ms_q2:
    fneg d0, d0
    b    .ms_done
.ms_nan:
    ldr  x1, =0x7FF8000000000000
    fmov d0, x1
.ms_done:
    ldp  x29, x30, [sp], #16
    ret

// math_cos(d0=x_rad) -> d0
math_cos:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    fmov x1, d0
    lsr  x2, x1, #52
    and  x2, x2, #0x7FF
    cmp  x2, #0x7FF
    b.eq .mc_nan
    bl   math_sin_cos_core
    cbz  w0, .mc_q0                          // q=0: cos(r)
    cmp  w0, #1; b.eq .mc_q1                 // q=1: -sin(r)
    cmp  w0, #2; b.eq .mc_q2                 // q=2: -cos(r)
    b    .mc_done                            // q=3: sin(r) in d0
.mc_q0:
    fmov d0, d1
    b    .mc_done
.mc_q1:
    fneg d0, d0
    b    .mc_done
.mc_q2:
    fneg d0, d1
    b    .mc_done
.mc_nan:
    ldr  x1, =0x7FF8000000000000
    fmov d0, x1
.mc_done:
    ldp  x29, x30, [sp], #16
    ret

// math_tan(d0=x_rad) -> d0
math_tan:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    fmov x1, d0
    lsr  x2, x1, #52
    and  x2, x2, #0x7FF
    cmp  x2, #0x7FF
    b.eq .mt_nan
    bl   math_sin_cos_core                   // d0=sin(r), d1=cos(r), w0=q
    tst  w0, #1
    b.ne .mt_odd
    // even quadrant (0 or 2): +sin(r)/cos(r)
    fcmp d1, #0.0
    b.eq .mt_nan
    fdiv d0, d0, d1
    ldp  x29, x30, [sp], #16
    ret
.mt_odd:
    // odd quadrant (1 or 3): -cos(r)/sin(r)
    fcmp d0, #0.0
    b.eq .mt_nan
    fdiv d0, d1, d0
    fneg d0, d0
    ldp  x29, x30, [sp], #16
    ret
.mt_nan:
    ldr  x1, =0x7FF8000000000000
    fmov d0, x1
    ldp  x29, x30, [sp], #16
    ret

// math_ln(d0=x) -> d0 = ln(x)
math_ln:
    fcmp d0, #0.0
    b.vs .mln_nan
    b.ls .mln_nan                            // x <= 0 -> NaN

    fmov x1, d0
    lsr  x2, x1, #52
    and  x2, x2, #0x7FF
    cmp  x2, #0x7FF
    b.eq .mln_inf

    mov  w3, #0                              // k_adjust
    cbnz x2, .mln_norm
    // Subnormal: multiply by 2^54 and adjust k by -54
    adrp x9, fp_two54
    ldr  d1, [x9, :lo12:fp_two54]
    fmul d0, d0, d1
    mov  w3, #-54
    fmov x1, d0
    lsr  x2, x1, #52
    and  x2, x2, #0x7FF

.mln_norm:
    sub  w2, w2, #1023
    add  w3, w3, w2                          // k = exponent

    // Rebuild mantissa m in [1.0, 2.0)
    ldr  x4, =0x000FFFFFFFFFFFFF
    and  x1, x1, x4
    ldr  x4, =0x3FF0000000000000
    orr  x1, x1, x4
    fmov d0, x1

    // If m >= sqrt(2), halve m and k += 1
    adrp x9, fp_sqrt2
    ldr  d1, [x9, :lo12:fp_sqrt2]
    fcmp d0, d1
    b.mi .mln_series
    adrp x9, fp_half
    ldr  d2, [x9, :lo12:fp_half]
    fmul d0, d0, d2
    add  w3, w3, #1

.mln_series:
    adrp x9, fp_one
    ldr  d1, [x9, :lo12:fp_one]
    fsub d2, d0, d1                          // m - 1
    fadd d3, d0, d1                          // m + 1
    fdiv d2, d2, d3                          // u = (m - 1) / (m + 1)
    fmul d4, d2, d2                          // s = u * u

    adrp x9, fp_l9; ldr d5, [x9, :lo12:fp_l9]
    adrp x9, fp_l8; ldr d6, [x9, :lo12:fp_l8]; fmadd d5, d5, d4, d6
    adrp x9, fp_l7; ldr d6, [x9, :lo12:fp_l7]; fmadd d5, d5, d4, d6
    adrp x9, fp_l6; ldr d6, [x9, :lo12:fp_l6]; fmadd d5, d5, d4, d6
    adrp x9, fp_l5; ldr d6, [x9, :lo12:fp_l5]; fmadd d5, d5, d4, d6
    adrp x9, fp_l4; ldr d6, [x9, :lo12:fp_l4]; fmadd d5, d5, d4, d6
    adrp x9, fp_l3; ldr d6, [x9, :lo12:fp_l3]; fmadd d5, d5, d4, d6
    adrp x9, fp_l2; ldr d6, [x9, :lo12:fp_l2]; fmadd d5, d5, d4, d6
    adrp x9, fp_l1; ldr d6, [x9, :lo12:fp_l1]; fmadd d5, d5, d4, d6
    fmadd d5, d5, d4, d1                     // 1 + s*(...)
    fadd d2, d2, d2                          // 2*u
    fmul d5, d2, d5                          // ln(m)

    scvtf d6, w3                             // d6 = (double)k
    adrp x9, fp_ln2_lo; ldr d7, [x9, :lo12:fp_ln2_lo]
    fmadd d5, d6, d7, d5
    adrp x9, fp_ln2_hi; ldr d7, [x9, :lo12:fp_ln2_hi]
    fmadd d0, d6, d7, d5
    ret

.mln_inf:
    ret
.mln_nan:
    ldr  x1, =0x7FF8000000000000
    fmov d0, x1
    ret

// math_log10(d0=x) -> d0
math_log10:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    bl   math_ln
    adrp x9, fp_log10e
    ldr  d1, [x9, :lo12:fp_log10e]
    fmul d0, d0, d1
    ldp  x29, x30, [sp], #16
    ret

// math_exp(d0=x) -> d0 = exp(x)
math_exp:
    fmov x1, d0
    lsr  x2, x1, #52
    and  x2, x2, #0x7FF
    cmp  x2, #0x7FF
    b.ne .mexp_chk_range
    // Inf or NaN
    fcmp d0, #0.0
    b.vs .mexp_ret                           // NaN
    b.gt .mexp_ret                           // +Inf
    adrp x9, fp_zero
    ldr  d0, [x9, :lo12:fp_zero]             // exp(-Inf) = 0
    ret

.mexp_chk_range:
    adrp x9, fp_exp_hi; ldr d1, [x9, :lo12:fp_exp_hi]
    fcmp d0, d1
    b.gt .mexp_inf
    adrp x9, fp_exp_lo; ldr d1, [x9, :lo12:fp_exp_lo]
    fcmp d0, d1
    b.mi .mexp_zero

    adrp x9, fp_log2e; ldr d1, [x9, :lo12:fp_log2e]
    fmul d2, d0, d1
    frintn d2, d2
    fcvtzs w0, d2                            // n

    adrp x9, fp_ln2_hi; ldr d3, [x9, :lo12:fp_ln2_hi]
    fmsub d0, d2, d3, d0
    adrp x9, fp_ln2_lo; ldr d3, [x9, :lo12:fp_ln2_lo]
    fmsub d0, d2, d3, d0                     // r in [-ln2/2, ln2/2]

    // Horner eval of exp(r) up to r^14 / 14!
    adrp x9, fp_e14; ldr d4, [x9, :lo12:fp_e14]
    adrp x9, fp_e13; ldr d5, [x9, :lo12:fp_e13]; fmadd d4, d4, d0, d5
    adrp x9, fp_e12; ldr d5, [x9, :lo12:fp_e12]; fmadd d4, d4, d0, d5
    adrp x9, fp_e11; ldr d5, [x9, :lo12:fp_e11]; fmadd d4, d4, d0, d5
    adrp x9, fp_e10; ldr d5, [x9, :lo12:fp_e10]; fmadd d4, d4, d0, d5
    adrp x9, fp_e9;  ldr d5, [x9, :lo12:fp_e9];  fmadd d4, d4, d0, d5
    adrp x9, fp_e8;  ldr d5, [x9, :lo12:fp_e8];  fmadd d4, d4, d0, d5
    adrp x9, fp_e7;  ldr d5, [x9, :lo12:fp_e7];  fmadd d4, d4, d0, d5
    adrp x9, fp_e6;  ldr d5, [x9, :lo12:fp_e6];  fmadd d4, d4, d0, d5
    adrp x9, fp_e5;  ldr d5, [x9, :lo12:fp_e5];  fmadd d4, d4, d0, d5
    adrp x9, fp_e4;  ldr d5, [x9, :lo12:fp_e4];  fmadd d4, d4, d0, d5
    adrp x9, fp_e3;  ldr d5, [x9, :lo12:fp_e3];  fmadd d4, d4, d0, d5
    adrp x9, fp_e2;  ldr d5, [x9, :lo12:fp_e2];  fmadd d4, d4, d0, d5
    adrp x9, fp_one; ldr d5, [x9, :lo12:fp_one]
    fmadd d4, d4, d0, d5                     // 1 + r*(1/2 + ...)
    fmadd d0, d4, d0, d5                     // 1 + r*(1 + r*(1/2 + ...))

    // Scale by 2^n (handle n < -1022 via split multiply)
    cmp  w0, #-1020
    b.ge .mexp_scale_one
    add  w0, w0, #512
    mov  x1, #(1023 - 512)
    lsl  x1, x1, #52
    fmov d1, x1
    fmul d0, d0, d1
.mexp_scale_one:
    add  w0, w0, #1023
    sxtw x1, w0
    lsl  x1, x1, #52
    fmov d1, x1
    fmul d0, d0, d1
.mexp_ret:
    ret
.mexp_inf:
    ldr  x1, =0x7FF0000000000000
    fmov d0, x1
    ret
.mexp_zero:
    adrp x9, fp_zero
    ldr  d0, [x9, :lo12:fp_zero]
    ret

// math_pow(d0=base, d1=exp) -> d0
math_pow:
    stp  x29, x30, [sp, #-32]!
    mov  x29, sp
    str  d8, [sp, #16]

    // exp == 0 -> 1.0
    fcmp d1, #0.0
    b.ne 1f
    adrp x9, fp_one
    ldr  d0, [x9, :lo12:fp_one]
    b    .mp_done
1:
    // base == 0 -> 0.0 (exp > 0) or +Inf (exp < 0)
    fcmp d0, #0.0
    b.ne 2f
    fcmp d1, #0.0
    b.gt .mp_zero
    ldr  x1, =0x7FF0000000000000
    fmov d0, x1
    b    .mp_done
.mp_zero:
    adrp x9, fp_zero
    ldr  d0, [x9, :lo12:fp_zero]
    b    .mp_done

2:
    // If exp is small exact integer (e.g. (-2)^3), use exact exponentiation
    frintz d2, d1
    fcmp d1, d2
    b.ne .mp_float
    fmov d8, d1
    fabs d3, d1
    adrp x9, fp_max_i64
    ldr  d4, [x9, :lo12:fp_max_i64]
    fcmp d3, d4
    b.ge .mp_float

    fcvtzs x0, d8                            // signed integer exponent
    cmp  x0, #0
    b.ge .mp_int_pos
    neg  x0, x0
    adrp x9, fp_one
    ldr  d2, [x9, :lo12:fp_one]
    fdiv d0, d2, d0
.mp_int_pos:
    adrp x9, fp_one
    ldr  d2, [x9, :lo12:fp_one]              // acc = 1.0
.mp_sq_loop:
    cbz  x0, .mp_sq_done
    tst  x0, #1
    b.eq 3f
    fmul d2, d2, d0
3:  lsr  x0, x0, #1
    cbz  x0, .mp_sq_done
    fmul d0, d0, d0
    b    .mp_sq_loop
.mp_sq_done:
    fmov d0, d2
    b    .mp_done

.mp_float:
    // Real exponent with base < 0 -> NaN
    fcmp d0, #0.0
    b.mi .mp_nan
    fmov d8, d1
    bl   math_ln
    fmul d0, d0, d8
    bl   math_exp
    b    .mp_done

.mp_nan:
    ldr  x1, =0x7FF8000000000000
    fmov d0, x1

.mp_done:
    ldr  d8, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

// ==============================================================================
// Scientific Unary Functions & History Helpers
// ==============================================================================
scifn_prep:
    adrp x1, hist_buf
    add  x1, x1, :lo12:hist_buf
.sp_p_cpy:
    ldrb w2, [x0], #1
    cbz  w2, .sp_d_start
    strb w2, [x1], #1
    b    .sp_p_cpy
.sp_d_start:
    adrp x0, disp_buf
    add  x0, x0, :lo12:disp_buf
.sp_d_cpy:
    ldrb w2, [x0], #1
    cbz  w2, .sp_end
    strb w2, [x1], #1
    b    .sp_d_cpy
.sp_end:
    mov  w2, #')'
    strb w2, [x1]
    mov  w2, #' '
    strb w2, [x1, #1]
    mov  w2, #'='
    strb w2, [x1, #2]
    strb wzr, [x1, #3]
    ret

scifn_append_res:
    adrp x0, hist_buf
    add  x0, x0, :lo12:hist_buf
    mov  x1, x0
.sar_find:
    ldrb w2, [x0]
    cbz  w2, .sar_app
    add  x0, x0, #1
    b    .sar_find
.sar_app:
    cmp  x0, x1
    b.eq .sar_cpy_start
    ldrb w2, [x0, #-1]
    cmp  w2, #' '
    b.eq .sar_cpy_start
    mov  w2, #' '
    strb w2, [x0], #1
.sar_cpy_start:
    adrp x1, disp_buf
    add  x1, x1, :lo12:disp_buf
.sar_cpy:
    ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, .sar_cpy
    ret

.macro SCIFN_FINISH
    adrp x0, disp_buf
    add  x0, x0, :lo12:disp_buf
    bl   format_double
    bl   scifn_append_res
    bl   commit_history
    mov  w0, #1
    adrp x1, clr_next
    str  w0, [x1, :lo12:clr_next]
    ldp  x29, x30, [sp], #16
    ret
.endm

.f_abs:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, str_fn_abs; add x0, x0, :lo12:str_fn_abs; bl scifn_prep
    adrp x0, disp_buf;   add x0, x0, :lo12:disp_buf;   bl parse_double
    fabs d0, d0
    SCIFN_FINISH

.f_10x:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, str_fn_10x; add x0, x0, :lo12:str_fn_10x; bl scifn_prep
    adrp x0, disp_buf;   add x0, x0, :lo12:disp_buf;   bl parse_double
    fmov d1, d0
    adrp x9, fp_ten; ldr d0, [x9, :lo12:fp_ten]
    bl   math_pow
    SCIFN_FINISH

.f_sin:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, str_fn_sin; add x0, x0, :lo12:str_fn_sin; bl scifn_prep
    adrp x0, disp_buf;   add x0, x0, :lo12:disp_buf;   bl parse_double
    adrp x9, fp_deg2rad; ldr d1, [x9, :lo12:fp_deg2rad]
    fmul d0, d0, d1
    bl   math_sin
    SCIFN_FINISH

.f_cos:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, str_fn_cos; add x0, x0, :lo12:str_fn_cos; bl scifn_prep
    adrp x0, disp_buf;   add x0, x0, :lo12:disp_buf;   bl parse_double
    adrp x9, fp_deg2rad; ldr d1, [x9, :lo12:fp_deg2rad]
    fmul d0, d0, d1
    bl   math_cos
    SCIFN_FINISH

.f_tan:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, str_fn_tan; add x0, x0, :lo12:str_fn_tan; bl scifn_prep
    adrp x0, disp_buf;   add x0, x0, :lo12:disp_buf;   bl parse_double
    adrp x9, fp_deg2rad; ldr d1, [x9, :lo12:fp_deg2rad]
    fmul d0, d0, d1
    bl   math_tan
    SCIFN_FINISH

.f_pi:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, hist_buf;   add x0, x0, :lo12:hist_buf
    adrp x1, str_fn_pi;  add x1, x1, :lo12:str_fn_pi
1:  ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, 1b
    adrp x9, fp_pi; ldr d0, [x9, :lo12:fp_pi]
    SCIFN_FINISH

.f_e:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, hist_buf;   add x0, x0, :lo12:hist_buf
    adrp x1, str_fn_e;   add x1, x1, :lo12:str_fn_e
1:  ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, 1b
    adrp x9, fp_e; ldr d0, [x9, :lo12:fp_e]
    SCIFN_FINISH

.f_sqrt:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, str_fn_sqrt; add x0, x0, :lo12:str_fn_sqrt; bl scifn_prep
    adrp x0, disp_buf;    add x0, x0, :lo12:disp_buf;    bl parse_double
    fcmp d0, #0.0
    b.mi .fsqrt_nan
    fsqrt d0, d0
    b    .fsqrt_ok
.fsqrt_nan:
    ldr  x1, =0x7FF8000000000000
    fmov d0, x1
.fsqrt_ok:
    SCIFN_FINISH

.f_sq:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, hist_buf; add x0, x0, :lo12:hist_buf
    adrp x1, disp_buf; add x1, x1, :lo12:disp_buf
1:  ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, 1b
    sub  x0, x0, #1
    mov  w2, #'^'; strb w2, [x0]
    mov  w2, #'2'; strb w2, [x0, #1]
    mov  w2, #' '; strb w2, [x0, #2]
    mov  w2, #'='; strb w2, [x0, #3]
    strb wzr, [x0, #4]

    adrp x0, disp_buf; add x0, x0, :lo12:disp_buf
    bl   parse_double
    fmul d0, d0, d0
    SCIFN_FINISH

.f_inv:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, str_fn_inv; add x0, x0, :lo12:str_fn_inv; bl scifn_prep
    adrp x0, disp_buf;   add x0, x0, :lo12:disp_buf;   bl parse_double
    fcmp d0, #0.0
    b.eq .finv_nan
    adrp x9, fp_one; ldr d1, [x9, :lo12:fp_one]
    fdiv d0, d1, d0
    b    .finv_ok
.finv_nan:
    ldr  x1, =0x7FF8000000000000
    fmov d0, x1
.finv_ok:
    SCIFN_FINISH

.f_ln:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, str_fn_ln; add x0, x0, :lo12:str_fn_ln; bl scifn_prep
    adrp x0, disp_buf;  add x0, x0, :lo12:disp_buf;  bl parse_double
    bl   math_ln
    SCIFN_FINISH

.f_log:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, str_fn_log; add x0, x0, :lo12:str_fn_log; bl scifn_prep
    adrp x0, disp_buf;   add x0, x0, :lo12:disp_buf;   bl parse_double
    bl   math_log10
    SCIFN_FINISH

.f_fact:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, hist_buf; add x0, x0, :lo12:hist_buf
    adrp x1, disp_buf; add x1, x1, :lo12:disp_buf
1:  ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, 1b
    sub  x0, x0, #1
    mov  w2, #'!'; strb w2, [x0]
    mov  w2, #' '; strb w2, [x0, #1]
    mov  w2, #'='; strb w2, [x0, #2]
    strb wzr, [x0, #3]

    bl   parse_int64
    cmp  x0, #0
    b.lt .ff_err
    cmp  x0, #20
    b.gt .ff_err
    mov  x1, #1
    mov  x2, #1
.ff_loop:
    cmp  x2, x0
    b.gt .ff_calc_done
    mul  x1, x1, x2
    add  x2, x2, #1
    b    .ff_loop
.ff_calc_done:
    mov  x0, x1
    adrp x1, disp_buf; add x1, x1, :lo12:disp_buf
    bl   int_to_str
    bl   scifn_append_res
    bl   commit_history
    mov  w0, #1
    adrp x1, clr_next; str w0, [x1, :lo12:clr_next]
    ldp  x29, x30, [sp], #16
    ret
.ff_err:
    adrp x0, disp_buf;    add x0, x0, :lo12:disp_buf
    adrp x1, str_err_nan; add x1, x1, :lo12:str_err_nan
1:  ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, 1b
    bl   scifn_append_res
    bl   commit_history
    mov  w0, #1
    adrp x1, clr_next; str w0, [x1, :lo12:clr_next]
    ldp  x29, x30, [sp], #16
    ret

// ==============================================================================
// Programmer Mode Engine (64-bit Integer & Multi-Base Readouts)
// ==============================================================================
prog_op_prep:
    adrp x1, hist_buf; add x1, x1, :lo12:hist_buf
    adrp x2, disp_buf; add x2, x2, :lo12:disp_buf
1:  ldrb w3, [x2], #1
    strb w3, [x1], #1
    cbnz w3, 1b
    sub  x1, x1, #1
2:  ldrb w3, [x0], #1
    strb w3, [x1], #1
    cbnz w3, 2b
    ret

apply_prog_bitwise:
    stp  x29, x30, [sp, #-32]!
    mov  x29, sp
    stp  x19, x20, [sp, #16]
    mov  w19, w0
    mov  x20, x1

    adrp x0, pending_op
    ldr  w0, [x0, :lo12:pending_op]
    cbz  w0, .apb_fresh

    adrp x0, clr_next
    ldr  w0, [x0, :lo12:clr_next]
    cbnz w0, .apb_sym

    bl   eval_prog_math_only
    adrp x1, acc_int
    str  x0, [x1, :lo12:acc_int]
    adrp x1, disp_buf
    add  x1, x1, :lo12:disp_buf
    bl   format_current_base
    bl   update_prog_readouts

.apb_sym:
    mov  x0, x20
    bl   prog_op_prep
    adrp x0, pending_op
    str  w19, [x0, :lo12:pending_op]
    mov  w1, #1
    adrp x0, clr_next
    str  w1, [x0, :lo12:clr_next]
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

.apb_fresh:
    bl   parse_int64
    adrp x1, acc_int
    str  x0, [x1, :lo12:acc_int]
    b    .apb_sym

.p_and: mov w0, #7;  adrp x1, str_sym_and; add x1, x1, :lo12:str_sym_and; b apply_prog_bitwise
.p_or:  mov w0, #8;  adrp x1, str_sym_or;  add x1, x1, :lo12:str_sym_or;  b apply_prog_bitwise
.p_xor: mov w0, #9;  adrp x1, str_sym_xor; add x1, x1, :lo12:str_sym_xor; b apply_prog_bitwise
.p_shl: mov w0, #10; adrp x1, str_sym_shl; add x1, x1, :lo12:str_sym_shl; b apply_prog_bitwise
.p_shr: mov w0, #11; adrp x1, str_sym_shr; add x1, x1, :lo12:str_sym_shr; b apply_prog_bitwise

.p_not:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    adrp x0, hist_buf; add x0, x0, :lo12:hist_buf
    mov  w2, #'~'
    strb w2, [x0], #1
    adrp x1, disp_buf; add x1, x1, :lo12:disp_buf
1:  ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, 1b
    sub  x0, x0, #1
    mov  w2, #' '; strb w2, [x0]
    mov  w2, #'='; strb w2, [x0, #1]
    strb wzr, [x0, #2]

    bl   parse_int64
    mvn  x0, x0
    adrp x1, disp_buf; add x1, x1, :lo12:disp_buf
    bl   format_current_base
    bl   update_prog_readouts
    bl   commit_history
    mov  w0, #1
    adrp x1, clr_next; str w0, [x1, :lo12:clr_next]
    ldp  x29, x30, [sp], #16
    ret

// eval_prog_math_only() -> x0
eval_prog_math_only:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp
    bl   parse_int64
    mov  x1, x0                              // rhs
    adrp x2, acc_int
    ldr  x0, [x2, :lo12:acc_int]             // lhs

    adrp x2, pending_op
    ldr  w2, [x2, :lo12:pending_op]
    cmp  w2, #1;  b.eq .po_add
    cmp  w2, #2;  b.eq .po_sub
    cmp  w2, #3;  b.eq .po_mul
    cmp  w2, #4;  b.eq .po_div
    cmp  w2, #7;  b.eq .po_and
    cmp  w2, #8;  b.eq .po_or
    cmp  w2, #9;  b.eq .po_xor
    cmp  w2, #10; b.eq .po_shl
    cmp  w2, #11; b.eq .po_shr
    ldp  x29, x30, [sp], #16
    ret
.po_add: add x0, x0, x1; ldp x29, x30, [sp], #16; ret
.po_sub: sub x0, x0, x1; ldp x29, x30, [sp], #16; ret
.po_mul: mul x0, x0, x1; ldp x29, x30, [sp], #16; ret
.po_div:
    cbz  x1, .po_div_zero
    sdiv x0, x0, x1
    ldp  x29, x30, [sp], #16
    ret
.po_div_zero:
    mov  x0, #0
    ldp  x29, x30, [sp], #16
    ret
.po_and: and x0, x0, x1; ldp x29, x30, [sp], #16; ret
.po_or:  orr x0, x0, x1; ldp x29, x30, [sp], #16; ret
.po_xor: eor x0, x0, x1; ldp x29, x30, [sp], #16; ret
.po_shl: lsl x0, x0, x1; ldp x29, x30, [sp], #16; ret
.po_shr: lsr x0, x0, x1; ldp x29, x30, [sp], #16; ret

eval_prog_op:
    stp  x29, x30, [sp, #-16]!
    mov  x29, sp

    adrp x0, hist_buf; add x0, x0, :lo12:hist_buf
1:  ldrb w1, [x0]
    cbz  w1, 2f
    add  x0, x0, #1
    b    1b
2:  adrp x1, disp_buf; add x1, x1, :lo12:disp_buf
3:  ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, 3b
    sub  x0, x0, #1
    mov  w2, #' '; strb w2, [x0]
    mov  w2, #'='; strb w2, [x0, #1]
    strb wzr, [x0, #2]

    bl   eval_prog_math_only
    adrp x1, acc_int
    str  x0, [x1, :lo12:acc_int]
    adrp x1, disp_buf; add x1, x1, :lo12:disp_buf
    bl   format_current_base
    bl   update_prog_readouts
    bl   scifn_append_res
    bl   commit_history
    adrp x0, pending_op; str wzr, [x0, :lo12:pending_op]
    mov  w1, #1
    adrp x0, clr_next;   str w1, [x0, :lo12:clr_next]
    ldp  x29, x30, [sp], #16
    ret

// ------------------------------------------------------------------------------
// format_current_base(x0=val, x1=dst)
// ------------------------------------------------------------------------------
format_current_base:
    adrp x9, curr_base
    ldr  w2, [x9, :lo12:curr_base]
    cbz  w2, format_hex_raw
    cmp  w2, #1; b.eq format_dec
    cmp  w2, #2; b.eq format_oct_raw
    cmp  w2, #3; b.eq format_bin_raw
    b    format_dec

format_hex_raw:
    mov  w2, #16
.fhr_l:
    subs w2, w2, #1
    b.mi .fhr_zero
    lsr  x3, x0, #60
    lsl  x0, x0, #4
    cbz  x3, .fhr_l
    b    .fhr_emit
.fhr_zero:
    mov  w3, #'0'
    strb w3, [x1]
    strb wzr, [x1, #1]
    ret
.fhr_emit:
    cmp  w3, #10
    b.lt .fhr_d
    add  w3, w3, #('A' - 10)
    b    .fhr_w
.fhr_d:
    add  w3, w3, #'0'
.fhr_w:
    strb w3, [x1], #1
    subs w2, w2, #1
    b.mi .fhr_end
    lsr  x3, x0, #60
    lsl  x0, x0, #4
    b    .fhr_emit
.fhr_end:
    strb wzr, [x1]
    ret

format_oct_raw:
    sub  sp, sp, #32
    cbnz x0, .for_nz
    mov  w2, #'0'
    strb w2, [x1]
    strb wzr, [x1, #1]
    add  sp, sp, #32
    ret
.for_nz:
    add  x2, sp, #30
    strb wzr, [x2, #1]
.for_loop:
    and  x3, x0, #7
    lsr  x0, x0, #3
    add  w3, w3, #'0'
    strb w3, [x2], #-1
    cbnz x0, .for_loop
    add  x2, x2, #1
.for_copy:
    ldrb w3, [x2], #1
    strb w3, [x1], #1
    cbnz w3, .for_copy
    add  sp, sp, #32
    ret

format_bin_raw:
    mov  w2, #63
.fbr_find:
    lsr  x3, x0, x2
    tst  x3, #1
    b.ne .fbr_emit
    subs w2, w2, #1
    b.ge .fbr_find
    mov  w3, #'0'
    strb w3, [x1]
    strb wzr, [x1, #1]
    ret
.fbr_emit:
    lsr  x3, x0, x2
    and  x3, x3, #1
    add  w3, w3, #'0'
    strb w3, [x1], #1
    subs w2, w2, #1
    b.ge .fbr_emit
    strb wzr, [x1]
    ret

// parse_int64() -> x0 (reads disp_buf using curr_base)
parse_int64:
    adrp x1, disp_buf
    add  x1, x1, :lo12:disp_buf
    mov  x0, #0
    adrp x9, curr_base
    ldr  w2, [x9, :lo12:curr_base]
    mov  w3, #0                              // is_negative

    ldrb w4, [x1]
    cmp  w4, #'-'
    b.ne .pi_loop
    mov  w3, #1
    add  x1, x1, #1

.pi_loop:
    ldrb w4, [x1], #1
    cbz  w4, .pi_done
    cbz  w2, .pi_hex
    cmp  w2, #2; b.eq .pi_oct
    cmp  w2, #3; b.eq .pi_bin

    // DEC
    cmp  w4, #'0'; b.lt .pi_done
    cmp  w4, #'9'; b.gt .pi_done
    sub  w4, w4, #'0'
    mov  x5, #10
    mul  x0, x0, x5
    add  x0, x0, x4
    b    .pi_loop

.pi_hex:
    cmp  w4, #'0'; b.lt .pi_done
    cmp  w4, #'9'; b.le .pih_dig
    cmp  w4, #'A'; b.lt .pi_done
    cmp  w4, #'F'; b.le .pih_upper
    cmp  w4, #'a'; b.lt .pi_done
    cmp  w4, #'f'; b.gt .pi_done
    sub  w4, w4, #('a' - 10)
    b    .pih_acc
.pih_dig:
    sub  w4, w4, #'0'
    b    .pih_acc
.pih_upper:
    sub  w4, w4, #('A' - 10)
.pih_acc:
    lsl  x0, x0, #4
    add  x0, x0, x4
    b    .pi_loop

.pi_oct:
    cmp  w4, #'0'; b.lt .pi_done
    cmp  w4, #'7'; b.gt .pi_done
    sub  w4, w4, #'0'
    lsl  x0, x0, #3
    add  x0, x0, x4
    b    .pi_loop

.pi_bin:
    cmp  w4, #'0'; b.lt .pi_done
    cmp  w4, #'1'; b.gt .pi_done
    sub  w4, w4, #'0'
    lsl  x0, x0, #1
    add  x0, x0, x4
    b    .pi_loop

.pi_done:
    cbz  w3, 1f
    neg  x0, x0
1:  ret

// ------------------------------------------------------------------------------
// update_prog_readouts()
// Updates hex_buf, dec_buf, oct_buf, bin_buf from disp_buf.
// ------------------------------------------------------------------------------
update_prog_readouts:
    stp  x29, x30, [sp, #-32]!
    mov  x29, sp
    str  x19, [sp, #16]

    bl   parse_int64
    mov  x19, x0

    mov  x0, x19; adrp x1, hex_buf; add x1, x1, :lo12:hex_buf; bl format_hex
    mov  x0, x19; adrp x1, dec_buf; add x1, x1, :lo12:dec_buf; bl format_dec
    mov  x0, x19; adrp x1, oct_buf; add x1, x1, :lo12:oct_buf; bl format_oct
    mov  x0, x19; adrp x1, bin_buf; add x1, x1, :lo12:bin_buf; bl format_bin

    ldr  x19, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

format_hex:
    mov  w2, #'0'; strb w2, [x1]
    mov  w2, #'x'; strb w2, [x1, #1]
    add  x1, x1, #2
    mov  w2, #7
.fh_l:
    lsl  w3, w2, #2
    lsr  x4, x0, x3
    and  w4, w4, #0xF
    cmp  w4, #10
    b.lt .fh_num
    add  w4, w4, #('A' - 10)
    b    .fh_st
.fh_num:
    add  w4, w4, #'0'
.fh_st:
    strb w4, [x1], #1
    subs w2, w2, #1
    b.ge .fh_l
    strb wzr, [x1]
    ret

format_dec:
    cmp  x0, #0
    b.ge int_to_str
    mov  w2, #'-'
    strb w2, [x1], #1
    neg  x0, x0
    b    int_to_str

format_oct:
    mov  w2, #'0'; strb w2, [x1]
    mov  w2, #'o'; strb w2, [x1, #1]
    add  x1, x1, #2
    cbnz x0, format_oct_raw
    mov  w2, #'0'; strb w2, [x1]
    strb wzr, [x1, #1]
    ret

format_bin:
    mov  w2, #31
.fb_l:
    lsr  x3, x0, x2
    and  w3, w3, #1
    add  w3, w3, #'0'
    strb w3, [x1], #1
    cbz  w2, .fb_next
    tst  w2, #7
    b.ne .fb_next
    mov  w3, #' '
    strb w3, [x1], #1
.fb_next:
    subs w2, w2, #1
    b.ge .fb_l
    strb wzr, [x1]
    ret

// ------------------------------------------------------------------------------
// build_live_preview()
// preview_buf = hist_buf + disp_buf + " = " + evaluated preview
// ------------------------------------------------------------------------------
build_live_preview:
    stp  x29, x30, [sp, #-32]!
    mov  x29, sp
    str  x19, [sp, #16]

    adrp x0, preview_buf; add x0, x0, :lo12:preview_buf
    adrp x1, hist_buf;    add x1, x1, :lo12:hist_buf
1:  ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, 1b
    sub  x0, x0, #1

    adrp x1, disp_buf;    add x1, x1, :lo12:disp_buf
2:  ldrb w2, [x1], #1
    strb w2, [x0], #1
    cbnz w2, 2b
    sub  x0, x0, #1

    mov  w2, #' '; strb w2, [x0]
    mov  w2, #'='; strb w2, [x0, #1]
    mov  w2, #' '; strb w2, [x0, #2]
    strb wzr, [x0, #3]
    add  x19, x0, #3                         // save dst for preview answer

    adrp x0, curr_mode
    ldr  w0, [x0, :lo12:curr_mode]
    cmp  w0, #2
    b.eq .blp_prog

    adrp x0, disp_buf; add x0, x0, :lo12:disp_buf
    bl   parse_double
    fmov d1, d0
    adrp x0, acc_val
    ldr  d0, [x0, :lo12:acc_val]

    adrp x2, pending_op
    ldr  w2, [x2, :lo12:pending_op]
    cmp  w2, #1; b.eq .blp_add
    cmp  w2, #2; b.eq .blp_sub
    cmp  w2, #3; b.eq .blp_mul
    cmp  w2, #4; b.eq .blp_div
    cmp  w2, #5; b.eq .blp_pow
    b    .blp_done

.blp_add: fadd d0, d0, d1; b .blp_fmt
.blp_sub: fsub d0, d0, d1; b .blp_fmt
.blp_mul: fmul d0, d0, d1; b .blp_fmt
.blp_div:
    fcmp d1, #0.0
    b.eq .blp_done
    fdiv d0, d0, d1
    b    .blp_fmt
.blp_pow:
    bl   math_pow
.blp_fmt:
    mov  x0, x19
    bl   format_double
    b    .blp_done

.blp_prog:
    bl   eval_prog_math_only
    mov  x1, x19
    bl   format_current_base

.blp_done:
    ldr  x19, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret
