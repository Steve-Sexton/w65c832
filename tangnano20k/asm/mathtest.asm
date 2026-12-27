;; Board test of the math unit, for tools/math_board.py: 3 angles make a matrix (rot), then 64 points get their places
;; (project), again and again. The PC writes the input and compares the output with tb/math_model.py.
;;   0x0020 rounds   0x0024 ID   0x0100 angles, move, view   0x0200 points   0x0600 places and depth
.65832
.include "tangnano20k/tools/math_library.inc"
DATA equ 0x8030
REG  equ 0x8039
LIB  equ 0x803b
.org 0x4000
  clc
  xce
  sec
  clv
  .db 0x42, 0xfb         ; xfe: 65832 mode
  rep #0x30
  ldx.l #0x01ff
  txs
  stz 0x20
again:
  sep #0x20
  lda 0x803f             ; ID
  sta 0x24
  stz REG
  rep #0x20
  ldx.l #0
angles:
  lda 0x0100,x
  sta DATA
  inx
  inx
  inx
  inx
  cpx.l #12
  bne angles
  sep #0x20
  lda.b #MATH_ROT
  sta LIB
  lda.b #6
  sta REG
  rep #0x20
  lda 0x010c
  sta DATA
  sep #0x20
  lda.b #10
  sta REG
  rep #0x20
  lda 0x0110
  sta DATA
  sep #0x20
  lda.b #14
  sta REG
  rep #0x20
  lda 0x0114
  sta DATA
  sep #0x20
  lda.b #29
  sta REG
  rep #0x20
  lda 0x0118
  sta DATA
  lda 0x011c
  sta DATA
  lda 0x0120
  sta DATA
  ldx.l #0
point:
  sep #0x20
  stz REG
  rep #0x20
  lda 0x0200,x
  sta DATA
  lda 0x0204,x
  sta DATA
  lda 0x0208,x
  sta DATA
  sep #0x20
  lda.b #MATH_PROJECT
  sta LIB
  rep #0x20
  lda DATA               ; waits for the end of the program
  sta 0x0600,x
  lda DATA
  sta 0x0604,x
  lda DATA
  sta 0x0608,x
  txa
  clc
  adc.l #12
  tax
  cpx.l #768
  bne point
  inc 0x20
  jmp again
