;; The program of tb_history.v: block moves of all forms, cut or not, loops, BRK, all modes.
;; It ends in a branch to itself, which is a new entry each time.
.65832
.org 0x4000
start:
  cld
  ldx.b #0xff
  txs
  cli
  lda.b #0x03
loop_1:
  dec
  bne loop_1
  lda.b #0x02
  ldx.b #0x10
  ldy.b #0x20
  .db 0x54, 0x00, 0x00   ; mvn, 3 bytes, 8 bit X and Y
  jsr sub
  brk
  nop
  clc
  xce                    ; 65816
  rep #0x30
  lda.w #0x0004
  ldx.w #0x4000
  ldy.w #0x0310
  .db 0x54, 0x00, 0x00   ; 3 bytes, 16 bit X and Y
  lda.w #0x0003
  .db 0x44, 0x00, 0x00
  sep #0x20
  pea 0x1234
  pla
  pla
  sec
  clv
  .db 0x42, 0xfb         ; 65832, 32 bit A
  rep #0x30
  .db 0x42, 0x12         ; wdm
  .db 0xa9, 0x05, 0x00, 0x00, 0x00    ; lda #5
  .db 0xa2, 0x00, 0x40, 0x00, 0x00    ; ldx #0x4000
  .db 0xa0, 0x40, 0x03, 0x00, 0x00    ; ldy #0x340
  .db 0x54               ; mvn, 1 byte
  .db 0xa9, 0x03, 0x00, 0x00, 0x00
  .db 0x44               ; mvp, 1 byte
  jsl long
  sei
  nop
  nop
  cli
  brl far
sub:
  inc 0x0301
  rts
long:
  ror 0x0302
  rtl
far:
  sta 0x0334
  sta 0x30c110,x
end:
  bra end
h_irq:
  inc 0x40
  rti
h_nmi:
  inc 0x48
  .db 0xea
  rti
h_brk:
  inc 0x50
  rti
.org 0xff00
  .dw end
.org 0xffd4
  .dw 0, h_brk, 0, h_nmi, 0, h_irq
.org 0xffe4
  .dw 0, h_brk, 0, h_nmi, 0, h_irq
.org 0xfff4
  .dw 0, 0, 0, h_nmi, 0, h_brk
