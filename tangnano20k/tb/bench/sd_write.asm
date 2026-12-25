;; Writes to the card area. The card is read only, so they change nothing. The code is in ROM.
;; Each write goes to another sector, and a read of one sector comes between them.
.65832
.include "bench.inc"
.org 0x4000
  begin
  rep #0x30
  lda.w #0
  ldx.w #0
next:
  sta 0x010200,x
  clc
  adc 0x010000
  pha
  txa
  clc
  adc.w #0x200
  tax
  pla
  cpx.w #0x4000
  bne next
  result
  finish
