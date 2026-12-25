;; Program of tb_times.v: it uses each part of the system design whose speed depends
;; on the clock. The bench measures the times on the pins.
;; It stays in 6502 mode after the reset.

.65816

SPI_TX_0  equ 0x8001
SPI_CTL_0 equ 0x8003
SPI_RX_0  equ 0x8004
SPI_DIV_0 equ 0x8005
SOUND     equ 0x8009
UART_TX   equ 0x800b
UART_RX   equ 0x800c
UART_CTL  equ 0x800d
SPI_TX_1  equ 0x800e
SPI_RX_1  equ 0x800f
SPI_CTL_1 equ 0x8010
SPI_DIV_1 equ 0x8012
LED_RED   equ 0x8014
LED_GREEN equ 0x8015
LED_BLUE  equ 0x8016

ERRS equ 0x10

.org 0x4000
start:
  lda.b #0x12
  sta LED_RED
  lda.b #0x34
  sta LED_GREEN
  lda.b #0x56
  sta LED_BLUE
  lda.b #0
  sta ERRS

  ;; One byte on both SPI ports with each divisor. The bench connects MOSI to MISO.
  ldx.b #0
spi_div:
  stx SPI_DIV_0
  stx SPI_DIV_1
  ldy.b #0               ; let the slowest clock take the new divisor
spi_settle:
  dey
  bne spi_settle
  lda.b #0xa6
  sta SPI_TX_0
  lda.b #0x59
  sta SPI_TX_1
  lda.b #2
  sta SPI_CTL_0
  sta SPI_CTL_1
spi_wait:
  lda SPI_CTL_0
  ora SPI_CTL_1
  and.b #1
  bne spi_wait
  lda SPI_RX_0
  eor.b #0xa6
  ora ERRS
  sta ERRS
  lda SPI_RX_1
  eor.b #0x59
  ora ERRS
  sta ERRS
  inx
  cpx.b #8
  bne spi_div

  lda.b #'U'             ; 0x55: the level changes at each bit
  jsr putc
  lda ERRS               ; 0: all SPI bytes came back
  jsr putc

  ;; 16 bytes from the SD card.
  ldx.b #0
sd_next:
  lda 0xc000, x
  jsr putc
  inx
  cpx.b #16
  bne sd_next

  ;; Send each received byte back, and play it as a note.
echo:
  lda UART_CTL
  and.b #2
  beq echo
  lda UART_RX
  sta SOUND
  jsr putc
  jmp echo

putc:
  pha
putc_wait:
  lda UART_CTL
  and.b #1
  bne putc_wait
  pla
  sta UART_TX
  rts
