;; Block moves. ROM to RAM, up in RAM, down in RAM, with 16 bit registers.
.65832
.include "bench.inc"
.org 0x4000
  begin
  rep #0x30
  lda.w #8
  sta 0x10
again:
  lda.w #0x3ff
  ldx.w #0x4000
  ldy.w #0x0400
  mvn 0x00, 0x00
  lda.w #0x3ff
  ldx.w #0x0400
  ldy.w #0x0800
  mvn 0x00, 0x00
  lda.w #0x3ff
  ldx.w #0x0bff
  ldy.w #0x0cff
  mvp 0x00, 0x00
  dec 0x10
  bne again
  ;; sum of the last copy
  lda.w #0
  ldx.w #0
sum:
  clc
  adc 0x0900,x
  inx
  inx
  cpx.w #0x400
  bne sum
  result
  finish
