;; One picture after the other on the color LCD of the monitor design, each in one color, as fast
;; as it can. For run_lcd_tb.py. The remap value 0xf2 selects the mode with two pictures: no
;; screen may have pixels of two pictures. See "Pictures without tearing" in
;; docs/hdmi-monitor.md.

.65832

SPI_TX    equ 0x8001
SPI_CTL   equ 0x8003
SPI_RX    equ 0x8004
SPI_DIV   equ 0x8005
PORT1     equ 0x800a

LCD_RES   equ 1
LCD_DC    equ 2
LCD_CS    equ 4

color     equ 0x10

.org 0x4000
start:
  clc
  xce                    ; 65816
  sep #0x20              ; A has 8 bits
  rep #0x10              ; X and Y have 16 bits
  ldx.w #0x01ff
  txs
  stz SPI_DIV            ; the fastest SPI clock
  stz PORT1              ; reset of the LCD
  stz color

  lda.b #LCD_RES
  sta PORT1              ; D/C = 0 and CS = 0: commands
  lda.b #0xa0
  jsr send
  lda.b #0xf2
  jsr send

picture:
  inc color
  lda.b #LCD_RES | LCD_DC
  sta PORT1              ; D/C = 1 and CS = 0: pixels
  ldx.w #6144
pixel:
  lda color
  jsr send
  dex
  bne pixel
  jsr show
  bra picture

;; The picture is complete. Wait until it is on the screen.
show:
  lda.b #LCD_RES | LCD_CS
  sta PORT1              ; CS = 1: the LCD does not take the next bytes
show_wait:
  lda.b #0
  jsr send
  lda SPI_RX
  cmp.b #0xff
  bne show_wait          ; a bit is 0: the picture still waits
  rts

;; Send A, and wait for the end of the byte.
send:
  sta SPI_TX
  lda.b #2
  sta SPI_CTL
send_wait:
  lda SPI_CTL
  and.b #1
  bne send_wait
  rts
