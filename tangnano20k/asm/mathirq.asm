;; Board test of the interrupt of the math unit, for tools/math_board.py. The PC sends IRQ (as S1) at the same time.
;; Handler: bit 0 of 0x8000 = S1 or key 1, DONE = the unit. Each job runs two times: with the handler, and with SEI and WAI.
;;   0x20 jobs   0x24 interrupts of the unit   0x28 presses   0x2c interrupts without a cause   0x30 wrong results
;;   0x34 jobs with WAI
.65832
.org 0x4000
  clc
  xce
  sec
  clv
  .db 0x42, 0xfb
  rep #0x30
  ldx.l #0x01ff
  txs
  stz 0x20
  stz 0x24
  stz 0x28
  stz 0x2c
  stz 0x30
  stz 0x34
  stz 0x38
  sep #0x20              ; A has 8 bits from here on, also in the handler
  lda.b #0x40
  sta 0x8034             ; DONE = 0
  lda.b #0x20
  sta 0x8038             ; interrupt on
  cli
again:
  ;; 1. with the handler: r0 = the number of the job << 20, sincos
  lda 0x24
  sta 0x3c
  stz 0x8039
  lda.b #0
  sta 0x8030
  sta 0x8030+1
  lda 0x20
  sta 0x8030+2
  sta 0x8030+3
  lda.b #0x6f            ; MATH_SINCOS
  sta 0x803b
wait_handler:
  lda 0x24
  cmp 0x3c
  beq wait_handler
  lda 0x8033             ; the top byte of the sine: it moves RP to r2
  sta 0x40
  lda 0x8033             ; of the cosine
  sta 0x44
  ;; 2. the same with SEI and WAI: no handler
  sei
  stz 0x8039
  lda.b #0
  sta 0x8030
  sta 0x8030+1
  lda 0x20
  sta 0x8030+2
  sta 0x8030+3
  lda.b #0x6f
  sta 0x803b
sleep:
  wai
  bit 0x8034             ; V = DONE
  bvc sleep
  lda.b #0x40
  sta 0x8034
  cli
  rep #0x20
  inc 0x34
  sep #0x20
  lda 0x8033
  cmp 0x40
  bne wrong
  lda 0x8033
  cmp 0x44
  beq right
wrong:
  rep #0x20
  inc 0x30
  sep #0x20
right:
  rep #0x20
  inc 0x20
  sep #0x20
  jmp again

irq_handler:             ; A has 8 bits or 32 bits: PHA and PLA with the same size
  pha
  phx
  ldx.l #0
  php
  sep #0x20
  lda 0x8000
  and.b #1
  beq no_press
  rep #0x20
  inc 0x28
  sep #0x20
  inx
no_press:
  bit 0x8034
  bvc no_unit
  lda.b #0x40
  sta 0x8034
  rep #0x20
  inc 0x24
  sep #0x20
  inx
no_unit:
  cpx.l #0
  bne known
  rep #0x20
  inc 0x2c
  sep #0x20
known:
  plp
  plx
  pla
none:
  rti

.org 0xffd4              ; 65832
  .dw none, none, none, none, none, irq_handler
.org 0xffe4              ; 65816
  .dw none, none, none, none, none, irq_handler
.org 0xfff4
  .dw none, none, none, none, 0x4000, irq_handler
