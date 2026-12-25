;; Reads 8 KB of data straight from the card: a sum of 16 bit words, and then a block move
;; of 2 KB from the card to RAM, 4 times.
.65832
.include "bench.inc"
.org 0x4000
  begin
  rep #0x30
  lda.w #0
  tax
add:
  clc
  adc 0x010000,x
  inx
  inx
  cpx.w #0x2000
  bne add
  result
  ldx.w #0x2000
copy:
  lda.w #0x07ff
  ldy.w #0x0400
  mvn 0x01, 0x00
  phk
  plb
  cpx.w #0x4000
  bne copy
  lda.w #0
  ldx.w #0
sum:
  clc
  adc 0x0400,x
  inx
  inx
  cpx.w #0x0800
  bne sum
  result
  finish
