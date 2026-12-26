;; Rotozoomer for the monitor design: a picture turns and zooms on the color LCD of page 2.
;;
;; Each coordinate is a 16.16 number in one 32 bit register. Its integer part runs from 0 to
;; 65535 over the complete texture, so the register and the picture start again at the same
;; place and no mask is necessary. For each pixel the program does:
;;
;;   2 ADC of 32 bits    the place in the texture, down (V) and across (U)
;;   1 LDA of 32 bits    the texture byte
;;   1 STA of 32 bits    0x8001 gets the pixel, 0x8003 gets the start bit of the SPI port
;;
;; The program writes its own loop: one line of 96 pixels has 96 copies of the same code in
;; RAM. For each frame it writes the new steps into the operands of the 192 ADC.
;;
;; S1 (IRQ): other colors. S2 (NMI): turn the other way.
;;
;; Memory:
;;   0x0010  variables, see below
;;   0x0400  the code of one line, 96 x 31 bytes and RTS
;;   0x4000  texture, 64 lines of 256 pixels, RRRGGGBB. The first 3 pixels are the bytes of
;;           jmp 0xc000, because the program must start at 0x4000
;;   0xc000  this program and its tables

.65832

SPI_TX_0  equ 0x8001
SPI_CTL_0 equ 0x8003
SPI_DIV_0 equ 0x8005
PORT1     equ 0x800a     ; bit 0 LCD reset (0 = reset), bit 1 D/C, bit 2 CS (0 = on)
UART_TX   equ 0x800b
UART_CTL  equ 0x800d
SPI_TX_1  equ 0x800e
SPI_CTL_1 equ 0x8010
SPI_CS_1  equ 0x8011
SPI_DIV_1 equ 0x8012

;; Variables, 32 bits each, direct page. D is always 0. check.py reads FRAMES to TURN.
P       equ 0x13         ; the 2 bytes of the texture address. 0x10 to 0x14 are in use
FRAMES  equ 0x20         ; complete frames, decimal
ANGLE   equ 0x24         ; 16.16, 1024 = one turn
ZOOMING equ 0x28         ; 16.16, 512 = in and out one time
MID_U   equ 0x2c         ; the place of the texture in the middle of the LCD
MID_V   equ 0x30
COLORS  equ 0x34         ; + 1 for each press of S1
TURN    equ 0x38         ; + 1 for each press of S2
FILTER  equ 0x3c         ; 0x00020000 (SPI start) and the color bits that are always on

ZOOM    equ 0x40         ; texture pixels for each LCD pixel, x 256
COS     equ 0x44         ; cosine x ZOOM
SIN     equ 0x48
PIXEL_U equ 0x4c         ; step from one pixel to the next
PIXEL_V equ 0x50
LINE_U  equ 0x54         ; step from one line to the next
LINE_V  equ 0x58
START_U equ 0x5c         ; first pixel of the line
START_V equ 0x60
SUM_U   equ 0x64
LINE    equ 0x68
FACTOR  equ 0x6c
BITS    equ 0x70

STATUS  equ 0x0300       ; text of the frame counter
CODE    equ 0x0400       ; the code of one line
SIZE    equ 31           ; bytes for each pixel
STEP_V  equ 0x0403       ; the operand of the first ADC in it
STEP_U  equ 0x040f       ; of the second ADC
START   equ 0x0418       ; of the ORA

TURN_STEP equ 0x00052000 ; for each frame
ZOOM_STEP equ 0x00019999
MOVE_U    equ 0x00a00000
MOVE_V    equ 0x00c00000

.org 0x4000
.include "texture.inc"

.org 0xc000
  jmp begin

;; Tables and data are before the code that reads them (docs/naken-asm.md).
.include "tables.inc"

;; Set up the LCD, with one byte for each pixel (remap 0x32).
lcd_setup:
  .db 0xae, 0xa0, 0x32, 0xa1, 0x00, 0xa2, 0x00, 0xa4, 0xa8, 0x3f, 0xad, 0x8e, 0xb0, 0x0b
  .db 0xb1, 0x31, 0xb3, 0xf0, 0x8a, 0x64, 0x8b, 0x78, 0x8c, 0x64, 0xbb, 0x3a, 0xbe, 0x3e
  .db 0x87, 0x06, 0x81, 0x91, 0x82, 0x50, 0x83, 0x7d, 0xaf
lcd_setup_end:

;; The pointer of the LCD goes to the first pixel.
lcd_window:
  .db 0x15, 0, 95, 0x75, 0, 63
lcd_window_end:

lcd_text:
  .db "|-"
  .db "W65C832 ROTOZOOMER  "
  .db "96 x 64 pixels      "
  .db "28.6 frames / second"
  .db "S1 color    S2 turn ", 0

serial_text:
  .db 13, 10, "W65C832: a 6502 with 32 bit registers. It calculates this picture live.", 13, 10
  .db "Turn and zoom: only 2 additions of 32 bits for each pixel.", 13, 10
  .db "One 32 bit store writes the pixel and starts the SPI port of the LCD.", 13, 10
  .db "6144 pixels, 28.6 frames each second at 27 MHz. No multiplier, no division.", 13, 10
  .db "S1: other colors   S2: turn the other way", 13, 10, 10, 0

status_text:
  .db 13, "frame 00000000", 0
STATUS_SIZE equ 15

filters:                 ; SPI start, and: all colors, blue, red, green
  .dc32 0x00020000, 0x00020003, 0x000200e0, 0x0002001c

;; The code of one pixel. X = U and Y = V of the first pixel of the line. The two stores
;; overlap: only the top byte of each coordinate stays, V at P + 1 and U at P. So the bytes
;; of the memory do the shifts by 24 bits.
pixel:
  tya
  clc
  adc.l #0               ; V of this pixel. The program changes the operand
  sec                    ; V / 4 + 0x40000000: lines 0 to 63 are at 0x4000 to 0x7f00
  ror
  lsr
  sta P-2
  txa
  clc
  adc.l #0               ; U of this pixel
  sta P-3
  lda (P)                ; the pixel is in bits 7:0
  ora.l #0x00020000      ; bits 23:16 go to 0x8003: start
  sta SPI_TX_0
pixel_end:

begin:                   ; 6502 emulation, A, X and Y have 8 bits
  clc
  xce
  sec
  clv
  .db 0x42, 0xfb         ; xfe: 65832 mode with E8 = 1
  rep #0x30              ; A, X and Y have 32 bits
  ldx.l #0x01ff
  txs

  stz FRAMES
  stz COLORS
  stz TURN
  stz ANGLE
  lda.l #0x00800000      ; a middle size, and it goes to smaller letters
  sta ZOOMING
  lda.l #0x80000000      ; the middle of the texture
  sta MID_U
  sta MID_V
  cli

  ;; The code of the line: copy one pixel, then let MVN copy its own output 95 times.
  lda.l #SIZE-1
  ldx.l #pixel
  ldy.l #CODE
  .db 0x54               ; mvn with 32 bit X and Y
  lda.l #SIZE*95-1
  ldx.l #CODE
  ldy.l #CODE+SIZE
  .db 0x54

  sep #0x20              ; 8 bit A
  lda.b #0x60            ; rts
  sta CODE+SIZE*96
  stz SPI_DIV_0          ; the fastest SPI clock
  stz SPI_DIV_1

  ldx.l #0
copy_status:
  lda status_text,x
  sta STATUS,x
  inx
  cpx.l #STATUS_SIZE
  bne copy_status

  ldx.l #0
send_serial:
  lda serial_text,x
  beq serial_done
  jsr putc
  inx
  bra send_serial
serial_done:

  stz SPI_CS_1
  ldx.l #0
send_text:
  lda lcd_text,x
  beq text_done
  sta SPI_TX_1
  lda.b #2
  sta SPI_CTL_1
wait_text:
  lda SPI_CTL_1
  and.b #1
  bne wait_text
  inx
  bra send_text
text_done:
  lda.b #1
  sta SPI_CS_1

  stz PORT1              ; reset of the LCD
  ldx.l #1000
reset_time:
  dex
  bne reset_time
  lda.b #1
  sta PORT1
  ldx.l #1000
reset_end:
  dex
  bne reset_end
  ldx.l #0
send_setup:
  lda lcd_setup,x
  jsr lcd_command
  inx
  cpx.l #lcd_setup_end-lcd_setup
  bne send_setup
  rep #0x20

;; ---- One frame ----
frame:
  ;; An unaligned read gives the integer part of a 16.16 number, with no shift.
  lda ZOOMING+2
  and.l #511
  asl
  asl
  tax
  lda zooms,x
  sta ZOOM
  lda ANGLE+2
  and.l #1023
  asl
  asl
  tax
  phx
  lda sines+1024,x       ; cosine
  jsr times_zoom
  sta COS
  plx
  lda sines,x
  jsr times_zoom
  sta SIN

  ;; One pixel of the texture is 2^24 in U and 2^26 in V. COS and SIN have 2^22.
  asl
  asl
  eor.l #0xffffffff
  inc
  sta LINE_U             ; -4 SIN
  lda SIN
  asl
  asl
  asl
  asl
  sta PIXEL_V            ; 16 SIN
  lda COS
  asl
  asl
  sta PIXEL_U            ; 4 COS
  asl
  asl
  sta LINE_V             ; 16 COS

  ;; First pixel = middle - 48 pixels - 32 lines.
  lda PIXEL_U
  ldx LINE_U
  jsr to_corner
  clc
  adc MID_U
  sta START_U
  lda PIXEL_V
  ldx LINE_V
  jsr to_corner
  clc
  adc MID_V
  sta START_V

  ;; Write the steps and the color into the code of the line.
  lda COLORS
  and.l #3
  asl
  asl
  tax
  lda filters,x
  sta FILTER
  stz SUM_U
  ldx.l #0
  txy                    ; Y = V of the pixel
write_code:
  tya
  sta STEP_V,x
  clc
  adc PIXEL_V
  tay
  lda SUM_U
  sta STEP_U,x
  clc
  adc PIXEL_U
  sta SUM_U
  lda FILTER
  sta START,x
  txa
  clc
  adc.l #SIZE
  tax
  cpx.l #SIZE*96
  bne write_code

  ;; The digits of the frame counter.
  lda FRAMES
  sta BITS
  ldx.l #7
digits:
  lda BITS
  and.l #0x0f
  ora.l #0x30
  sep #0x20
  sta STATUS+7,x
  rep #0x20
  lsr BITS
  lsr BITS
  lsr BITS
  lsr BITS
  dex
  bpl digits

  sep #0x20
  ldx.l #0
send_window:
  lda lcd_window,x
  jsr lcd_command
  inx
  cpx.l #lcd_window_end-lcd_window
  bne send_window
  lda.b #3               ; D/C = 1: pixels
  sta PORT1
  rep #0x20

  ;; 64 lines. After each of the first lines, one character goes to the serial port. A line
  ;; takes much longer than a character, so nothing waits.
  stz LINE
next_line:
  ldx START_U
  ldy START_V
  jsr CODE
  txa
  clc
  adc LINE_U
  sta START_U
  tya
  clc
  adc LINE_V
  sta START_V
  ldx LINE
  cpx.l #STATUS_SIZE
  bcs no_character
  sep #0x20
  lda STATUS,x
  jsr putc
  rep #0x20
no_character:
  inx
  stx LINE
  cpx.l #64
  bne next_line

  sed                    ; 8 decimal digits in one ADC
  clc
  lda FRAMES
  adc.l #1
  cld
  sta FRAMES             ; check.py stops here

  ;; Move to the next frame.
  lda TURN
  lsr
  lda.l #TURN_STEP
  bcc turn
  lda.l #0-TURN_STEP
turn:
  clc
  adc ANGLE
  sta ANGLE
  lda ZOOMING
  clc
  adc.l #ZOOM_STEP
  sta ZOOMING
  lda MID_U
  clc
  adc.l #MOVE_U
  sta MID_U
  lda MID_V
  clc
  adc.l #MOVE_V
  sta MID_V
  jmp frame

;; A = A x ZOOM. ZOOM has 10 bits. A can be negative.
times_zoom:
  sta FACTOR
  lda ZOOM
  sta BITS
  lda.l #0
  ldx.l #10
times_bit:
  lsr BITS
  bcc times_next
  clc
  adc FACTOR
times_next:
  asl FACTOR
  dex
  bne times_bit
  rts

;; A = -48 A - 32 X
to_corner:
  stx FACTOR
  sta BITS
  asl
  clc
  adc BITS               ; 3 A
  asl
  asl
  asl
  sta BITS               ; 24 A
  lda FACTOR
  asl
  asl
  asl
  asl                    ; 16 X
  clc
  adc BITS
  asl                    ; 48 A + 32 X
  eor.l #0xffffffff
  inc
  rts

;; Send A (8 bits) as a command to the color LCD.
lcd_command:
  pha
wait_pixel:              ; the last pixel of the frame before
  lda SPI_CTL_0
  and.b #1
  bne wait_pixel
  lda.b #1               ; D/C = 0
  sta PORT1
  pla
  sta SPI_TX_0
  lda.b #2
  sta SPI_CTL_0
wait_command:
  lda SPI_CTL_0
  and.b #1
  bne wait_command
  rts

;; Send A (8 bits) to the serial port.
putc:
  pha
putc_wait:
  lda UART_CTL
  and.b #1
  bne putc_wait
  pla
  sta UART_TX
  rts

;; The handlers change no register. INC has the size of A of the program, both sizes are right.
irq_handler:
  inc COLORS
  rti
nmi_handler:
  inc TURN
none:
  rti

.org 0xffd4              ; 65832
  .dw none, none, none, nmi_handler, none, irq_handler
.org 0xffe4              ; 65816
  .dw none, none, none, nmi_handler, none, irq_handler
.org 0xfff4              ; 6502 emulation
  .dw none, none, none, nmi_handler, begin, irq_handler
