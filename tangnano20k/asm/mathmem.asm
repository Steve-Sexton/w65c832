;; Board test of the math unit, for tools/math_board.py: writes 1 KB from 0x0400 into the user page of the program memory
;; and reads both pages back: user page to 0x0800, library to 0x0c00. 0x20 = 1 at the end.
.65832
.org 0x4000
  clc
  xce
  sec
  clv
  .db 0x42, 0xfb         ; xfe: 65832 mode
  rep #0x30
  ldx.l #0x01ff
  txs
  sep #0x20              ; A has 8 bits
  lda.b #0x40            ; page of the reads: library. The writes go to the user page
  sta 0x8038
  stz 0x803e
  ldx.l #0
write:
  lda 0x0400,x
  sta 0x803d
  inx
  cpx.l #1024
  bne write
  stz 0x8038
  stz 0x803e
  ldx.l #0
read_user:
  lda 0x803d
  sta 0x0800,x
  inx
  cpx.l #1024
  bne read_user
  lda.b #0x40
  sta 0x8038
  stz 0x803e
  ldx.l #0
read_library:
  lda 0x803d
  sta 0x0c00,x
  inx
  cpx.l #1024
  bne read_library
  rep #0x20
  lda.l #1
  sta 0x20
stay:
  bra stay
