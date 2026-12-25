;; The program of tb_monitor.v: all 13 modes with different values in the registers, and
;; the edges of the memory windows. At the end WAI, then a read of an SD card that is not
;; there.
.65832
.org 0x4000
  ldx.b #0xff
  txs
  lda.b #0xfe
  clc
  adc.b #0x03            ; 6502: C = 1
  tay
  pea 0x7fd8             ; the window goes from the program into I/O
  pld
  pea 0x0200
  pld
  sta 0x2205             ; the same byte as 0x0205
  inc 0x2205
  clc
  xce                    ; 65816, M = 1, X = 1
  ldx.b #0x81
  rep #0x20              ; M = 0, X = 1
  lda.w #0xfedc
  tay
  rep #0x10              ; M = 0, X = 0
  ldx.w #0x3ffb
  txs                    ; the stack window goes from the RAM into the program
  ldy.w #0x8765
  sty 0x3ffe
  sep #0x20              ; M = 1, X = 0
  lda.b #0x5a
  ldy.w #0x01e0
  tyx
  txs
  pea 0xbff0             ; the window goes from I/O into the program
  pld
  pea 0xffe8             ; and over the end of the bank
  pld
  pea 0x0200
  pld
  sec
  clv
  .db 0x42, 0xfb         ; 65832, E8 = 1, M = 1, X = 0
  ldx.l #0xfedcba98
  rep #0x20              ; M = 0, X = 0
  lda.l #0x89abcdef
  sta 0x10
  stx 0x18
  pha
  sep #0x10              ; M = 0, X = 1: X loses its upper digits
  ldy.b #0x77
  sep #0x20              ; M = 1, X = 1
  dec 0x10
  rep #0x20
  sed
  lda.l #0x99999999
  sec
  adc.l #0x00000000      ; 0, C = 1
  cld
  clc
  xce                    ; E8 = 0, M = 0, X = 1
  lda.w #0x7fff
  inc
  rep #0x10              ; M = 0, X = 0
  ldx.l #0x00010000
  dex
  sep #0x20              ; M = 1, X = 0
  lda.b #0x00
  sep #0x10              ; M = 1, X = 1
  sep #0xcf
  rep #0xcf
  pea 0x1122             ; DBR = 22, then 11
  plb
  plb
  phk
  plb
  wai
  nop
  sei
  .db 0xaf, 0x00, 0x00, 0x01     ; lda.l 0x010000: no SD card
  nop

irq_handler:
nmi_handler:
  rti
.org 0xffd4
  .dw 0, 0, 0, nmi_handler, 0, irq_handler
.org 0xffe4
  .dw 0, 0, 0, nmi_handler, 0, irq_handler
.org 0xfff4
  .dw 0, 0, 0, nmi_handler, 0, irq_handler
