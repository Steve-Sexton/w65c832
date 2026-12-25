;; Code on the card that reads a table. TABLE is in the same sector (sd_near) or in the next
;; one (sd_far: run.py changes the address).
.65832
.include "bench.inc"
TABLE equ 0xc100
.org 0x4000
  begin
  rep #0x30
  jsr 0xc000
  result
  finish

.org 0xc000
  stz 0x10
  ldy.w #16
pass:
  ldx.w #0
  lda 0x10
add:
  clc
  adc TABLE,x
  inx
  inx
  cpx.w #16
  bne add
  sta 0x10
  dey
  bne pass
  rts
