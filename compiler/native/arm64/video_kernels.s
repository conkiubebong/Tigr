// SPDX-License-Identifier: MIT OR Apache-2.0
// NEON routines of the mem.* video kernels (docs/ffi.md, "Video kernels"), the
// source of the words in video_kernels.tg. Bit for bit the SSE2 routines of
// native/x64: same validation order, same block sizes, same reads and writes.
// AAPCS64 leaf routines: x0-x7 arguments, result in x0; only x0-x17, v0-v7 and
// v16-v31 are used. Assemble: clang --target=aarch64-linux-android21 -c

        .text

// Null only: an Android heap address carries a tag in its top byte.
        .macro need_address r, to
        cbz     \r, \to
        .endm

        .macro need_size r, step, to
        lsr     x16, \r, #31
        cbnz    x16, \to
        .if \step > 1
        tst     \r, #(\step - 1)
        b.ne    \to
        .endif
        .endm

        .macro status to
        mov     x0, #0
        ret
\to:
        mov     x0, #-1
        ret
        .endm

// ---- sad_u8_rect(a, astride, b, bstride, width 4|8|16, height)
        .globl  sad
sad:
        need_address x0, .Lsad_bad
        need_address x2, .Lsad_bad
        need_size x5, 1, .Lsad_bad
        mov     x9, #0
        cbz     x5, .Lsad_done
        cmp     x4, #16
        b.eq    .Lsad_16
        cmp     x4, #8
        b.eq    .Lsad_8
        cmp     x4, #4
        b.eq    .Lsad_4
        b       .Lsad_bad
.Lsad_16:
        ld1     {v1.16b}, [x0]
        ld1     {v2.16b}, [x2]
        uabdl   v3.8h, v1.8b, v2.8b
        uabal2  v3.8h, v1.16b, v2.16b
        uaddlv  s4, v3.8h
        fmov    w10, s4
        add     x9, x9, x10
        add     x0, x0, x1
        add     x2, x2, x3
        subs    x5, x5, #1
        b.ne    .Lsad_16
        b       .Lsad_done
        .macro sad_narrow name, reg1, reg2
\name:
        ldr     \reg1, [x0]
        ldr     \reg2, [x2]
        uabdl   v3.8h, v1.8b, v2.8b
        uaddlv  s4, v3.8h
        fmov    w10, s4
        add     x9, x9, x10
        add     x0, x0, x1
        add     x2, x2, x3
        subs    x5, x5, #1
        b.ne    \name
        b       .Lsad_done
        .endm
        sad_narrow .Lsad_8, d1, d2
        sad_narrow .Lsad_4, s1, s2
.Lsad_done:
        mov     x0, x9
        ret
.Lsad_bad:
        mov     x0, #-1
        ret

// ---- 4x4 helpers
        .macro butterfly d0, d1, d2, d3, o0, o1, o2, o3, double
        add     v4.4h, \d0\().4h, \d3\().4h         // s0
        sub     v5.4h, \d0\().4h, \d3\().4h         // s3
        add     v6.4h, \d1\().4h, \d2\().4h         // s1
        sub     v7.4h, \d1\().4h, \d2\().4h         // s2
        add     \o0\().4h, v4.4h, v6.4h
        sub     \o2\().4h, v4.4h, v6.4h
        add     \o1\().4h, v5.4h, v7.4h
        sub     \o3\().4h, v5.4h, v7.4h
        .if \double
        add     \o1\().4h, \o1\().4h, v5.4h
        sub     \o3\().4h, \o3\().4h, v7.4h
        .endif
        .endm

        .macro transpose4 r0, r1, r2, r3, o0, o1, o2, o3
        trn1    v4.4h, \r0\().4h, \r1\().4h
        trn2    v5.4h, \r0\().4h, \r1\().4h
        trn1    v6.4h, \r2\().4h, \r3\().4h
        trn2    v7.4h, \r2\().4h, \r3\().4h
        trn1    \o0\().2s, v4.2s, v6.2s
        trn1    \o1\().2s, v5.2s, v7.2s
        trn2    \o2\().2s, v4.2s, v6.2s
        trn2    \o3\().2s, v5.2s, v7.2s
        .endm

        .macro diff_row out, pa, sa, pb, sb
        ldr     s0, [\pa]
        ldr     s1, [\pb]
        add     \pa, \pa, \sa
        add     \pb, \pb, \sb
        usubl   \out\().8h, v0.8b, v1.8b
        .endm

// ---- satd4x4_u8_rect(a, astride, b, bstride, width, height)
        .globl  satd
satd:
        need_address x0, .Lsatd_bad
        need_address x2, .Lsatd_bad
        need_size x4, 4, .Lsatd_bad
        need_size x5, 4, .Lsatd_bad
        mov     x9, #0
        cbz     x4, .Lsatd_done
        cbz     x5, .Lsatd_done
.Lsatd_rows:
        mov     x10, x0
        mov     x11, x2
        mov     x12, x4
.Lsatd_blocks:
        mov     x13, x10
        mov     x14, x11
        diff_row v16, x13, x1, x14, x3
        diff_row v17, x13, x1, x14, x3
        diff_row v18, x13, x1, x14, x3
        diff_row v19, x13, x1, x14, x3
        butterfly v16, v17, v18, v19, v20, v21, v22, v23, 0
        transpose4 v20, v21, v22, v23, v16, v17, v18, v19
        butterfly v16, v17, v18, v19, v20, v21, v22, v23, 0
        abs     v20.4h, v20.4h
        abs     v21.4h, v21.4h
        abs     v22.4h, v22.4h
        abs     v23.4h, v23.4h
        add     v20.4h, v20.4h, v21.4h
        add     v22.4h, v22.4h, v23.4h
        add     v20.4h, v20.4h, v22.4h
        uaddlv  s0, v20.4h
        fmov    w15, s0
        add     x15, x15, #1
        add     x9, x9, x15, lsr #1
        add     x10, x10, #4
        add     x11, x11, #4
        subs    x12, x12, #4
        b.ne    .Lsatd_blocks
        add     x0, x0, x1, lsl #2
        add     x2, x2, x3, lsl #2
        subs    x5, x5, #4
        b.ne    .Lsatd_rows
.Lsatd_done:
        mov     x0, x9
        ret
.Lsatd_bad:
        mov     x0, #-1
        ret

// ---- sixtap_h/v_u8_rect(dst, dstride, src, sstride, width, height)
// (x2 + x9 - 2 * step) .. + 5 * step: the six taps into v0..v5.
        .macro taps r0, r1, r2, r3, r4, r5
        ldr     \r0, [x11]
        add     x11, x11, x6
        ldr     \r1, [x11]
        add     x11, x11, x6
        ldr     \r2, [x11]
        add     x11, x11, x6
        ldr     \r3, [x11]
        add     x11, x11, x6
        ldr     \r4, [x11]
        add     x11, x11, x6
        ldr     \r5, [x11]
        .endm

// v16 = t0 - 5 t1 + 20 t2 + 20 t3 - 5 t4 + t5 (v30 = 20, v31 = 5)
        .macro filter6
        uaddl   v16.8h, v0.8b, v5.8b
        uaddl   v17.8h, v2.8b, v3.8b
        uaddl   v18.8h, v1.8b, v4.8b
        mla     v16.8h, v17.8h, v30.8h
        mls     v16.8h, v18.8h, v31.8h
        .endm

        .macro sixtap name, vertical
        .globl  \name
\name:
        need_address x0, .L\name\()_bad
        need_address x2, .L\name\()_bad
        need_size x4, 4, .L\name\()_bad
        need_size x5, 1, .L\name\()_bad
        cbz     x5, .L\name\()_done
        .if \vertical
        mov     x6, x3
        .else
        mov     x6, #1
        .endif
        movi    v30.8h, #20
        movi    v31.8h, #5
.L\name\()_rows:
        mov     x9, #0
.L\name\()_eights:
        sub     x10, x4, x9
        cmp     x10, #8
        b.lt    .L\name\()_four
        add     x11, x2, x9
        sub     x11, x11, x6, lsl #1
        taps    d0, d1, d2, d3, d4, d5
        filter6
        sqrshrun v16.8b, v16.8h, #5
        str     d16, [x0, x9]
        add     x9, x9, #8
        b       .L\name\()_eights
.L\name\()_four:
        cbz     x10, .L\name\()_next
        add     x11, x2, x9
        sub     x11, x11, x6, lsl #1
        taps    s0, s1, s2, s3, s4, s5
        filter6
        sqrshrun v16.8b, v16.8h, #5
        str     s16, [x0, x9]
.L\name\()_next:
        add     x0, x0, x1
        add     x2, x2, x3
        subs    x5, x5, #1
        b.ne    .L\name\()_rows
.L\name\()_done:
        status  .L\name\()_bad
        .endm

        sixtap  sixtap_h, 0
        sixtap  sixtap_v, 1

// ---- avg_u8_span(dst, a, b, n)
        .globl  avg
avg:
        cbz     x3, .Lavg_done
        tbnz    x3, #63, .Lavg_bad
        need_address x0, .Lavg_bad
        need_address x1, .Lavg_bad
        need_address x2, .Lavg_bad
.Lavg_blocks:
        cmp     x3, #16
        b.lt    .Lavg_tail
        ld1     {v0.16b}, [x1], #16
        ld1     {v1.16b}, [x2], #16
        urhadd  v0.16b, v0.16b, v1.16b
        st1     {v0.16b}, [x0], #16
        sub     x3, x3, #16
        b       .Lavg_blocks
.Lavg_tail:
        cbz     x3, .Lavg_done
        ldrb    w9, [x1], #1
        ldrb    w10, [x2], #1
        add     w9, w9, w10
        add     w9, w9, #1
        lsr     w9, w9, #1
        strb    w9, [x0], #1
        sub     x3, x3, #1
        b       .Lavg_tail
.Lavg_done:
        status  .Lavg_bad

// ---- blend_u8_span(dst, src, alpha, n)
        .globl  blend
blend:
        cbz     x3, .Lblend_done
        tbnz    x3, #63, .Lblend_bad
        need_address x0, .Lblend_bad
        need_address x1, .Lblend_bad
        need_address x2, .Lblend_bad
        movi    v19.8h, #128
.Lblend_blocks:
        cmp     x3, #8
        b.lt    .Lblend_tail
        ldr     d0, [x2], #8
        ldr     d1, [x1], #8
        ldr     d2, [x0]
        mvn     v3.8b, v0.8b
        umull   v16.8h, v1.8b, v0.8b
        umlal   v16.8h, v2.8b, v3.8b
        add     v16.8h, v16.8h, v19.8h
        ushr    v18.8h, v16.8h, #8
        add     v16.8h, v16.8h, v18.8h
        shrn    v0.8b, v16.8h, #8
        str     d0, [x0], #8
        sub     x3, x3, #8
        b       .Lblend_blocks
.Lblend_tail:
        cbz     x3, .Lblend_done
        ldrb    w9, [x2], #1
        ldrb    w10, [x1], #1
        mul     w10, w10, w9
        mov     w11, #255
        sub     w11, w11, w9
        ldrb    w9, [x0]
        madd    w9, w9, w11, w10
        add     w9, w9, #128
        add     w9, w9, w9, lsr #8
        lsr     w9, w9, #8
        strb    w9, [x0], #1
        sub     x3, x3, #1
        b       .Lblend_tail
.Lblend_done:
        status  .Lblend_bad

// ---- dct4x4_u8(coef, a, astride, b, bstride)
        .globl  dct
dct:
        need_address x0, .Ldct_bad
        need_address x1, .Ldct_bad
        need_address x3, .Ldct_bad
        diff_row v16, x1, x2, x3, x4
        diff_row v17, x1, x2, x3, x4
        diff_row v18, x1, x2, x3, x4
        diff_row v19, x1, x2, x3, x4
        butterfly v16, v17, v18, v19, v20, v21, v22, v23, 1
        transpose4 v20, v21, v22, v23, v16, v17, v18, v19
        butterfly v16, v17, v18, v19, v20, v21, v22, v23, 1
        transpose4 v20, v21, v22, v23, v16, v17, v18, v19
        st1     {v16.4h, v17.4h, v18.4h, v19.4h}, [x0]
        status  .Ldct_bad

// ---- idct4x4_add_u8(dst, dstride, coef)
        .macro inverse d0, d1, d2, d3, o0, o1, o2, o3
        add     v4.4h, \d0\().4h, \d2\().4h         // e0
        sub     v5.4h, \d0\().4h, \d2\().4h         // e1
        sshr    v6.4h, \d1\().4h, #1
        sub     v6.4h, v6.4h, \d3\().4h             // e2
        sshr    v7.4h, \d3\().4h, #1
        add     v7.4h, \d1\().4h, v7.4h             // e3
        add     \o0\().4h, v4.4h, v7.4h
        add     \o1\().4h, v5.4h, v6.4h
        sub     \o2\().4h, v5.4h, v6.4h
        sub     \o3\().4h, v4.4h, v7.4h
        .endm

        .macro add_row res
        ldr     s0, [x0]
        uxtl    v0.8h, v0.8b
        add     v0.4h, v0.4h, \res\().4h
        sqxtun  v0.8b, v0.8h
        str     s0, [x0]
        add     x0, x0, x1
        .endm

        .globl  idct
idct:
        need_address x0, .Lidct_bad
        need_address x2, .Lidct_bad
        ld1     {v16.4h, v17.4h, v18.4h, v19.4h}, [x2]
        transpose4 v16, v17, v18, v19, v20, v21, v22, v23
        inverse v20, v21, v22, v23, v16, v17, v18, v19
        transpose4 v16, v17, v18, v19, v20, v21, v22, v23
        inverse v20, v21, v22, v23, v16, v17, v18, v19
        movi    v1.4h, #32
        add     v16.4h, v16.4h, v1.4h
        add     v17.4h, v17.4h, v1.4h
        add     v18.4h, v18.4h, v1.4h
        add     v19.4h, v19.4h, v1.4h
        sshr    v16.4h, v16.4h, #6
        sshr    v17.4h, v17.4h, #6
        sshr    v18.4h, v18.4h, #6
        sshr    v19.4h, v19.4h, #6
        add_row v16
        add_row v17
        add_row v18
        add_row v19
        status  .Lidct_bad

// ---- quant_i16_span(coef, n multiple of 16, mf, bias, shift)
        .globl  quant
quant:
        need_address x0, .Lquant_bad
        need_address x2, .Lquant_bad
        need_size x1, 16, .Lquant_bad
        need_size x3, 1, .Lquant_bad
        lsr     x16, x4, #5
        cbnz    x16, .Lquant_bad
        mov     x9, #0                              // byte offset into mf
        movi    v7.16b, #0                          // non-zero lanes seen
        dup     v30.4s, w3
        neg     w10, w4
        dup     v31.4s, w10
        cbz     x1, .Lquant_done
.Lquant_blocks:
        ld1     {v0.8h}, [x0]
        sshr    v1.8h, v0.8h, #15
        eor     v2.16b, v0.16b, v1.16b
        sub     v2.8h, v2.8h, v1.8h
        add     x11, x2, x9
        ld1     {v3.8h}, [x11]
        umull   v4.4s, v2.4h, v3.4h
        umull2  v5.4s, v2.8h, v3.8h
        add     v4.4s, v4.4s, v30.4s
        add     v5.4s, v5.4s, v30.4s
        ushl    v4.4s, v4.4s, v31.4s
        ushl    v5.4s, v5.4s, v31.4s
        sqxtn   v6.4h, v4.4s
        sqxtn2  v6.8h, v5.4s
        eor     v6.16b, v6.16b, v1.16b
        sub     v6.8h, v6.8h, v1.8h
        st1     {v6.8h}, [x0], #16
        orr     v7.16b, v7.16b, v6.16b
        sub     x1, x1, #8
        and     x9, x1, #8
        lsl     x9, x9, #1
        cbnz    x1, .Lquant_blocks
.Lquant_done:
        umaxv   b0, v7.16b
        fmov    w9, s0
        cmp     w9, #0
        cset    x0, ne
        ret
.Lquant_bad:
        mov     x0, #-1
        ret

// ---- sixtap_hv_u8_rect(dst, dstride, src, sstride, width 4..64 by 4, height)
// The unrounded vertical 6-tap of the eight columns src + \off - 2 as i16 at
// sp + 2 * \off.
        .macro vertical8 off
        add     x11, x2, \off
        sub     x11, x11, #2
        sub     x11, x11, x3, lsl #1
        ldr     d0, [x11]
        add     x11, x11, x3
        ldr     d1, [x11]
        add     x11, x11, x3
        ldr     d2, [x11]
        add     x11, x11, x3
        ldr     d3, [x11]
        add     x11, x11, x3
        ldr     d4, [x11]
        add     x11, x11, x3
        ldr     d5, [x11]
        uaddl   v16.8h, v0.8b, v5.8b
        uaddl   v17.8h, v2.8b, v3.8b
        uaddl   v18.8h, v1.8b, v4.8b
        mla     v16.8h, v17.8h, v28.8h
        mls     v16.8h, v18.8h, v29.8h
        add     x12, sp, \off, lsl #1
        str     q16, [x12]
        .endm

        .globl  sixtap_hv
sixtap_hv:
        need_address x0, .Lhv_bad
        need_address x2, .Lhv_bad
        need_size x4, 4, .Lhv_bad
        need_size x5, 1, .Lhv_bad
        cmp     x4, #64
        b.gt    .Lhv_bad
        cbz     x4, .Lhv_done
        cbz     x5, .Lhv_done
        sub     sp, sp, #192
        movi    v28.8h, #20
        movi    v29.8h, #5
        movi    v30.4s, #20
        movi    v31.4s, #5
        sub     x13, x4, #3                         // last group of w + 5 columns
.Lhv_rows:
        mov     x9, #0
.Lhv_columns:
        cmp     x9, x13
        b.ge    .Lhv_last
        vertical8 x9
        add     x9, x9, #8
        b       .Lhv_columns
.Lhv_last:
        vertical8 x13
        mov     x9, #0
.Lhv_eights:
        sub     x10, x4, x9
        cmp     x10, #8
        b.lt    .Lhv_four
        add     x12, sp, x9, lsl #1
        ldr     q0, [x12]
        ldur    q1, [x12, #2]
        ldur    q2, [x12, #4]
        ldur    q3, [x12, #6]
        ldur    q4, [x12, #8]
        ldur    q5, [x12, #10]
        saddl   v20.4s, v0.4h, v5.4h
        saddl   v21.4s, v2.4h, v3.4h
        saddl   v22.4s, v1.4h, v4.4h
        mla     v20.4s, v21.4s, v30.4s
        mls     v20.4s, v22.4s, v31.4s
        sqrshrun v24.4h, v20.4s, #10
        saddl2  v20.4s, v0.8h, v5.8h
        saddl2  v21.4s, v2.8h, v3.8h
        saddl2  v22.4s, v1.8h, v4.8h
        mla     v20.4s, v21.4s, v30.4s
        mls     v20.4s, v22.4s, v31.4s
        sqrshrun2 v24.8h, v20.4s, #10
        uqxtn   v24.8b, v24.8h
        str     d24, [x0, x9]
        add     x9, x9, #8
        b       .Lhv_eights
.Lhv_four:
        cbz     x10, .Lhv_next
        add     x12, sp, x9, lsl #1
        ldr     d0, [x12]
        ldur    d1, [x12, #2]
        ldur    d2, [x12, #4]
        ldur    d3, [x12, #6]
        ldur    d4, [x12, #8]
        ldur    d5, [x12, #10]
        saddl   v20.4s, v0.4h, v5.4h
        saddl   v21.4s, v2.4h, v3.4h
        saddl   v22.4s, v1.4h, v4.4h
        mla     v20.4s, v21.4s, v30.4s
        mls     v20.4s, v22.4s, v31.4s
        sqrshrun v24.4h, v20.4s, #10
        uqxtn   v24.8b, v24.8h
        str     s24, [x0, x9]
.Lhv_next:
        add     x0, x0, x1
        add     x2, x2, x3
        subs    x5, x5, #1
        b.ne    .Lhv_rows
        add     sp, sp, #192
.Lhv_done:
        status  .Lhv_bad

// ---- chroma_mc_u8_rect(dst, dstride, src, sstride, width, height, dx, dy)
        .macro chroma_pixels r0, r1, r2, r3, out
        add     x14, x2, x9
        ldr     \r0, [x14]
        ldr     \r1, [x14, x11]
        add     x15, x14, x12
        ldr     \r2, [x15]
        ldr     \r3, [x15, x11]
        umull   v16.8h, v0.8b, v28.8b
        umlal   v16.8h, v1.8b, v29.8b
        umlal   v16.8h, v2.8b, v30.8b
        umlal   v16.8h, v3.8b, v31.8b
        rshrn   v16.8b, v16.8h, #6
        str     \out, [x0, x9]
        .endm

        .globl  chroma_mc
chroma_mc:
        need_address x0, .Lchroma_bad
        need_address x2, .Lchroma_bad
        need_size x4, 2, .Lchroma_bad
        need_size x5, 1, .Lchroma_bad
        lsr     x16, x6, #3
        cbnz    x16, .Lchroma_bad
        lsr     x16, x7, #3
        cbnz    x16, .Lchroma_bad
        cbz     x5, .Lchroma_done
        mov     w9, #8
        sub     w10, w9, w7                         // 8 - dy
        sub     w9, w9, w6                          // 8 - dx
        mul     w11, w9, w10
        dup     v28.8b, w11                         // A
        mul     w11, w6, w10
        dup     v29.8b, w11                         // B
        mul     w11, w9, w7
        dup     v30.8b, w11                         // C
        mul     w11, w6, w7
        dup     v31.8b, w11                         // D
        cmp     x6, #0
        cset    x11, ne                             // x step
        cmp     x7, #0
        csel    x12, x3, xzr, ne                    // y step
.Lchroma_rows:
        mov     x9, #0
.Lchroma_8:
        sub     x13, x4, x9
        cmp     x13, #8
        b.lt    .Lchroma_4
        chroma_pixels d0, d1, d2, d3, d16
        add     x9, x9, #8
        b       .Lchroma_8
.Lchroma_4:
        cmp     x13, #4
        b.lt    .Lchroma_2
        chroma_pixels s0, s1, s2, s3, s16
        add     x9, x9, #4
.Lchroma_2:
        sub     x13, x4, x9
        cmp     x13, #2
        b.lt    .Lchroma_next
        chroma_pixels h0, h1, h2, h3, h16
.Lchroma_next:
        add     x0, x0, x1
        add     x2, x2, x3
        subs    x5, x5, #1
        b.ne    .Lchroma_rows
.Lchroma_done:
        status  .Lchroma_bad

// ---- deblock_{luma,chroma}_{h,v}(q0, stride, alpha, beta, tc)
// v0..v7 = p2 p1 p0 q0 q1 q2 p3 q3 (i16), v24 alpha, v25 beta, v26 tc0,
// v27 tc, v28 edge mask, v29 ap, v30 aq, v16..v19 scratch.
// x9 = the q0 row of the eight columns, x10 = the step across the edge.

        .macro near res, x, y, limit
        sabd    v16.8h, \x\().8h, \y\().8h
        cmgt    \res\().8h, \limit\().8h, v16.8h
        .endm

        .macro edge_masks
        near    v28, v2, v3, v24
        near    v17, v1, v2, v25
        and     v28.16b, v28.16b, v17.16b
        near    v17, v4, v3, v25
        and     v28.16b, v28.16b, v17.16b
        .endm

// x11 = x9 + k * x10
        .macro row k
        .if \k == -4
        sub     x11, x9, x10, lsl #2
        .elseif \k == -3
        sub     x11, x9, x10, lsl #1
        sub     x11, x11, x10
        .elseif \k == -2
        sub     x11, x9, x10, lsl #1
        .elseif \k == -1
        sub     x11, x9, x10
        .elseif \k == 0
        mov     x11, x9
        .elseif \k == 1
        add     x11, x9, x10
        .elseif \k == 2
        add     x11, x9, x10, lsl #1
        .else
        add     x11, x9, x10, lsl #1
        add     x11, x11, x10
        .endif
        .endm

        .macro get reg, k
        row     \k
        ldr     d16, [x11]
        uxtl    \reg\().8h, v16.8b
        .endm

        .macro put reg, k
        sqxtun  v16.8b, \reg\().8h
        row     \k
        str     d16, [x11]
        .endm

        .macro clamp x, bound
        smin    \x\().8h, \x\().8h, \bound\().8h
        neg     v16.8h, \bound\().8h
        smax    \x\().8h, \x\().8h, v16.8h
        .endm

// \p1' = p1 + clip((p2 + ((p0 + q0 + 1) >> 1) - 2 p1) >> 1, tc0) where \ap
        .macro normal_side p2, p1, ap, k
        urhadd  v17.8h, v2.8h, v3.8h
        add     v17.8h, v17.8h, \p2\().8h
        sub     v17.8h, v17.8h, \p1\().8h
        sub     v17.8h, v17.8h, \p1\().8h
        sshr    v17.8h, v17.8h, #1
        clamp   v17, v26
        and     v17.16b, v17.16b, \ap\().16b
        add     v17.8h, v17.8h, \p1\().8h
        put     v17, \k
        .endm

        .macro filter_normal chroma
        edge_masks
        movi    v17.8h, #255
        cmeq    v17.8h, v26.8h, v17.8h
        bic     v28.16b, v28.16b, v17.16b           // mask & ~skip
        .if \chroma
        movi    v27.8h, #1
        add     v27.8h, v27.8h, v26.8h              // tc0 + 1
        .else
        near    v29, v0, v2, v25
        and     v29.16b, v29.16b, v28.16b
        near    v30, v5, v3, v25
        and     v30.16b, v30.16b, v28.16b
        sub     v27.8h, v26.8h, v29.8h
        sub     v27.8h, v27.8h, v30.8h              // tc0 + ap + aq
        normal_side v0, v1, v29, -2
        normal_side v5, v4, v30, 1
        .endif
        sub     v17.8h, v3.8h, v2.8h
        shl     v17.8h, v17.8h, #2
        add     v17.8h, v17.8h, v1.8h
        sub     v17.8h, v17.8h, v4.8h
        movi    v16.8h, #4
        add     v17.8h, v17.8h, v16.8h
        sshr    v17.8h, v17.8h, #3
        clamp   v17, v27
        and     v17.16b, v17.16b, v28.16b
        add     v2.8h, v2.8h, v17.8h
        sub     v3.8h, v3.8h, v17.8h
        put     v2, -1
        put     v3, 0
        .endm

// One side of luma bS 4: p0..p3 and q0, q1; \ap = strong lanes of this side.
        .macro strong_side p0, p1, p2, p3, q0, q1, ap, k0, k1, k2
        // p0': (p2 + 2 p1 + 2 p0 + 2 q0 + q1 + 4) >> 3 or (2 p1 + p0 + q1 + 2) >> 2
        add     v17.8h, \p1\().8h, \p0\().8h
        add     v17.8h, v17.8h, \q0\().8h
        add     v17.8h, v17.8h, v17.8h
        add     v17.8h, v17.8h, \p2\().8h
        add     v17.8h, v17.8h, \q1\().8h
        urshr   v17.8h, v17.8h, #3
        add     v18.8h, \p1\().8h, \p1\().8h
        add     v18.8h, v18.8h, \p0\().8h
        add     v18.8h, v18.8h, \q1\().8h
        urshr   v18.8h, v18.8h, #2
        mov     v19.16b, v28.16b
        bsl     v19.16b, v18.16b, \p0\().16b
        mov     v18.16b, \ap\().16b
        bsl     v18.16b, v17.16b, v19.16b
        put     v18, \k0
        // p1': (p2 + p1 + p0 + q0 + 2) >> 2
        add     v17.8h, \p2\().8h, \p1\().8h
        add     v17.8h, v17.8h, \p0\().8h
        add     v17.8h, v17.8h, \q0\().8h
        urshr   v17.8h, v17.8h, #2
        mov     v18.16b, \ap\().16b
        bsl     v18.16b, v17.16b, \p1\().16b
        put     v18, \k1
        // p2': (2 p3 + 3 p2 + p1 + p0 + q0 + 4) >> 3
        add     v17.8h, \p3\().8h, \p2\().8h
        add     v17.8h, v17.8h, v17.8h
        add     v17.8h, v17.8h, \p2\().8h
        add     v17.8h, v17.8h, \p1\().8h
        add     v17.8h, v17.8h, \p0\().8h
        add     v17.8h, v17.8h, \q0\().8h
        urshr   v17.8h, v17.8h, #3
        mov     v18.16b, \ap\().16b
        bsl     v18.16b, v17.16b, \p2\().16b
        put     v18, \k2
        .endm

        .macro filter_strong chroma
        edge_masks
        .if \chroma
        add     v17.8h, v1.8h, v1.8h
        add     v17.8h, v17.8h, v2.8h
        add     v17.8h, v17.8h, v4.8h
        urshr   v17.8h, v17.8h, #2
        mov     v18.16b, v28.16b
        bsl     v18.16b, v17.16b, v2.16b
        put     v18, -1
        add     v17.8h, v4.8h, v4.8h
        add     v17.8h, v17.8h, v3.8h
        add     v17.8h, v17.8h, v1.8h
        urshr   v17.8h, v17.8h, #2
        mov     v18.16b, v28.16b
        bsl     v18.16b, v17.16b, v3.16b
        put     v18, 0
        .else
        near    v29, v0, v2, v25
        near    v30, v5, v3, v25
        ushr    v17.8h, v24.8h, #2
        movi    v18.8h, #2
        add     v17.8h, v17.8h, v18.8h
        near    v18, v2, v3, v17                    // small step
        and     v29.16b, v29.16b, v18.16b
        and     v29.16b, v29.16b, v28.16b
        and     v30.16b, v30.16b, v18.16b
        and     v30.16b, v30.16b, v28.16b
        strong_side v2, v1, v0, v6, v3, v4, v29, -1, -2, -3
        strong_side v3, v4, v5, v7, v2, v1, v30, 0, 1, 2
        .endif
        .endm

// Filter the eight columns at x9. \half picks the tc0 bytes of the columns.
        .macro filter8 chroma, strong, half
        get     v1, -2
        get     v2, -1
        get     v3, 0
        get     v4, 1
        .if \chroma == 0
        get     v0, -3
        get     v5, 2
        .endif
        .if \strong
        .if \chroma == 0
        get     v6, -4
        get     v7, 3
        .endif
        filter_strong \chroma
        .else
        fmov    s16, w4
        zip1    v16.8b, v16.8b, v16.8b
        .if \chroma == 0
        zip1    v16.16b, v16.16b, v16.16b
        .endif
        .if \half
        uxtl2   v26.8h, v16.16b
        .else
        uxtl    v26.8h, v16.8b
        .endif
        filter_normal \chroma
        .endif
        .endm

// x9 = the q0 row of the first column, x10 = step across.
        .macro core chroma, name
        dup     v24.8h, w2
        dup     v25.8h, w3
        tbnz    x4, #63, .L\name\()_strong
        filter8 \chroma, 0, 0
        .if \chroma == 0
        add     x9, x9, #8
        filter8 \chroma, 0, 1
        .endif
        b       .L\name\()_filtered
.L\name\()_strong:
        filter8 \chroma, 1, 0
        .if \chroma == 0
        add     x9, x9, #8
        filter8 \chroma, 1, 1
        .endif
.L\name\()_filtered:
        .endm

// Transpose the 8x8 bytes of v0..v7 into v16..v23.
        .macro transpose8
        trn1    v16.8b, v0.8b, v1.8b
        trn2    v17.8b, v0.8b, v1.8b
        trn1    v18.8b, v2.8b, v3.8b
        trn2    v19.8b, v2.8b, v3.8b
        trn1    v20.8b, v4.8b, v5.8b
        trn2    v21.8b, v4.8b, v5.8b
        trn1    v22.8b, v6.8b, v7.8b
        trn2    v23.8b, v6.8b, v7.8b
        trn1    v0.4h, v16.4h, v18.4h
        trn2    v2.4h, v16.4h, v18.4h
        trn1    v1.4h, v17.4h, v19.4h
        trn2    v3.4h, v17.4h, v19.4h
        trn1    v4.4h, v20.4h, v22.4h
        trn2    v6.4h, v20.4h, v22.4h
        trn1    v5.4h, v21.4h, v23.4h
        trn2    v7.4h, v21.4h, v23.4h
        trn1    v16.2s, v0.2s, v4.2s
        trn2    v20.2s, v0.2s, v4.2s
        trn1    v17.2s, v1.2s, v5.2s
        trn2    v21.2s, v1.2s, v5.2s
        trn1    v18.2s, v2.2s, v6.2s
        trn2    v22.2s, v2.2s, v6.2s
        trn1    v19.2s, v3.2s, v7.2s
        trn2    v23.2s, v3.2s, v7.2s
        .endm

// Eight picture rows at x11 (stride x1) to buffer columns at x12 (stride 16),
// advancing x11 by eight rows.
        .macro to_buffer
        ld1     {v0.8b}, [x11], x1
        ld1     {v1.8b}, [x11], x1
        ld1     {v2.8b}, [x11], x1
        ld1     {v3.8b}, [x11], x1
        ld1     {v4.8b}, [x11], x1
        ld1     {v5.8b}, [x11], x1
        ld1     {v6.8b}, [x11], x1
        ld1     {v7.8b}, [x11], x1
        transpose8
        mov     x13, #16
        st1     {v16.8b}, [x12], x13
        st1     {v17.8b}, [x12], x13
        st1     {v18.8b}, [x12], x13
        st1     {v19.8b}, [x12], x13
        st1     {v20.8b}, [x12], x13
        st1     {v21.8b}, [x12], x13
        st1     {v22.8b}, [x12], x13
        st1     {v23.8b}, [x12], x13
        .endm

        .macro from_buffer
        mov     x13, #16
        ld1     {v0.8b}, [x12], x13
        ld1     {v1.8b}, [x12], x13
        ld1     {v2.8b}, [x12], x13
        ld1     {v3.8b}, [x12], x13
        ld1     {v4.8b}, [x12], x13
        ld1     {v5.8b}, [x12], x13
        ld1     {v6.8b}, [x12], x13
        ld1     {v7.8b}, [x12], x13
        transpose8
        st1     {v16.8b}, [x11], x1
        st1     {v17.8b}, [x11], x1
        st1     {v18.8b}, [x11], x1
        st1     {v19.8b}, [x11], x1
        st1     {v20.8b}, [x11], x1
        st1     {v21.8b}, [x11], x1
        st1     {v22.8b}, [x11], x1
        st1     {v23.8b}, [x11], x1
        .endm

        .macro deblock name, chroma, vertical
        .globl  \name
\name:
        need_address x0, .L\name\()_bad
        lsr     x16, x2, #8
        cbnz    x16, .L\name\()_bad
        lsr     x16, x3, #8
        cbnz    x16, .L\name\()_bad
        .if \vertical
        sub     sp, sp, #128
        sub     x11, x0, #4
        mov     x12, sp
        to_buffer
        .if \chroma == 0
        add     x12, sp, #8
        to_buffer
        .endif
        add     x9, sp, #64
        mov     x10, #16
        core    \chroma, \name
        sub     x11, x0, #4
        mov     x12, sp
        from_buffer
        .if \chroma == 0
        add     x12, sp, #8
        from_buffer
        .endif
        add     sp, sp, #128
        .else
        mov     x9, x0
        mov     x10, x1
        core    \chroma, \name
        .endif
        status  .L\name\()_bad
        .endm

        deblock deblock_luma_h, 0, 0
        deblock deblock_luma_v, 0, 1
        deblock deblock_chroma_h, 1, 0
        deblock deblock_chroma_v, 1, 1
