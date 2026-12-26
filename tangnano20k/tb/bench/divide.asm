;; Divides each number of a table by the divisors that run.py puts in, and writes each quotient
;; and remainder to OUT. run.py makes three programs for the divisor 10: with the multiplier, with
;; the shift and subtract routine below, and with no division at all, to see what the rest costs.
.65832
.include "bench.inc"
.include "test/divide.inc"

NUMBER    equ 0x10
QUOTIENT  equ 0x14
DIVISOR   equ 0x18
TEMP      equ 0x1c
RESULT    equ 0x20

.org 0x4000
  jmp start
numbers:
;NUMBERS
numbers_end:

start:
  begin
  sec
  clv
  .db 0x42, 0xfb         ; xfe
  rep #0x30
  ldx.l #0
next:
  lda numbers,x
  sta NUMBER
;DIVISIONS
  inx
  inx
  inx
  inx
  cpx.l #numbers_end - numbers
  beq done
  jmp next
done:
  finish

;; The 4 bytes of A to OUT, low byte first.
out:
  sta RESULT
  sep #0x20
  lda RESULT
  sta OUT
  lda RESULT+1
  sta OUT
  lda RESULT+2
  sta OUT
  lda RESULT+3
  sta OUT
  rep #0x20
  rts

;; Plain division, one bit at a time. In: A, DIVISOR. Out: QUOTIENT, A = remainder. Changes Y.
divide_soft:
  sta QUOTIENT
  lda.l #0
  ldy.l #32
bit:
  asl QUOTIENT
  rol
  bcs subtract           ; the remainder has 33 bits
  cmp DIVISOR
  bcc low
subtract:
  sbc DIVISOR            ; the carry is set
  inc QUOTIENT
low:
  dey
  bne bit
  rts
