;; Endless zoom into the Mandelbrot set for the monitor design, on the color LCD of page 2.
;;
;; The program does not calculate the Mandelbrot set. make_tables.py did that on the PC and made the
;; texture. The program turns and zooms the texture live. The zoom has no end, because the set looks
;; the same again after each "step": a zoom of 1.3283 and a turn of 119.55 degrees. The texture is
;; one step.
;;
;; The texture has rows (the distance to the middle, logarithm) and columns (the angle). So a zoom is an
;; addition to the row, and a turn is an addition to the column. make_tables.py gives each place one
;; number from 0 to 16383, in such a way that ONE addition does both, and one AND does all edges.
;;
;; For each 2 pixels, the program does:
;;
;;   1 LDA of 32 bits    the numbers of 2 pixels, from the map
;;   1 ADC of 32 bits    zoom and turn, for both pixels
;;   1 AND of 32 bits    the edges of the texture, for both pixels
;;   1 STA of 32 bits    2 pointers of 16 bits
;; and then for each pixel:
;;   1 LDA of 32 bits    the texture byte
;;   1 AND, 1 ORA        the colors of S1, and the start bit
;;   1 STA of 32 bits    0x8001 gets the pixel, 0x8003 gets the start bit of the SPI port
;;
;; Near the middle a pixel covers a large part of a turn. There the program uses smaller textures: 5
;; levels, each has half of the rows and columns of the one before. A "run" is a row of pixels with
;; the same level.
;;
;; The map is only for the upper half of the LCD. The pixel on the other side of the middle has the same
;; distance and the opposite angle. So the program reads the map forward, then backward.
;;
;; No tearing: the color LCD has two pictures (remap 0xf2). The program sends one of them while the
;; screen shows the other one. See "Pictures without tearing" in docs/hdmi-monitor.md.
;;
;; S1 (IRQ): other colors. S2 (NMI): turn the other way. The zoom always goes in.
;;
;; Memory:
;;   0x0010  variables, see below
;;   0x0300  the text for the text LCD, and 0x0350 the line for the serial port
;;   0x4000  texture, level 0: 16384 bytes, RRRGGGBB. The monitor starts a program at 0x4000 if it has
;;           a byte there. This one has none, so it starts at 0xc000. The monitor writes 0 to 0x4000,
;;           and this pixel of the texture is black
;;   0xc000  this program, the small textures, the map and the text

.65832

SPI_TX_0  equ 0x8001
SPI_CTL_0 equ 0x8003
SPI_RX_0  equ 0x8004
SPI_DIV_0 equ 0x8005
PORT1     equ 0x800a     ; bit 0 LCD reset (0 = reset), bit 1 D/C, bit 2 CS (0 = on)
UART_TX   equ 0x800b
UART_CTL  equ 0x800d
SPI_TX_1  equ 0x800e
SPI_CTL_1 equ 0x8010
SPI_CS_1  equ 0x8011
SPI_DIV_1 equ 0x8012

;; Variables, 32 bits each, direct page. D is always 0. check.py reads ZOOMED to TURN.
P       equ 0x10         ; 2 pointers of 16 bits
ZOOMED  equ 0x20         ; the zoom since the start is 10^(ZOOMED / 1000). Decimal
STEPS   equ 0x24         ; the same in steps, 16.16
SPIN    equ 0x28         ; the turn. 2^32 = one turn
COLORS  equ 0x2c         ; + 1 for each press of S1
TURN    equ 0x30         ; + 1 for each press of S2

OFFSET  equ 0x34         ; for the level of this run: zoom and turn, two times
MASK    equ 0x38         ; and the size of the texture - 1, two times
END     equ 0x3c         ; the end of this run in the map
RUN     equ 0x40         ; its place in the list
PLACE   equ 0x44         ; keeps X
FILTER  equ 0x48         ; the color bits that stay
SERIAL  equ 0x4c         ; the next character for the serial port
ROW     equ 0x50         ; 16.16
COLUMN  equ 0x54         ; 16.16
FACTOR  equ 0x58
BITS    equ 0x5c
PART    equ 0x60
OFFSETS equ 0x64         ; OFFSET for each level. 0x64 to 0x79 are in use

TEXT    equ 0x0300       ; the 80 characters of the text LCD
NUMBER  equ 0x031c       ; the digits in it: 5, a point, 3
SERIAL_TEXT equ 0x0350   ; a return, and a copy of the second line
SERIAL_SIZE equ 18
TEXTURE equ 0x4000

.org 0x4001
.include "texture.inc"

.org 0xc000
  jmp begin

;; Tables and data are before the code that reads them (docs/naken-asm.md).
.include "tables.inc"

textures:
  .dc32 TEXTURE, texture_1, texture_2, texture_3, texture_4

;; Set up the LCD: one picture, one byte for each pixel (remap 0x32).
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
  .db "MANDELBROT ROTOZOOM "
  .db "zoom 10^00000.000   "
  .db "30.4 pictures/second"
  .db "S1 color    S2 turn "
  .db 13, "zoom 10^00000.000", 0, 0
TEXT_SIZE equ 100

serial_text:
  .db 13, 10, "The Mandelbrot set turns and zooms in. The zoom never ends.", 13, 10
  .db "The PC made the texture. The CPU does NOT calculate the set here.", 13, 10
  .db "The CPU turns and zooms the texture live, 30.4 pictures each second.", 13, 10
  .db "Why no end: deep in the set, at this place, it looks the same again after", 13, 10
  .db "a zoom of 1.3283 and a turn of 119.55 degrees. The texture is one such step.", 13, 10
  .db "One addition of 32 bits does zoom and turn for 2 pixels.", 13, 10
  .db "S1: other colors   S2: turn the other way", 13, 10, 10, 0

logs:                    ; ROWS of the 5 levels: 2^5, 2^4, ...
  .dc32 5, 4, 3, 2, 1

filters:                 ; all colors, no blue, no red, no green
  .dc32 0xff, 0xfc, 0x1f, 0xe3

begin:                   ; 6502 emulation, A, X and Y have 8 bits
  clc
  xce
  sec
  clv
  .db 0x42, 0xfb         ; xfe: 65832 mode with E8 = 1
  rep #0x30              ; A, X and Y have 32 bits
  ldx.l #0x01ff
  txs

  stz ZOOMED
  stz STEPS
  stz SPIN
  stz COLORS
  stz TURN
  cli

  ldx.l #TEXT_SIZE-4
copy_text:
  lda lcd_text,x
  sta TEXT,x
  dex
  dex
  dex
  dex
  bpl copy_text

  sep #0x20              ; 8 bit A
  stz SPI_DIV_0          ; the fastest SPI clock
  stz SPI_DIV_1
  stz SPI_CS_1

  ldx.l #0
send_serial:
  lda serial_text,x
  beq serial_done
putc_wait:
  lda UART_CTL
  and.b #1
  bne putc_wait
  lda serial_text,x
  sta UART_TX
  inx
  bra send_serial
serial_done:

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
  jsr lcd_send
  inx
  cpx.l #lcd_setup_end-lcd_setup
  bne send_setup

  ;; The LCD keeps the picture of the program before. Make it black. Then change to the mode with
  ;; two pictures: both are black.
  lda.b #3               ; D/C = 1: pixels
  sta PORT1
  ldx.l #6144
clear:
  lda.b #0
  jsr lcd_send
  dex
  bne clear
  lda.b #1               ; D/C = 0: commands
  sta PORT1
  lda.b #0xa0
  jsr lcd_send
  lda.b #0xf2
  jsr lcd_send
  rep #0x20

;; ---- One picture ----
picture:
  lda COLORS
  and.l #3
  asl
  asl
  tax
  lda filters,x
  sta FILTER

  ;; For each level, the number of rows and columns that the picture moved, as one number. The step
  ;; that is not complete counts: one step is all rows forward and SHIFT columns back.
  ;; ROW and COLUMN have 16 bits after the point.
  lda STEPS
  and.l #0xffff
  asl
  asl
  asl
  asl
  asl
  sta ROW                ; x 32 rows
  lda SPIN
  lsr
  lsr
  lsr
  lsr
  lsr
  lsr
  lsr
  sta COLUMN             ; x 512 columns
  ldx.l #0
level:
  lda STEPS
  and.l #0xffff
  jsr times_shift
  eor.l #0xffffffff
  sec
  adc COLUMN             ; COLUMN - part of the step x SHIFT
  sta BITS
  lda BITS+2             ; an unaligned read gives the integer part, with no shift
  ldy logs,x
times_rows:
  asl
  dey
  bne times_rows
  sta PART
  lda ROW+2
  and.l #0xffff
  jsr times_shift
  clc
  adc PART               ; SHIFT x row + ROWS x column
  and.l #0xffff
  and masks,x
  sta OFFSETS,x          ; two stores that overlap: the number for both pixels
  sta OFFSETS+2,x
  lsr ROW                ; the next level has half of the rows and columns
  lsr COLUMN
  inx
  inx
  inx
  inx
  cpx.l #20
  bne level

  ;; The digits of the zoom.
  lda ZOOMED
  sta BITS
  ldx.l #8
digits:
  lda BITS
  and.l #0x0f
  ora.l #0x30
  sep #0x20
  sta NUMBER,x
  sta SERIAL_TEXT+9,x
  rep #0x20
  lsr BITS
  lsr BITS
  lsr BITS
  lsr BITS
  dex
  cpx.l #5               ; the point
  bne no_point
  dex
no_point:
  txa                    ; sets N
  bpl digits

  ;; All 80 characters of the text LCD. After the last one, the LCD goes back to the first place.
  sep #0x20
  ldx.l #0
send_text:
  lda TEXT,x
  sta SPI_TX_1
  lda.b #2
  sta SPI_CTL_1
wait_text:
  lda SPI_CTL_1
  and.b #1
  bne wait_text
  inx
  cpx.l #80
  bne send_text

  ;; The picture before this one is sent. Wait until it is on the screen. The pixels that come
  ;; before that are lost. To ask, send a byte with CS = 1: the answer is 0xff when it is there.
last_pixel:              ; CS = 1 stops a byte that is not complete
  lda SPI_CTL_0
  and.b #1
  bne last_pixel
  lda.b #5               ; CS = 1
  sta PORT1
not_shown:
  lda.b #0
  jsr lcd_send
  lda SPI_RX_0
  cmp.b #0xff
  bne not_shown

  lda.b #1               ; CS = 0, D/C = 0: commands
  sta PORT1
  ldx.l #0
send_window:
  lda lcd_window,x
  jsr lcd_send
  inx
  cpx.l #lcd_window_end-lcd_window
  bne send_window
  lda.b #3               ; D/C = 1: pixels
  sta PORT1
  rep #0x20

  ;; The upper half: the map forward. After each of the first runs, one character can go to the
  ;; serial port.
  stz SERIAL
  stz PLACE
  ldx.l #0
upper_run:
  stx RUN
  lda runs,x
  jsr start_run
  clc
upper:
  lda map,x
  adc OFFSET             ; C is 0 here, and stays 0: the numbers have only 14 of 16 bits
  and MASK
  sta P                  ; one store, two pointers
  lda (P),y              ; the pixel is in bits 7:0
  and FILTER
  ora.l #0x00020000      ; bits 23:16 go to 0x8003: start
  sta SPI_TX_0
  lda (P+2),y
  and FILTER
  ora.l #0x00020000
  sta SPI_TX_0
  lda map+4,x
  adc OFFSET
  and MASK
  sta P
  lda (P),y
  and FILTER
  ora.l #0x00020000
  sta SPI_TX_0
  lda (P+2),y
  and FILTER
  ora.l #0x00020000
  sta SPI_TX_0
  txa
  adc.l #8
  tax
  cpx END                ; C = 0 if X is smaller
  bne upper
  stx PLACE
  jsr serial_character
  ldx RUN
  inx
  inx
  inx
  inx
  cpx.l #runs_end-runs
  bne upper_run

  ;; The lower half is the upper half after a half turn.
  ldx.l #16
half_turn:
  lda OFFSETS,x          ; this read is right for all levels, also the last one
  eor halves,x
  sta OFFSETS,x
  dex
  dex
  dex
  dex
  bpl half_turn

  ;; The map backward. The end of a run is the end of the run before it in the list.
  ldx.l #runs_end-runs-4
lower_run:
  stx RUN
  lda runs-4,x
  jsr start_run
lower:
  clc
  lda map-4,x
  adc OFFSET
  and MASK
  sta P
  lda (P+2),y
  and FILTER
  ora.l #0x00020000
  sta SPI_TX_0
  lda (P),y
  and FILTER
  ora.l #0x00020000
  sta SPI_TX_0
  lda map-8,x
  adc OFFSET
  and MASK
  sta P
  lda (P+2),y
  and FILTER
  ora.l #0x00020000
  sta SPI_TX_0
  lda (P),y
  and FILTER
  ora.l #0x00020000
  sta SPI_TX_0
  txa
  adc.l #0-8
  tax
  cpx END
  bne lower
  stx PLACE
  jsr serial_character
  ldx RUN
  dex
  dex
  dex
  dex
  bpl lower_run

  ;; Move to the next picture.
  lda TURN
  lsr
  lda.l #SPIN_LEFT
  bcc turn
  lda.l #SPIN_RIGHT
turn:
  clc
  adc SPIN
  sta SPIN
  lda STEPS
  clc
  adc.l #ZOOM_STEP
  sta STEPS
  sed                    ; 8 decimal digits in one ADC
  clc
  lda ZOOMED
  adc.l #6
  cld
  sta ZOOMED             ; check.py stops here
  jmp picture

;; Start a run. A = END in bits 15:0, X = the place in the list of runs. Gives X = the place in the map.
start_run:
  and.l #0xffff
  sta END
  lda runs+2,x           ; an unaligned read gives the level x 4
  and.l #0xff
  tax
  lda OFFSETS,x
  sta OFFSET
  lda masks,x
  sta MASK
  ldy textures,x
  ldx PLACE
  rts

;; Send the next character of the second line of the text, if the serial port is free.
serial_character:
  ldx SERIAL
  cpx.l #SERIAL_SIZE
  bcs serial_end
  sep #0x20
  lda UART_CTL
  and.b #1
  bne serial_busy
  lda SERIAL_TEXT,x
  sta UART_TX
  inx
  stx SERIAL
serial_busy:
  rep #0x20
serial_end:
  rts

;; A = A x SHIFT of the level X.
times_shift:
  sta FACTOR
  lda shifts,x
  sta BITS
  lda.l #0
times_bit:
  lsr BITS
  bcc times_next
  clc
  adc FACTOR
times_next:
  asl FACTOR
  ldy BITS
  bne times_bit
  rts

;; Send A (8 bits) on the SPI port of the color LCD, and wait for the end of the byte.
lcd_send:
  sta SPI_TX_0
  lda.b #2
  sta SPI_CTL_0
wait_byte:
  lda SPI_CTL_0
  and.b #1
  bne wait_byte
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
