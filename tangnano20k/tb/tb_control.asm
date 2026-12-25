;; The program of tb_control.v: all modes, writes of 1, 2 and 4 bytes, block moves, a
;; loop, BRK, COP, a part with I = 1. It ends with STP. The handlers count in the direct
;; page, D = 0.
.65832
CNT equ 0x40
.org 0x4000
start:
  cld
  ldx.b #0xff
  txs
  cli
  lda.b #0x12
  pha
  sta 0x0300
  jsr sub
  ldx.b #3
loop:
  dex
  bne loop
  brk
  nop
  .db 0x02, 0x00         ; cop
  clc
  xce                    ; 65816
  rep #0x30
  lda.w #0x0004
  ldx.w #0x4000
  ldy.w #0x0310
  .db 0x54, 0x00, 0x00   ; mvn, 3 bytes, 5 bytes moved
  sta 0x0320
  pea 0x1234
  pla
  brk
  nop
  sep #0x20
  sec
  clv
  .db 0x42, 0xfb         ; 65832, 32 bit A
  rep #0x30
  .db 0xa9, 0x05, 0x00, 0x00, 0x00    ; lda #5
  .db 0xa2, 0x00, 0x40, 0x00, 0x00    ; ldx #0x4000
  .db 0xa0, 0x40, 0x03, 0x00, 0x00    ; ldy #0x340
  .db 0x54               ; mvn, 1 byte
  inc 0x0300
  sta 0x0350
  .db 0xa2, 0x23, 0x40, 0x00, 0x00
  .db 0xa0, 0x63, 0x03, 0x00, 0x00
  .db 0xa9, 0x03, 0x00, 0x00, 0x00
  .db 0x44               ; mvp, 1 byte
  pha
  plx
  jsl long
  sei
  nop
  nop
  cli
  nop
  .db 0x02, 0x00
  stx 0x0330
  sta 0x0334
  stp
sub:
  inc 0x0301
  rts
long:
  ror 0x0302
  rtl
h_emu:                   ; 6502 mode: one vector for IRQ and BRK, B tells which
  pha
  lda 2, s
  and.b #0x10
  beq h_emu_irq
  pla
  inc CNT+16
  rti
h_emu_irq:
  pla
h_irq:
  inc CNT
  rti
h_nmi:
  inc CNT+8
  rti
h_brk:
  inc CNT+16
  rti
h_cop:
  inc CNT+24
  rti
.org 0xffd4
  .dw h_cop, h_brk, 0, h_nmi, 0, h_irq
.org 0xffe4
  .dw h_cop, h_brk, 0, h_nmi, 0, h_irq
.org 0xfff4
  .dw h_cop, 0, 0, h_nmi, 0, h_emu
