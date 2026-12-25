;; Code on the card in 3 sectors: a loop, a subroutine and a second one. BRK takes its vector
;; from a fourth sector. RAM and ROM hold no code.
.65832
.include "bench.inc"
.org 0x4000
  begin
  rep #0x30
  lda.w #1
  ldx.w #100
  jmp 0xc000

.org 0xc000
loop:
  jsr step_1
  jsr step_2
  brk
  .db 0
  dex
  bne loop
  result
  finish

.org 0xc300
step_1:
  asl
  bcc no_carry
  eor.w #0x1021
no_carry:
  rts

.org 0xc500
step_2:
  sta 0x10
  txa
  clc
  adc 0x10
  rts

.org 0xc580
break:
  inc
  rti

.org 0xffe6
  .dw break
