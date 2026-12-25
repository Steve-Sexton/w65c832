;; For the programs of run.py. A write of 1 to MARK starts the count and a write of 2 ends
;; it. The bytes that go to OUT are the result. No part of the design has these addresses.
UART_TX   equ 0x800b
UART_CTL  equ 0x800d
OUT       equ 0x803e
MARK      equ 0x803f

.macro begin
  clc
  xce                    ; 65816 mode
  sep #0x30
  lda.b #1
  sta MARK
.endm

.macro finish
  sep #0x20
  lda.b #2
  sta MARK
finished:
  jmp finished
.endm

;; 16 bit A to OUT, low byte first.
.macro result
  sep #0x20
  sta OUT
  xba
  sta OUT
  rep #0x20
.endm
