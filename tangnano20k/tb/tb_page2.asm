;; Text for page 2 of the monitor, for run_lcd_tb.py: long lines, CR, LF and backspace on the
;; serial port, and a text LCD on SPI port 1. Between the characters the registers and the
;; flags change, in different modes.

.65832

UART_TX   equ 0x800b
UART_CTL  equ 0x800d
SPI_TX    equ 0x800e
SPI_CTL   equ 0x8010
SPI_CS    equ 0x8011

.org 0x4000
start:                   ; 6502 emulation, A, X and Y have 8 bits
  jmp begin

text:
  .db "W65C832 page 2", 13, 10
  .db "0123456789012345678901234567890123456789012345678901234567890123456789012345678901234", 13, 10
  .db "back", 8, 8, "X", 13, "B", 10, 10
  .db "a line of 75 characters, longer than the line OUTPUT on page 1 (71) ......75", 10
  .db "4", 10, "5", 10, "6", 10, "7", 10, "8", 10, "last", 0
lcd:
  .db "|-Line 1 of the LCD   line 2 is here       3", 0

begin:
  ldx.b #0xff
  txs
  ldx.b #0
send:
  lda text, x
  beq lcd_text
  sta UART_TX
busy:
  lda UART_CTL
  and.b #1
  bne busy
  inx
  bra send

lcd_text:
  clc
  xce                    ; 65816
  sep #0x30
  ldx.b #0
send_lcd:
  lda lcd, x
  beq modes
  sta SPI_TX
  stz SPI_CS
  lda.b #2
  sta SPI_CTL
spi_busy:
  lda SPI_CTL
  and.b #1
  bne spi_busy
  lda.b #1
  sta SPI_CS
  inx
  bra send_lcd

modes:
  sec
  clv
  .db 0x42, 0xfb         ; xfe: 65832 with E8 = 1
  rep #0x30
  lda.l #0x89abcdef
  tax
  inx
  txy
again:
  sep #0x20
  sed
  sec
  adc.b #0x25
  cld
  rep #0x20
  iny
  sep #0x10
  inx
  rep #0x10
  jmp again
