;; WAI and the SD card for tb_control.v. The card has NOP, NOP, RTL at 0x014010.
.65832
CNT equ 0x40
.org 0x4000
start:
  ldx.b #0xff
  txs
  sei
  wai                    ; an IRQ ends it, but does not come in: I = 1
  inc 0x0200
  cli
  nop
  nop
  jmp next
.org 0x4030
next:
  wai
  inc 0x0201
  jsl 0x004010
  jsl 0x014010
  lda.b #0x77
  sta.l 0x010202
  sta 0x0202
  stp
.org 0x4010
  nop
  nop
  rtl
h_irq:
  inc CNT
  rti
h_nmi:
  inc CNT+8
  rti
.org 0xfff4
  .dw 0, 0, 0, h_nmi, 0, h_irq
