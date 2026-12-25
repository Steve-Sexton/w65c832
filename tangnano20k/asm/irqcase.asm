;; One short piece of code next to the interrupt lines of the CPU test build
;; (tools/board.py irq). The PC writes it to OP.
;;
;; The PC sets MODE   0 6502, 1 65816, 2 65832 with E8 = 1, 3 65832 with E8 = 0
;;            DELAY  clocks from a write to 0xbffd to the interrupt
;;            VALUE  A before OP (as many bytes as A has in this mode)
;;            OP     the code under test, 8 bytes, with M = X = 0, C = 0, I = 0
;; and reads IRQS, NMIS (interrupts taken) and DONE (1: the CPU went on after OP).

.65832

.org 0x0400
  jmp start
MODE:   .db 0
DELAY:  .dw 0
VALUE:  .db 0, 0, 0, 0
IRQS:   .db 0
NMIS:   .db 0
DONE:   .db 0
OP:     .db 0xea, 0xea, 0xea, 0xea, 0xea, 0xea, 0xea, 0xea
  nop
  nop
  sei
  sep #0x41            ; back to 6502 mode: V and C become E16 and E8
  .db 0x42, 0xfb       ; xfe
  lda.b #1
  sta DONE
end:
  jmp end

start:
  ldx.b #0xff
  txs
  lda DELAY
  sta 0xbffe
  lda DELAY + 1
  sta 0xbfff
  lda MODE
  beq go
  clc
  xce                  ; 65816
  cmp.b #1
  beq go
  cmp.b #3             ; C = 1 for mode 3
  bcs e8_0
  sec
  bra to_65832
e8_0:
  clc
to_65832:
  clv
  .db 0x42, 0xfb       ; xfe: E16 = 0, E8 = C
go:
  rep #0x31            ; M = X = 0, C = 0
  lda VALUE
  cli
  nop
  jmp OP

;; Both work in every mode and change no register.
irq:
  php
  sep #0x20
  stz 0xbffc           ; interrupt lines off
  inc IRQS
  plp
  rti
nmi:
  php
  sep #0x20
  stz 0xbffc
  inc NMIS
  plp
  rti
wrong:
  jmp wrong

.org 0xffd0
  .dw wrong, wrong, wrong, wrong, wrong, nmi, wrong, irq    ; 65832
  .dw wrong, wrong, wrong, wrong, wrong, nmi, wrong, irq    ; 65816
  .dw wrong, wrong, wrong, wrong, wrong, nmi, wrong, irq    ; 6502
