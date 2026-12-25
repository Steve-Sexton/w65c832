;; Computes a CRC-16 of 16 bytes and prints it as a line of text, 12 times. The print routine
;; is the one of asm/selftest.asm: wait until the UART is free, then send.
.65832
.include "bench.inc"
.org 0x4000
  begin
  rep #0x30
  stz 0x12
  lda.w #12
  sta 0x10
line:
  lda.w #0xffff
  ldx.w #0
crc:
  eor 0x12
  eor 0x4000,x
  ldy.w #16
bit:
  asl
  bcc no_carry
  eor.w #0x1021
no_carry:
  dey
  bne bit
  inx
  cpx.w #16
  bne crc
  sta 0x12
  sep #0x20
  ldx.w #0
print:
  lda text,x
  beq number
  jsr send
  inx
  jmp print
number:
  lda 0x13
  jsr hex
  lda 0x12
  jsr hex
  lda.b #0x0d
  jsr send
  lda.b #0x0a
  jsr send
  rep #0x20
  dec 0x10
  bne line
  lda 0x12
  result
  finish

hex:
  pha
  lsr
  lsr
  lsr
  lsr
  jsr digit
  pla
  and.b #0x0f
digit:
  cmp.b #10
  bcc below_10
  adc.b #6
below_10:
  adc.b #'0'
send:
  pha
wait:
  lda UART_CTL
  and.b #1
  bne wait
  pla
  sta UART_TX
  rts

text:
  .asciiz "crc of 16 bytes = "
