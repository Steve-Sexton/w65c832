;; Prints unsigned 32 bit numbers in decimal on the serial port, one in each line. It divides by 10
;; with the multiplier of the FPGA (the define MULTIPLIER), see divide.inc. It runs from memory
;; location 0x4000, for example from the ROM.
.65832

.include "test/divide.inc"

UART_TX    equ 0x800b
UART_CTL   equ 0x800d

;; RAM.
NUMBER     equ 0x10
QUOTIENT   equ 0x14

.org 0x4000
  jmp start

;; The table is before its use. If not, naken_asm counts the lda that reads it 1 byte short.
numbers:
  .dc32 0
  .dc32 7
  .dc32 10
  .dc32 1234567890
  .dc32 0xffffffff
numbers_end:

start:
  clc
  xce
  sec
  clv
  .db 0x42, 0xfb         ; xfe: 65832 mode
  rep #0x30              ; A, X and Y have 32 bits
  ldx.l #0
next:
  lda numbers,x
  jsr print_decimal
  inx
  inx
  inx
  inx
  cpx.l #numbers_end - numbers
  bne next
forever:
  jmp forever

;; Prints A and a new line. The digits come out last first, so they wait on the stack.
;; Changes A and Y.
print_decimal:
  ldy.l #0
split:
  sta NUMBER
  divide_short(0xcccccccd, 3)          ; A = NUMBER / 10
  sta QUOTIENT
  remainder(NUMBER, 10)
  sep #0x20
  pha
  rep #0x20
  iny
  lda QUOTIENT
  bne split
  sep #0x20
digits:
  pla
  ora.b #'0'
  jsr send
  dey
  bne digits
  lda.b #0x0d
  jsr send
  lda.b #0x0a
  jsr send
  rep #0x20
  rts

;; Sends the byte in A. A has 8 bits.
send:
  pha
wait:
  lda UART_CTL
  and.b #1
  bne wait
  pla
  sta UART_TX
  rts
