@ SPDX-License-Identifier: MIT OR Apache-2.0
@ NEON routines of the mem.* video kernels (docs/ffi.md, "Video kernels"), the
@ source of the words in video_kernels.tg. Bit for bit the SSE2 routines of
@ native/x64. Tigr ARMv7 calls: every argument is 64 bits, the first two in
@ r0:r1 and r2:r3, the rest at [sp + 8 * (k - 2)]; the result is in r0:r1.
@ An address is valid when its high word is 0 and its low word is not.
@ Assemble: clang --target=armv7a-linux-androideabi21 -marm -mfpu=neon -c

        .syntax unified
        .arm
        .fpu    neon
        .text

@ lo <- low word of argument k (k >= 2) with `up` bytes pushed since entry
        .macro arg reg, k, up
        ldr     \reg, [sp, #(\up + 8 * (\k - 2))]
        .endm

        .macro need_zero reg, to
        cmp     \reg, #0
        bne     \to
        .endm

        .macro need_nonzero reg, to
        cmp     \reg, #0
        beq     \to
        .endm

@ address held in a register pair
        .macro address_reg lo, hi, to
        need_zero \hi, \to
        need_nonzero \lo, \to
        .endm

@ address argument k: lo gets the low word
        .macro address_arg lo, k, up, to
        ldr     r12, [sp, #(\up + 8 * (\k - 2) + 4)]
        need_zero r12, \to
        arg     \lo, \k, \up
        need_nonzero \lo, \to
        .endm

@ non-negative multiple of step below 2**31, in lo (high word in hi)
        .macro size_reg lo, hi, step, to
        need_zero \hi, \to
        tst     \lo, #0x80000000
        bne     \to
        .if \step > 1
        tst     \lo, #(\step - 1)
        bne     \to
        .endif
        .endm

        .macro size_arg lo, k, up, step, to
        arg     \lo, \k, \up
        ldr     r12, [sp, #(\up + 8 * (\k - 2) + 4)]
        size_reg \lo, r12, \step, \to
        .endm

        .macro leave pops
        .if \pops
        pop     {r4-r11}
        .endif
        bx      lr
        .endm

        .macro result_zero
        mov     r0, #0
        mov     r1, #0
        .endm

        .macro result_bad
        mvn     r0, #0
        mvn     r1, #0
        .endm

        .macro status to
        result_zero
        pop     {r4-r11}
        bx      lr
\to:
        result_bad
        pop     {r4-r11}
        bx      lr
        .endm

@ ---- sad_u8_rect(a, astride, b, bstride, width 4|8|16, height)
        .globl  sad
sad:
        push    {r4-r11}
        address_reg r0, r1, .Lsad_bad
        address_arg r4, 2, 32, .Lsad_bad
        size_arg r7, 5, 32, 1, .Lsad_bad
        mov     r8, #0
        mov     r9, #0
        cmp     r7, #0
        beq     .Lsad_done
        arg     r5, 3, 32
        arg     r6, 4, 32
        ldr     r12, [sp, #52]
        need_zero r12, .Lsad_bad
        cmp     r6, #16
        beq     .Lsad_16
        cmp     r6, #8
        beq     .Lsad_8
        cmp     r6, #4
        beq     .Lsad_4
        b       .Lsad_bad
        .macro sad_total
        vpaddl.u16 d4, d4
        vpaddl.u32 d4, d4
        vmov    r10, r11, d4
        adds    r8, r8, r10
        adc     r9, r9, #0
        add     r0, r0, r2
        add     r4, r4, r5
        subs    r7, r7, #1
        .endm
.Lsad_16:
        vld1.8  {q0}, [r0]
        vld1.8  {q1}, [r4]
        vabdl.u8 q2, d0, d2
        vabal.u8 q2, d1, d3
        vadd.i16 d4, d4, d5
        sad_total
        bne     .Lsad_16
        b       .Lsad_done
.Lsad_8:
        vld1.8  {d0}, [r0]
        vld1.8  {d2}, [r4]
        vabdl.u8 q2, d0, d2
        vadd.i16 d4, d4, d5
        sad_total
        bne     .Lsad_8
        b       .Lsad_done
.Lsad_4:
        vmov.i32 d0, #0
        vmov.i32 d2, #0
        vld1.32 {d0[0]}, [r0]
        vld1.32 {d2[0]}, [r4]
        vabdl.u8 q2, d0, d2
        vadd.i16 d4, d4, d5
        sad_total
        bne     .Lsad_4
.Lsad_done:
        mov     r0, r8
        mov     r1, r9
        leave   1
.Lsad_bad:
        result_bad
        leave   1

@ ---- 4x4 helpers on d0..d3, four i16 lanes each
        .macro butterfly double
        vadd.i16 d4, d0, d3             @ s0
        vsub.i16 d5, d0, d3             @ s3
        vadd.i16 d6, d1, d2             @ s1
        vsub.i16 d7, d1, d2             @ s2
        vadd.i16 d0, d4, d6
        vsub.i16 d2, d4, d6
        vadd.i16 d1, d5, d7
        vsub.i16 d3, d5, d7
        .if \double
        vadd.i16 d1, d1, d5
        vsub.i16 d3, d3, d7
        .endif
        .endm

        .macro transpose4
        vtrn.16 d0, d1
        vtrn.16 d2, d3
        vtrn.32 d0, d2
        vtrn.32 d1, d3
        .endm

        .macro diff_row out, pa, sa, pb, sb
        vld1.32 {d16[0]}, [\pa], \sa
        vld1.32 {d17[0]}, [\pb], \sb
        vsubl.u8 q9, d16, d17
        vmov    \out, d18
        .endm

@ ---- satd4x4_u8_rect(a, astride, b, bstride, width, height)
        .globl  satd
satd:
        push    {r4-r11}
        address_reg r0, r1, .Lsatd_bad
        address_arg r4, 2, 32, .Lsatd_bad
        size_arg r6, 4, 32, 4, .Lsatd_bad
        size_arg r7, 5, 32, 4, .Lsatd_bad
        arg     r5, 3, 32
        mov     r8, #0
        mov     r9, #0
        cmp     r6, #0
        beq     .Lsatd_done
        cmp     r7, #0
        beq     .Lsatd_done
.Lsatd_rows:
        mov     r3, #0                  @ column
.Lsatd_blocks:
        add     r10, r0, r3
        add     r11, r4, r3
        diff_row d0, r10, r2, r11, r5
        diff_row d1, r10, r2, r11, r5
        diff_row d2, r10, r2, r11, r5
        diff_row d3, r10, r2, r11, r5
        butterfly 0
        transpose4
        butterfly 0
        vabs.s16 q0, q0
        vabs.s16 q1, q1
        vadd.i16 q0, q0, q1
        vadd.i16 d0, d0, d1
        vpaddl.u16 d0, d0
        vpaddl.u32 d0, d0
        vmov.32 r12, d0[0]
        add     r12, r12, #1
        adds    r8, r8, r12, lsr #1
        adc     r9, r9, #0
        add     r3, r3, #4
        cmp     r3, r6
        blo     .Lsatd_blocks
        add     r0, r0, r2, lsl #2
        add     r4, r4, r5, lsl #2
        subs    r7, r7, #4
        bne     .Lsatd_rows
.Lsatd_done:
        mov     r0, r8
        mov     r1, r9
        leave   1
.Lsatd_bad:
        result_bad
        leave   1

@ ---- sixtap_h/v_u8_rect(dst, dstride, src, sstride, width, height)
        .macro filter6
        vaddl.u8 q8, d0, d5
        vaddl.u8 q9, d2, d3
        vaddl.u8 q10, d1, d4
        vmla.i16 q8, q9, q14
        vmls.i16 q8, q10, q15
        vqrshrun.s16 d16, q8, #5
        .endm

        .macro sixtap name, vertical
        .globl  \name
\name:
        push    {r4-r11}
        address_reg r0, r1, .L\name\()_bad
        address_arg r4, 2, 32, .L\name\()_bad
        size_arg r6, 4, 32, 4, .L\name\()_bad
        size_arg r7, 5, 32, 1, .L\name\()_bad
        arg     r5, 3, 32
        cmp     r7, #0
        beq     .L\name\()_done
        .if \vertical
        mov     r8, r5
        .else
        mov     r8, #1
        .endif
        vmov.i16 q14, #20
        vmov.i16 q15, #5
.L\name\()_rows:
        mov     r9, #0
.L\name\()_eights:
        sub     r11, r6, r9
        cmp     r11, #8
        blt     .L\name\()_four
        add     r10, r4, r9
        sub     r10, r10, r8, lsl #1
        vld1.8  {d0}, [r10], r8
        vld1.8  {d1}, [r10], r8
        vld1.8  {d2}, [r10], r8
        vld1.8  {d3}, [r10], r8
        vld1.8  {d4}, [r10], r8
        vld1.8  {d5}, [r10]
        filter6
        add     r10, r0, r9
        vst1.8  {d16}, [r10]
        add     r9, r9, #8
        b       .L\name\()_eights
.L\name\()_four:
        cmp     r11, #0
        beq     .L\name\()_next
        add     r10, r4, r9
        sub     r10, r10, r8, lsl #1
        vld1.32 {d0[0]}, [r10], r8
        vld1.32 {d1[0]}, [r10], r8
        vld1.32 {d2[0]}, [r10], r8
        vld1.32 {d3[0]}, [r10], r8
        vld1.32 {d4[0]}, [r10], r8
        vld1.32 {d5[0]}, [r10]
        filter6
        add     r10, r0, r9
        vst1.32 {d16[0]}, [r10]
.L\name\()_next:
        add     r0, r0, r2
        add     r4, r4, r5
        subs    r7, r7, #1
        bne     .L\name\()_rows
.L\name\()_done:
        status  .L\name\()_bad
        .endm

        sixtap  sixtap_h, 0
        sixtap  sixtap_v, 1

@ ---- avg_u8_span(dst, a, b, n)
        .globl  avg
avg:
        push    {r4-r11}
        arg     r6, 3, 32
        ldr     r7, [sp, #44]
        orrs    r12, r6, r7
        beq     .Lavg_done
        need_zero r7, .Lavg_bad
        address_reg r0, r1, .Lavg_bad
        address_reg r2, r3, .Lavg_bad
        address_arg r4, 2, 32, .Lavg_bad
.Lavg_blocks:
        cmp     r6, #16
        blo     .Lavg_tail
        vld1.8  {q0}, [r2]!
        vld1.8  {q1}, [r4]!
        vrhadd.u8 q0, q0, q1
        vst1.8  {q0}, [r0]!
        sub     r6, r6, #16
        b       .Lavg_blocks
.Lavg_tail:
        cmp     r6, #0
        beq     .Lavg_done
        ldrb    r8, [r2], #1
        ldrb    r9, [r4], #1
        add     r8, r8, r9
        add     r8, r8, #1
        lsr     r8, r8, #1
        strb    r8, [r0], #1
        sub     r6, r6, #1
        b       .Lavg_tail
.Lavg_done:
        status  .Lavg_bad

@ ---- blend_u8_span(dst, src, alpha, n)
        .globl  blend
blend:
        push    {r4-r11}
        arg     r6, 3, 32
        ldr     r7, [sp, #44]
        orrs    r12, r6, r7
        beq     .Lblend_done
        need_zero r7, .Lblend_bad
        address_reg r0, r1, .Lblend_bad
        address_reg r2, r3, .Lblend_bad
        address_arg r4, 2, 32, .Lblend_bad
        vmov.i16 q10, #128
.Lblend_blocks:
        cmp     r6, #8
        blo     .Lblend_tail
        vld1.8  {d0}, [r4]!
        vld1.8  {d1}, [r2]!
        vld1.8  {d2}, [r0]
        vmvn    d3, d0
        vmull.u8 q8, d1, d0
        vmlal.u8 q8, d2, d3
        vadd.i16 q8, q8, q10
        vshr.u16 q9, q8, #8
        vadd.i16 q8, q8, q9
        vshrn.i16 d0, q8, #8
        vst1.8  {d0}, [r0]!
        sub     r6, r6, #8
        b       .Lblend_blocks
.Lblend_tail:
        cmp     r6, #0
        beq     .Lblend_done
        ldrb    r8, [r4], #1
        ldrb    r9, [r2], #1
        mul     r10, r9, r8
        rsb     r11, r8, #255
        ldrb    r9, [r0]
        mla     r8, r9, r11, r10
        add     r8, r8, #128
        add     r8, r8, r8, lsr #8
        lsr     r8, r8, #8
        strb    r8, [r0], #1
        sub     r6, r6, #1
        b       .Lblend_tail
.Lblend_done:
        status  .Lblend_bad

@ ---- dct4x4_u8(coef, a, astride, b, bstride)
        .globl  dct
dct:
        push    {r4-r11}
        address_reg r0, r1, .Ldct_bad
        address_reg r2, r3, .Ldct_bad
        address_arg r5, 3, 32, .Ldct_bad
        arg     r4, 2, 32
        arg     r6, 4, 32
        diff_row d0, r2, r4, r5, r6
        diff_row d1, r2, r4, r5, r6
        diff_row d2, r2, r4, r5, r6
        diff_row d3, r2, r4, r5, r6
        butterfly 1
        transpose4
        butterfly 1
        transpose4
        vst1.16 {d0, d1, d2, d3}, [r0]
        status  .Ldct_bad

@ ---- idct4x4_add_u8(dst, dstride, coef)
        .macro inverse
        vadd.i16 d4, d0, d2             @ e0
        vsub.i16 d5, d0, d2             @ e1
        vshr.s16 d6, d1, #1
        vsub.i16 d6, d6, d3             @ e2
        vshr.s16 d7, d3, #1
        vadd.i16 d7, d1, d7             @ e3
        vadd.i16 d0, d4, d7
        vadd.i16 d1, d5, d6
        vsub.i16 d2, d5, d6
        vsub.i16 d3, d4, d7
        .endm

        .macro add_row res
        vld1.32 {d16[0]}, [r0]
        vmovl.u8 q8, d16
        vadd.i16 d16, d16, \res
        vqmovun.s16 d18, q8
        vst1.32 {d18[0]}, [r0], r2
        .endm

        .globl  idct
idct:
        push    {r4-r11}
        address_reg r0, r1, .Lidct_bad
        address_arg r4, 2, 32, .Lidct_bad
        vld1.16 {d0, d1, d2, d3}, [r4]
        transpose4
        inverse
        transpose4
        inverse
        vmov.i16 q8, #32
        vadd.i16 q0, q0, q8
        vadd.i16 q1, q1, q8
        vshr.s16 q0, q0, #6
        vshr.s16 q1, q1, #6
        add_row d0
        add_row d1
        add_row d2
        add_row d3
        status  .Lidct_bad

@ ---- quant_i16_span(coef, n multiple of 16, mf, bias, shift)
        .globl  quant
quant:
        push    {r4-r11}
        address_reg r0, r1, .Lquant_bad
        address_arg r4, 2, 32, .Lquant_bad
        size_reg r2, r3, 16, .Lquant_bad
        size_arg r5, 3, 32, 1, .Lquant_bad
        arg     r6, 4, 32
        ldr     r12, [sp, #52]
        need_zero r12, .Lquant_bad
        cmp     r6, #31
        bhi     .Lquant_bad
        mov     r7, #0                  @ byte offset into mf
        vmov.i8 q12, #0                 @ non-zero lanes seen
        vdup.32 q14, r5
        rsb     r6, r6, #0
        vdup.32 q15, r6
        cmp     r2, #0
        beq     .Lquant_done
.Lquant_blocks:
        vld1.16 {q0}, [r0]
        vshr.s16 q1, q0, #15
        veor    q2, q0, q1
        vsub.i16 q2, q2, q1
        add     r8, r4, r7
        vld1.16 {q3}, [r8]
        vmull.u16 q8, d4, d6
        vmull.u16 q9, d5, d7
        vadd.i32 q8, q8, q14
        vadd.i32 q9, q9, q14
        vshl.u32 q8, q8, q15
        vshl.u32 q9, q9, q15
        vqmovn.s32 d20, q8
        vqmovn.s32 d21, q9
        veor    q10, q10, q1
        vsub.i16 q10, q10, q1
        vst1.16 {q10}, [r0]!
        vorr    q12, q12, q10
        sub     r2, r2, #8
        and     r7, r2, #8
        lsl     r7, r7, #1
        cmp     r2, #0
        bne     .Lquant_blocks
.Lquant_done:
        vorr    d24, d24, d25
        vmov    r8, r9, d24
        orrs    r8, r8, r9
        mov     r0, #0
        movne   r0, #1
        mov     r1, #0
        leave   1
.Lquant_bad:
        result_bad
        leave   1

@ ---- sixtap_hv_u8_rect(dst, dstride, src, sstride, width 4..64 by 4, height)
@ r4 = src, r5 = sstride, r8 = column: the unrounded vertical 6-tap of eight
@ columns as i16 at sp + 2 * r8.
        .macro vertical8
        add     r10, r4, r8
        sub     r10, r10, #2
        sub     r10, r10, r5, lsl #1
        vld1.8  {d0}, [r10], r5
        vld1.8  {d1}, [r10], r5
        vld1.8  {d2}, [r10], r5
        vld1.8  {d3}, [r10], r5
        vld1.8  {d4}, [r10], r5
        vld1.8  {d5}, [r10]
        vaddl.u8 q8, d0, d5
        vaddl.u8 q9, d2, d3
        vaddl.u8 q10, d1, d4
        vmla.i16 q8, q9, q12
        vmls.i16 q8, q10, q13
        add     r10, sp, r8, lsl #1
        vst1.16 {q8}, [r10]
        .endm

        .macro taps_load r0d, r1d, r2d, r3d, r4d, r5d
        add     r10, sp, r9, lsl #1
        vld1.16 {\r0d}, [r10]
        add     r10, r10, #2
        vld1.16 {\r1d}, [r10]
        add     r10, r10, #2
        vld1.16 {\r2d}, [r10]
        add     r10, r10, #2
        vld1.16 {\r3d}, [r10]
        add     r10, r10, #2
        vld1.16 {\r4d}, [r10]
        add     r10, r10, #2
        vld1.16 {\r5d}, [r10]
        .endm

        .globl  sixtap_hv
sixtap_hv:
        push    {r4-r11}
        address_reg r0, r1, .Lhv_bad
        address_arg r4, 2, 32, .Lhv_bad
        size_arg r6, 4, 32, 4, .Lhv_bad
        size_arg r7, 5, 32, 1, .Lhv_bad
        cmp     r6, #64
        bgt     .Lhv_bad
        arg     r5, 3, 32
        cmp     r6, #0
        beq     .Lhv_done
        cmp     r7, #0
        beq     .Lhv_done
        sub     sp, sp, #160
        vmov.i16 q12, #20
        vmov.i16 q13, #5
        vmov.i32 q14, #20
        vmov.i32 q15, #5
        sub     r11, r6, #3             @ last group of w + 5 columns
.Lhv_rows:
        mov     r8, #0
.Lhv_columns:
        cmp     r8, r11
        bge     .Lhv_last
        vertical8
        add     r8, r8, #8
        b       .Lhv_columns
.Lhv_last:
        mov     r8, r11
        vertical8
        mov     r9, #0
.Lhv_eights:
        sub     r12, r6, r9
        cmp     r12, #8
        blt     .Lhv_four
        add     r10, sp, r9, lsl #1
        vld1.16 {q0}, [r10]
        add     r10, r10, #2
        vld1.16 {q1}, [r10]
        add     r10, r10, #2
        vld1.16 {q2}, [r10]
        add     r10, r10, #2
        vld1.16 {d16, d17}, [r10]       @ t3
        add     r10, r10, #2
        vld1.16 {d18, d19}, [r10]       @ t4
        add     r10, r10, #2
        vld1.16 {d22, d23}, [r10]       @ t5
        @ low lanes: t0 d0, t1 d2, t2 d4, t3 d16, t4 d18, t5 d22
        vaddl.s16 q10, d0, d22
        vaddl.s16 q3, d4, d16
        vmla.i32 q10, q3, q14
        vaddl.s16 q3, d2, d18
        vmls.i32 q10, q3, q15
        vqrshrun.s32 d0, q10, #10
        vaddl.s16 q10, d1, d23
        vaddl.s16 q3, d5, d17
        vmla.i32 q10, q3, q14
        vaddl.s16 q3, d3, d19
        vmls.i32 q10, q3, q15
        vqrshrun.s32 d1, q10, #10
        vqmovn.u16 d0, q0
        add     r10, r0, r9
        vst1.8  {d0}, [r10]
        add     r9, r9, #8
        b       .Lhv_eights
.Lhv_four:
        cmp     r12, #0
        beq     .Lhv_next
        taps_load d0, d2, d4, d16, d18, d22
        vaddl.s16 q10, d0, d22
        vaddl.s16 q3, d4, d16
        vmla.i32 q10, q3, q14
        vaddl.s16 q3, d2, d18
        vmls.i32 q10, q3, q15
        vqrshrun.s32 d0, q10, #10
        vqmovn.u16 d0, q0
        add     r10, r0, r9
        vst1.32 {d0[0]}, [r10]
.Lhv_next:
        add     r0, r0, r2
        add     r4, r4, r5
        subs    r7, r7, #1
        bne     .Lhv_rows
        add     sp, sp, #160
.Lhv_done:
        status  .Lhv_bad

@ ---- chroma_mc_u8_rect(dst, dstride, src, sstride, width, height, dx, dy)
@ r4 = src, r5 = sstride, r8 = x step, r9 = y step, r10 = column
        .macro chroma_pixels size, r0d, r1d, r2d, r3d
        add     r11, r4, r10
        chroma_load \size, \r0d, r11
        add     r12, r11, r8
        chroma_load \size, \r1d, r12
        add     r12, r11, r9
        chroma_load \size, \r2d, r12
        add     r12, r12, r8
        chroma_load \size, \r3d, r12
        vmull.u8 q8, d0, d28
        vmlal.u8 q8, d1, d29
        vmlal.u8 q8, d2, d30
        vmlal.u8 q8, d3, d31
        vrshrn.i16 d16, q8, #6
        add     r12, r0, r10
        .if \size == 8
        vst1.8  {d16}, [r12]
        .elseif \size == 4
        vst1.32 {d16[0]}, [r12]
        .else
        vst1.16 {d16[0]}, [r12]
        .endif
        .endm

        .macro chroma_load size, reg, at
        .if \size == 8
        vld1.8  {\reg}, [\at]
        .elseif \size == 4
        vld1.32 {\reg[0]}, [\at]
        .else
        vld1.16 {\reg[0]}, [\at]
        .endif
        .endm

        .globl  chroma_mc
chroma_mc:
        push    {r4-r11}
        address_reg r0, r1, .Lchroma_bad
        address_arg r4, 2, 32, .Lchroma_bad
        size_arg r6, 4, 32, 2, .Lchroma_bad
        size_arg r7, 5, 32, 1, .Lchroma_bad
        arg     r8, 6, 32               @ dx
        ldr     r12, [sp, #68]
        need_zero r12, .Lchroma_bad
        cmp     r8, #7
        bhi     .Lchroma_bad
        arg     r9, 7, 32               @ dy
        ldr     r12, [sp, #76]
        need_zero r12, .Lchroma_bad
        cmp     r9, #7
        bhi     .Lchroma_bad
        arg     r5, 3, 32
        cmp     r7, #0
        beq     .Lchroma_done
        rsb     r10, r8, #8             @ 8 - dx
        rsb     r11, r9, #8             @ 8 - dy
        mul     r12, r10, r11
        vdup.8  d28, r12                @ A
        mul     r12, r8, r11
        vdup.8  d29, r12                @ B
        mul     r12, r10, r9
        vdup.8  d30, r12                @ C
        mul     r12, r8, r9
        vdup.8  d31, r12                @ D
        cmp     r8, #0
        movne   r8, #1                  @ x step
        cmp     r9, #0
        movne   r9, r5                  @ y step
.Lchroma_rows:
        mov     r10, #0
.Lchroma_8:
        sub     r12, r6, r10
        cmp     r12, #8
        blt     .Lchroma_4
        chroma_pixels 8, d0, d1, d2, d3
        add     r10, r10, #8
        b       .Lchroma_8
.Lchroma_4:
        cmp     r12, #4
        blt     .Lchroma_2
        chroma_pixels 4, d0, d1, d2, d3
        add     r10, r10, #4
.Lchroma_2:
        sub     r12, r6, r10
        cmp     r12, #2
        blt     .Lchroma_next
        chroma_pixels 2, d0, d1, d2, d3
.Lchroma_next:
        add     r0, r0, r2
        add     r4, r4, r5
        subs    r7, r7, #1
        bne     .Lchroma_rows
.Lchroma_done:
        status  .Lchroma_bad

@ ---- deblock_{luma,chroma}_{h,v}(q0, stride, alpha, beta, tc)
@ q0..q7 = p2 p1 p0 q0 q1 q2 p3 q3 (i16), q8 alpha (then the small-step mask),
@ q9 beta, q10 edge mask, q11 ap, q12 aq, q13 scratch, q14 tc0, q15 scratch;
@ in the normal filter q6 is tc.
@ r8 = the q0 row of the eight columns, r9 = the step across the edge.

        .macro near res, x, y, limit
        vabd.s16 q15, \x, \y
        vcgt.s16 \res, \limit, q15
        .endm

        .macro edge_masks
        near    q10, q2, q3, q8
        near    q13, q1, q2, q9
        vand    q10, q10, q13
        near    q13, q4, q3, q9
        vand    q10, q10, q13
        .endm

@ r12 = r8 + k * r9
        .macro row k
        .if \k == -4
        sub     r12, r8, r9, lsl #2
        .elseif \k == -3
        sub     r12, r8, r9, lsl #1
        sub     r12, r12, r9
        .elseif \k == -2
        sub     r12, r8, r9, lsl #1
        .elseif \k == -1
        sub     r12, r8, r9
        .elseif \k == 0
        mov     r12, r8
        .elseif \k == 1
        add     r12, r8, r9
        .elseif \k == 2
        add     r12, r8, r9, lsl #1
        .else
        add     r12, r8, r9, lsl #1
        add     r12, r12, r9
        .endif
        .endm

        .macro get reg, k
        row     \k
        vld1.8  {d30}, [r12]
        vmovl.u8 \reg, d30
        .endm

        .macro put reg, k
        vqmovun.s16 d30, \reg
        row     \k
        vst1.8  {d30}, [r12]
        .endm

        .macro clamp x, bound
        vmin.s16 \x, \x, \bound
        vneg.s16 q15, \bound
        vmax.s16 \x, \x, q15
        .endm

        .macro normal_side p2, p1, ap, k
        vrhadd.u16 q13, q2, q3
        vadd.i16 q13, q13, \p2
        vsub.i16 q13, q13, \p1
        vsub.i16 q13, q13, \p1
        vshr.s16 q13, q13, #1
        clamp   q13, q14
        vand    q13, q13, \ap
        vadd.i16 q13, q13, \p1
        put     q13, \k
        .endm

        .macro filter_normal chroma
        edge_masks
        vmov.i16 q13, #255
        vceq.i16 q13, q14, q13
        vbic    q10, q10, q13           @ mask & ~skip
        .if \chroma
        vmov.i16 q6, #1
        vadd.i16 q6, q6, q14            @ tc0 + 1
        .else
        near    q11, q0, q2, q9
        vand    q11, q11, q10
        near    q12, q5, q3, q9
        vand    q12, q12, q10
        vsub.i16 q6, q14, q11
        vsub.i16 q6, q6, q12            @ tc0 + ap + aq
        normal_side q0, q1, q11, -2
        normal_side q5, q4, q12, 1
        .endif
        vsub.i16 q13, q3, q2
        vshl.i16 q13, q13, #2
        vadd.i16 q13, q13, q1
        vsub.i16 q13, q13, q4
        vmov.i16 q15, #4
        vadd.i16 q13, q13, q15
        vshr.s16 q13, q13, #3
        clamp   q13, q6
        vand    q13, q13, q10
        vadd.i16 q2, q2, q13
        vsub.i16 q3, q3, q13
        put     q2, -1
        put     q3, 0
        .endm

        .macro strong_side p0, p1, p2, p3, qa, qb, ap, k0, k1, k2
        @ p0': (p2 + 2 p1 + 2 p0 + 2 q0 + q1 + 4) >> 3 or (2 p1 + p0 + q1 + 2) >> 2
        vadd.i16 q13, \p1, \p0
        vadd.i16 q13, q13, \qa
        vadd.i16 q13, q13, q13
        vadd.i16 q13, q13, \p2
        vadd.i16 q13, q13, \qb
        vrshr.u16 q13, q13, #3
        vadd.i16 q14, \p1, \p1
        vadd.i16 q14, q14, \p0
        vadd.i16 q14, q14, \qb
        vrshr.u16 q14, q14, #2
        vmov    q15, q10
        vbsl    q15, q14, \p0
        vmov    q14, \ap
        vbsl    q14, q13, q15
        put     q14, \k0
        @ p1': (p2 + p1 + p0 + q0 + 2) >> 2
        vadd.i16 q13, \p2, \p1
        vadd.i16 q13, q13, \p0
        vadd.i16 q13, q13, \qa
        vrshr.u16 q13, q13, #2
        vmov    q14, \ap
        vbsl    q14, q13, \p1
        put     q14, \k1
        @ p2': (2 p3 + 3 p2 + p1 + p0 + q0 + 4) >> 3
        vadd.i16 q13, \p3, \p2
        vadd.i16 q13, q13, q13
        vadd.i16 q13, q13, \p2
        vadd.i16 q13, q13, \p1
        vadd.i16 q13, q13, \p0
        vadd.i16 q13, q13, \qa
        vrshr.u16 q13, q13, #3
        vmov    q14, \ap
        vbsl    q14, q13, \p2
        put     q14, \k2
        .endm

        .macro filter_strong chroma
        edge_masks
        .if \chroma
        vadd.i16 q13, q1, q1
        vadd.i16 q13, q13, q2
        vadd.i16 q13, q13, q4
        vrshr.u16 q13, q13, #2
        vmov    q14, q10
        vbsl    q14, q13, q2
        put     q14, -1
        vadd.i16 q13, q4, q4
        vadd.i16 q13, q13, q3
        vadd.i16 q13, q13, q1
        vrshr.u16 q13, q13, #2
        vmov    q14, q10
        vbsl    q14, q13, q3
        put     q14, 0
        .else
        near    q11, q0, q2, q9
        near    q12, q5, q3, q9
        vshr.u16 q13, q8, #2
        vmov.i16 q14, #2
        vadd.i16 q13, q13, q14
        near    q8, q2, q3, q13         @ small step
        vand    q11, q11, q8
        vand    q11, q11, q10
        vand    q12, q12, q8
        vand    q12, q12, q10
        strong_side q2, q1, q0, q6, q3, q4, q11, -1, -2, -3
        strong_side q3, q4, q5, q7, q2, q1, q12, 0, 1, 2
        .endif
        .endm

        .macro filter8 chroma, strong, half
        vdup.16 q8, r4
        vdup.16 q9, r5
        get     q1, -2
        get     q2, -1
        get     q3, 0
        get     q4, 1
        .if \chroma == 0
        get     q0, -3
        get     q5, 2
        .endif
        .if \strong
        .if \chroma == 0
        get     q6, -4
        get     q7, 3
        .endif
        filter_strong \chroma
        .else
        vmov.32 d28[0], r6
        vmov    d29, d28
        vzip.8  d28, d29
        .if \chroma == 0
        vmov    d29, d28
        vzip.8  d28, d29
        .endif
        .if \half
        vmovl.u8 q14, d29
        .else
        vmovl.u8 q14, d28
        .endif
        filter_normal \chroma
        .endif
        .endm

        .macro core chroma, name
        cmp     r7, #0
        blt     .L\name\()_strong
        filter8 \chroma, 0, 0
        .if \chroma == 0
        add     r8, r8, #8
        filter8 \chroma, 0, 1
        .endif
        b       .L\name\()_filtered
.L\name\()_strong:
        filter8 \chroma, 1, 0
        .if \chroma == 0
        add     r8, r8, #8
        filter8 \chroma, 1, 1
        .endif
.L\name\()_filtered:
        .endm

        .macro transpose8
        vtrn.8  d0, d1
        vtrn.8  d2, d3
        vtrn.8  d4, d5
        vtrn.8  d6, d7
        vtrn.16 q0, q1
        vtrn.16 q2, q3
        vtrn.32 q0, q2
        vtrn.32 q1, q3
        .endm

@ Eight picture rows at r10 (stride r2) to buffer columns at r11 (stride 16),
@ advancing r10 by eight rows.
        .macro to_buffer
        vld1.8  {d0}, [r10], r2
        vld1.8  {d1}, [r10], r2
        vld1.8  {d2}, [r10], r2
        vld1.8  {d3}, [r10], r2
        vld1.8  {d4}, [r10], r2
        vld1.8  {d5}, [r10], r2
        vld1.8  {d6}, [r10], r2
        vld1.8  {d7}, [r10], r2
        transpose8
        mov     r12, #16
        vst1.8  {d0}, [r11], r12
        vst1.8  {d1}, [r11], r12
        vst1.8  {d2}, [r11], r12
        vst1.8  {d3}, [r11], r12
        vst1.8  {d4}, [r11], r12
        vst1.8  {d5}, [r11], r12
        vst1.8  {d6}, [r11], r12
        vst1.8  {d7}, [r11], r12
        .endm

        .macro from_buffer
        mov     r12, #16
        vld1.8  {d0}, [r11], r12
        vld1.8  {d1}, [r11], r12
        vld1.8  {d2}, [r11], r12
        vld1.8  {d3}, [r11], r12
        vld1.8  {d4}, [r11], r12
        vld1.8  {d5}, [r11], r12
        vld1.8  {d6}, [r11], r12
        vld1.8  {d7}, [r11], r12
        transpose8
        vst1.8  {d0}, [r10], r2
        vst1.8  {d1}, [r10], r2
        vst1.8  {d2}, [r10], r2
        vst1.8  {d3}, [r10], r2
        vst1.8  {d4}, [r10], r2
        vst1.8  {d5}, [r10], r2
        vst1.8  {d6}, [r10], r2
        vst1.8  {d7}, [r10], r2
        .endm

        .macro deblock name, chroma, vertical
        .globl  \name
\name:
        push    {r4-r11}
        vpush   {d8-d15}
        address_reg r0, r1, .L\name\()_bad
        arg     r4, 2, 96               @ alpha
        ldr     r12, [sp, #100]
        need_zero r12, .L\name\()_bad
        cmp     r4, #255
        bhi     .L\name\()_bad
        arg     r5, 3, 96               @ beta
        ldr     r12, [sp, #108]
        need_zero r12, .L\name\()_bad
        cmp     r5, #255
        bhi     .L\name\()_bad
        arg     r6, 4, 96               @ tc
        ldr     r7, [sp, #116]
        .if \vertical
        sub     sp, sp, #128
        sub     r10, r0, #4
        mov     r11, sp
        to_buffer
        .if \chroma == 0
        add     r11, sp, #8
        to_buffer
        .endif
        add     r8, sp, #64
        mov     r9, #16
        core    \chroma, \name
        sub     r10, r0, #4
        mov     r11, sp
        from_buffer
        .if \chroma == 0
        add     r11, sp, #8
        from_buffer
        .endif
        add     sp, sp, #128
        .else
        mov     r8, r0
        mov     r9, r2
        core    \chroma, \name
        .endif
        result_zero
        vpop    {d8-d15}
        pop     {r4-r11}
        bx      lr
.L\name\()_bad:
        result_bad
        vpop    {d8-d15}
        pop     {r4-r11}
        bx      lr
        .endm

        deblock deblock_luma_h, 0, 0
        deblock deblock_luma_v, 0, 1
        deblock deblock_chroma_h, 1, 0
        deblock deblock_chroma_v, 1, 1
