;; Deep Mandelbrot, 16 against 32 bits. For the monitor design, page 2.
;;
;; The color LCD shows the same place of the Mandelbrot set two times. The left half is
;; calculated with 16 bit registers and numbers (2 bits and 14 bits of fraction), the right half
;; with 32 bit registers and numbers (2 bits and 30 bits of fraction). The method is the same, and
;; both halves round to the nearest number. XFE changes the size of A two times for each pixel.
;;
;; For each pixel: z = c, then z = z * z + c until |z| >= 2 or 128 passes. One pass has 3 squares:
;;   re' = re^2 - im^2 + c_re        2 |re im| = re^2 + im^2 - (|re| - |im|)^2
;; There is no multiplier. A square comes from tables of the squares of its digits.
;;
;; The flags find |z| >= 2: C after re^2 + im^2, or V after an addition. A compare is necessary only
;; when bit 31 (or 15) of 2 |re im| is 1. This is rare.
;;
;; S1 (IRQ): other colors. S2 (NMI): the picture stays, or goes on.
;;
;; Memory:
;;   0x0010  variables, see below
;;   0x0800  the number of passes for each pixel, 96 x 64 bytes. 0 = not calculated, 128 = no end
;;   0x4000  squares of 0 to 3070
;;   0x7000  table for the middle digit
;;   0xc000  this program
;;   0xd000  table for the high digit
;;   0xf000  tables for 16 bits, colors, pictures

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

;; Variables, direct page. D is always 0.
ZR      equ 0x10         ; z
ZI      equ 0x14
CR      equ 0x18         ; c, 2.30. The 16 bit code reads only the high half, at CR + 2
CI      equ 0x1c
COUNT   equ 0x20         ; passes that are left
R2      equ 0x24
I2      equ 0x28
M       equ 0x2c
P       equ 0x30
SUM     equ 0x34
PA      equ 0x38         ; pointer to the square of the high digit
T       equ 0x3c         ; 4 bytes, then a 0
AR      equ 0x44         ; |re|, 4 bytes, then 1 and 0: they make the 0x4000 of the table address
AI      equ 0x4c
AD      equ 0x54
V       equ 0x5c         ; 2 bytes, then 0x78 and 0: they make the 0xf000 of the table address

COLORS  equ 0x60         ; + 1 for each press of S1
HOLD    equ 0x64         ; + 1 for each press of S2
PICTURE equ 0x68         ; 0 to 11. check.py reads and writes PICTURE and WAIT
WAIT    equ 0x6c         ; time that the picture stays
READY   equ 0x70         ; 1 = the picture is complete
DIFFER  equ 0x74         ; pixels where the halves are not the same, decimal

COLORS_NOW equ 0x78      ; the colors on the LCD
HOLD_NOW   equ 0x7c      ; the text on the text LCD
PALETTE equ 0x80         ; address of the 33 colors
RECORD  equ 0x84         ; address of the numbers of this picture
FIRST_R equ 0x88         ; c of the first pixel
FIRST_I equ 0x8c
STEP    equ 0x90         ; from pixel to pixel, times SIZE
SIZE    equ 0x94         ; 8, 4, 2, 1: size of the blocks
SX      equ 0x98         ; place of the pixel: 0 to 47, 0 to 63
SY      equ 0x9c
ROW     equ 0xa0         ; address of the counts of this line
PASSES  equ 0xa4         ; result for one pixel
PX      equ 0xa8         ; column on the LCD
LEFT    equ 0xac
LINES   equ 0xb0
COLOR   equ 0xb4
LAST    equ 0xb8
CR_NOW  equ 0xbc
CI_NOW  equ 0xc0

COUNTS  equ 0x0800
MAX     equ 128
PIXELS  equ 6144
SQUARES equ 0x4000

.include "tables.inc"

.org 0xc000
  jmp begin

;; Set up the LCD, 16 bits for each pixel.
lcd_setup:
  .db 0xae, 0xa0, 0x72, 0xa1, 0x00, 0xa2, 0x00, 0xa4, 0xa8, 0x3f, 0xad, 0x8e, 0xb0, 0x0b
  .db 0xb1, 0x31, 0xb3, 0xf0, 0x8a, 0x64, 0x8b, 0x78, 0x8c, 0x64, 0xbb, 0x3a, 0xbe, 0x3e
  .db 0x87, 0x06, 0x81, 0x91, 0x82, 0x50, 0x83, 0x7d, 0xaf
lcd_setup_end:

;; Lines of 20 characters.
strings:
  .db "ZOOM x 1            "    ; 0 to 14: bits of the zoom
  .db "                    "
  .db "                    "
  .db "ZOOM x 8            "
  .db "                    "
  .db "                    "
  .db "ZOOM x 64           "
  .db "                    "
  .db "                    "
  .db "ZOOM x 512          "
  .db "                    "
  .db "                    "
  .db "ZOOM x 4096         "
  .db "ZOOM x 8192         "
  .db "ZOOM x 16384        "
  .db "LEFT  16 BIT: GOOD  "    ; 15
  .db "LEFT  16 BIT: ERRORS"
  .db "LEFT  16 BIT: BLOCKS"
  .db "RIGHT 32 BIT: SHARP "    ; 18
  .db "LEFT  16 BIT NUMBERS"
  .db "RIGHT 32 BIT NUMBERS"
  .db "DRAWING    S2 = HOLD"    ; 21
  .db "DRAWING, THEN HOLD  "
  .db "S1 COLOR  S2 HOLD   "    ; 23
  .db "S1 COLOR  S2 GO ON  "
LEFT_TEXT   equ 15
RIGHT_TEXT  equ 18
LEFT_NAME   equ 19
RIGHT_NAME  equ 20
DRAW_TEXT   equ 21
BUTTON_TEXT equ 23

title_text:              ; 12 clears the text
  .db 12
  .db "The same place of the Mandelbrot set two times. Left: 16 bits. Right: 32 bits.", 13, 10
  .db "16 bits: steps of 1/16384. Some pixels are wrong, from zoom 512 more than 5 %.", 13, 10
  .db "One pass of the loop: 16 bits about 900 clocks, 32 bits about 1470 clocks.", 13, 10
  .db 0
drawing_text:
  .db "drawing both halves: large blocks first, then finer", 0
differ_text:
  .db "the halves differ at ", 0
of_text:
  .db " of 3072 pixels           ", 13, 10, 0

;; ---- The two inner loops ----

;; A = x * x / 2^30 for x = A. x is also in the variable. 32 bits.
;; x = a * 2^20 + b * 2^10 + c. The addresses need 4 a, 4 b and 4 c.
.macro SQUARE_32(var)
  and.l #0x3ff
  asl
  asl
  tay                    ; 4 c
  lda var+2              ; the byte after the variable is 1: this gives 0x4000
  lsr
  lsr
  and.l #0x5ffc
  sta PA                 ; address of a^2
  tax
  lda (PA),y             ; (a + c)^2
  sec
  sbc SQUARES,y          ; - c^2 = a^2 + 2ac
  sta T
  lda T+1                ; / 256 with no shift
  lsr
  lsr
  adc high_digit-0x4000,x ; C has the last bit: this rounds
  sta SUM
  lda var+1
  and.l #0x0ffc
  tay                    ; 4 b
  lda (PA),y             ; (a + b)^2
  sec
  sbc middle_digit,y     ; C is 1 after this
  adc SUM
.endm

;; A = x * x / 2^14 for x = A, to the nearest number. 16 bits.
;; x = a * 2^7 + b. The addresses need 2 a and 2 b.
.macro SQUARE_16
  asl
  sta V
  and.w #0x00ff
  tay                    ; 2 b
  lda V+1                ; a. The byte after V gives the 0xf000
  asl
  sta PA                 ; address of a^2
  tax
  lda (PA),y             ; (a + b)^2
  sec
  sbc 0,x                ; - a^2
  sec                    ; (a + b)^2 can have a bit 16 that is lost here
  sbc low_digit_16,y     ; - b^2 = 2ab. The table also rounds
  xba                    ; / 128
  asl
  adc.w #0
  and.w #0x01ff
  clc
  adc 0,x                ; + a^2
.endm

;; The number of passes for c = CR, CI with 32 bits. A, X and Y have 32 bits.
mandelbrot_32:
  lda CR
  sta ZR
  lda CI
  sta ZI
  lda.l #MAX-1
  sta COUNT
pass_32:
  lda ZR
  bpl re_32
  eor.l #0xffffffff
  inc
  bpl re_32
  jmp escape             ; only -2
re_32:
  sta AR
  SQUARE_32(AR)
  sta R2
  lda ZI
  bpl im_32
  eor.l #0xffffffff
  inc
  bpl im_32
  jmp escape
im_32:
  sta AI
  SQUARE_32(AI)
  sta I2
  clc
  adc R2
  bcc inside_32
  jmp escape             ; re^2 + im^2 >= 4
inside_32:
  sta M
  lda AR
  sec
  sbc AI
  bcs difference_32
  eor.l #0xffffffff
  inc
difference_32:
  sta AD
  SQUARE_32(AD)
  eor.l #0xffffffff
  sec
  adc M                  ; 2 |re im|
  bmi large_32
small_32:
  tay
  lda ZR
  eor ZI
  bmi minus_32
  tya
  clc
  adc CI
  bvs over_32
  sta ZI
next_re_32:
  lda R2                 ; R2 and I2 have no sign: 0 to 4
  sec
  sbc I2
  bcc negative_32
  bmi far_32
  clc
  adc CR
  bvs over_32
next_32:
  sta ZR
  dec COUNT
  beq escape_32
  jmp pass_32
negative_32:
  bpl far_32
  adc CR
  bvc next_32
  bra over_32
minus_32:
  sty P
  lda CI
  sec
  sbc P
  bvs over_32
  sta ZI
  bra next_re_32
far_32:                  ; re^2 - im^2 is outside of -2 to 2. c can bring it back
  clc
  adc CR
  bvs next_32
over_32:
  dec COUNT              ; the next z is outside
escape_32:
  jmp escape
large_32:                ; bit 31 is 1: a number from 2 to 4, or a little less than 0
  cmp.l #0xfffffff0
  bcs small_32
  tay
  lda ZR
  eor ZI
  bmi large_minus_32
  tya
  clc
  adc CI
  bvc over_32
  sta ZI
  bra next_re_32
large_minus_32:
  sty P
  lda CI
  sec
  sbc P
  bvc over_32
  sta ZI
  bra next_re_32

escape:
  lda.l #MAX
  sec
  sbc COUNT
  sta PASSES
  rts

;; The same with 16 bits. A has 16 bits, X and Y have 32 bits. Bits 31 to 16 of A are 0.
mandelbrot_16:
  lda CR+2
  sta ZR
  lda CI+2
  sta ZI
  lda.w #MAX-1
  sta COUNT
pass_16:
  lda ZR
  bpl re_16
  eor.w #0xffff
  inc
  bpl re_16
  rts                    ; only -2
re_16:
  sta AR
  SQUARE_16
  sta R2
  lda ZI
  bpl im_16
  eor.w #0xffff
  inc
  bpl im_16
  rts
im_16:
  sta AI
  SQUARE_16
  sta I2
  clc
  adc R2
  bcc inside_16
  rts                    ; re^2 + im^2 >= 4
inside_16:
  sta M
  lda AR
  sec
  sbc AI
  bcs difference_16
  eor.w #0xffff
  inc
difference_16:
  SQUARE_16
  eor.w #0xffff
  sec
  adc M
  bmi large_16
small_16:
  tay
  lda ZR
  eor ZI
  bmi minus_16
  tya
  clc
  adc CI+2
  bvs over_16
  sta ZI
next_re_16:
  lda R2                 ; R2 and I2 have no sign: 0 to 4
  sec
  sbc I2
  bcc negative_16
  bmi far_16
  clc
  adc CR+2
  bvs over_16
next_16:
  sta ZR
  dec COUNT
  beq escape_16
  jmp pass_16
negative_16:
  bpl far_16
  adc CR+2
  bvc next_16
  bra over_16
minus_16:
  sty P
  lda CI+2
  sec
  sbc P
  bvs over_16
  sta ZI
  bra next_re_16
far_16:
  clc
  adc CR+2
  bvs next_16
over_16:
  dec COUNT
escape_16:
  rts
large_16:
  cmp.w #0xfff0
  bcs small_16
  tay
  lda ZR
  eor ZI
  bmi large_minus_16
  tya
  clc
  adc CI+2
  bvc over_16
  sta ZI
  bra next_re_16
large_minus_16:
  sty P
  lda CI+2
  sec
  sbc P
  bvc over_16
  sta ZI
  bra next_re_16

;; ---- Start ----

begin:                   ; 6502 emulation, A, X and Y have 8 bits
  clc
  xce
  sec
  clv
  .db 0x42, 0xfb         ; xfe: 65832 mode with E8 = 1
  rep #0x30              ; A, X and Y have 32 bits
  ldx.l #0x01ff
  txs

  stz COLORS
  stz HOLD
  stz PICTURE
  stz T+4
  lda.l #1
  sta AR+4
  sta AI+4
  sta AD+4
  lda.l #0x00780000
  sta V
  cli

  sep #0x20              ; 8 bit A
  stz SPI_DIV_0          ; the fastest SPI clock
  stz SPI_DIV_1
  stz SPI_CS_1
  lda.b #'|'             ; clear the text LCD
  jsr text_lcd
  lda.b #'-'
  jsr text_lcd
  stz PORT1              ; reset of the color LCD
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

;; ---- One picture ----
picture:
  stz READY
  lda COLORS             ; all of the LCD black
  sta COLORS_NOW
  ldx.l #PIXELS-4
clear:
  stz COUNTS,x
  dex
  dex
  dex
  dex
  bpl clear
  jsr draw_all

  lda PICTURE
  asl
  asl
  asl
  asl
  asl
  clc
  adc.l #pictures
  sta RECORD
  tax
  lda 0,x
  sta FIRST_R
  lda 4,x
  sta FIRST_I
  lda 8,x
  asl
  asl
  asl
  sta STEP
  lda 12,x
  sta WAIT
  jsr text_screen

  lda PICTURE            ; the title comes before the pictures 0 and 6
  beq title
  cmp.l #6
  bne no_title
title:
  ldx.l #title_text
  jsr print
no_title:
  jsr print_zoom
  ldx.l #drawing_text
  jsr print

  ;; Blocks of 8 x 8, then 4 x 4, 2 x 2 and 1 x 1 pixels. No pixel is calculated again.
  lda.l #8
  sta SIZE
next_size:
  stz SY
  lda.l #COUNTS
  sta ROW
  lda FIRST_I
  sta CI_NOW
next_row:
  stz SX
  lda FIRST_R
  sta CR_NOW
next_pixel:
  lda SIZE
  cmp.l #8
  beq calculate
  lda SX
  ora SY
  and SIZE
  beq skip               ; the larger block has this pixel
calculate:
  jsr buttons
  lda CR_NOW             ; c for 16 bits: the nearest number, not the lower one
  clc
  adc.l #0x8000
  sta CR
  lda CI_NOW
  clc
  adc.l #0x8000
  sta CI
  lda.l #0               ; 16 bit registers: E8 = 0
  clc
  clv
  .db 0x42, 0xfb         ; xfe
  jsr mandelbrot_16
  sec                    ; 32 bit registers: E8 = 1
  clv
  .db 0x42, 0xfb         ; xfe
  lda COUNT
  and.l #0xffff
  sta COUNT
  jsr escape
  lda SX
  jsr block
  lda CR_NOW             ; c for 32 bits
  sta CR
  lda CI_NOW
  sta CI
  jsr mandelbrot_32
  lda SX
  clc
  adc.l #48
  jsr block
skip:
  lda CR_NOW
  clc
  adc STEP
  sta CR_NOW
  lda SX
  clc
  adc SIZE
  sta SX
  cmp.l #48
  bcc next_pixel
  ldx SIZE               ; the next line
line_address:
  lda ROW
  clc
  adc.l #96
  sta ROW
  dex
  bne line_address
  lda CI_NOW
  clc
  adc STEP
  sta CI_NOW
  lda SY
  clc
  adc SIZE
  sta SY
  cmp.l #64
  bcs size_done
  jmp next_row
size_done:
  lsr STEP
  lsr SIZE
  beq complete
  jmp next_size

;; The picture is complete. Count the pixels that differ, with a decimal ADC.
complete:
  stz DIFFER
  stz SY
  ldx.l #COUNTS
compare_row:
  ldy.l #48
compare:
  sep #0x20
  lda 0,x
  cmp 48,x
  rep #0x20
  beq same
  sed
  lda DIFFER
  clc
  adc.l #1
  sta DIFFER
  cld
same:
  inx
  dey
  bne compare
  txa
  clc
  adc.l #48
  tax
  cpx.l #COUNTS+PIXELS
  bcc compare_row

  lda.l #13
  jsr putc
  jsr print_zoom
  ldx.l #differ_text
  jsr print
  lda DIFFER
  jsr print_digits
  ldx.l #of_text
  jsr print
  lda.l #1
  sta READY
  jsr text_screen

;; Wait. S2 stops the time. When S2 lets it go on, the next picture comes.
waiting:
  lda HOLD_NOW
  pha
  jsr buttons
  pla
  cmp HOLD_NOW
  beq no_change
  lda HOLD_NOW
  lsr
  bcc go_on
no_change:
  lda HOLD_NOW
  lsr
  bcs waiting
  dec WAIT
  bne waiting
go_on:
  lda PICTURE
  inc
  cmp.l #12
  bcc set_picture
  lda.l #0
set_picture:
  sta PICTURE
  jmp picture

;; ---- Parts ----

;; Look at the presses of S1 and S2. Draw the LCD again if they changed something.
buttons:
  lda COLORS
  cmp COLORS_NOW
  beq same_colors
  sta COLORS_NOW
  jsr draw_all
same_colors:
  lda HOLD
  cmp HOLD_NOW
  beq same_hold
  jsr text_screen
same_hold:
  rts

;; X = address of the color for the count in A.
color_address:
  and.l #0xff
  beq black
  cmp.l #MAX
  beq black
  and.l #31
  asl
  asl
  asl
  clc
  adc PALETTE
  tax
  rts
black:
  lda PALETTE
  clc
  adc.l #32*8
  tax
  rts

;; The LCD from the counts.
draw_all:
  lda COLORS_NOW
  and.l #3
  tax
  lda.l #colors
  cpx.l #0
  beq palette_found
next_palette:
  clc
  adc.l #33*8
  dex
  bne next_palette
palette_found:
  sta PALETTE
  sep #0x20
  lda.b #0x15
  jsr lcd_command
  lda.b #0
  jsr lcd_command
  lda.b #95
  jsr lcd_command
  lda.b #0x75
  jsr lcd_command
  lda.b #0
  jsr lcd_command
  lda.b #63
  jsr lcd_command
  lda.b #3               ; D/C = 1: pixels
  sta PORT1
  rep #0x20
  ldy.l #0
draw_pixel:
  lda COUNTS,y
  jsr color_address
  lda 0,x                ; one 32 bit store: the byte to 0x8001 and the start to 0x8003
  sta SPI_TX_0
  lda 4,x
  sta SPI_TX_0
  iny
  cpy.l #PIXELS
  bne draw_pixel
  rts

;; Write PASSES to a block of SIZE x SIZE counts and pixels. A = column.
block:
  sta PX
  clc
  adc SIZE
  dec
  sta LAST
  lda SIZE
  sta LINES
  lda ROW
  clc
  adc PX
  tax
block_line:
  ldy SIZE
  sep #0x20
  lda PASSES
block_count:
  sta 0,x
  inx
  dey
  bne block_count
  rep #0x20
  txa
  clc
  adc.l #96
  sec
  sbc SIZE
  tax
  dec LINES
  bne block_line

  sep #0x20
  lda.b #0x15
  jsr lcd_command
  lda PX
  jsr lcd_command
  lda LAST
  jsr lcd_command
  lda.b #0x75
  jsr lcd_command
  lda SY
  jsr lcd_command
  lda SY
  clc
  adc SIZE
  dec
  jsr lcd_command
  lda.b #3
  sta PORT1
  rep #0x20
  lda PASSES
  jsr color_address
  ldy SIZE
  tya
block_pixels:            ; SIZE x SIZE pixels
  pha
  ldy SIZE
block_pixel:
  lda 0,x
  sta SPI_TX_0
  lda 4,x
  sta SPI_TX_0
  dey
  bne block_pixel
  pla
  dec
  bne block_pixels
  rts

;; The 4 lines of the text LCD.
text_screen:
  lda HOLD
  sta HOLD_NOW
  ldx RECORD
  lda 16,x
  jsr text_line
  lda READY
  beq drawing_screen
  ldx RECORD
  lda 20,x
  clc
  adc.l #LEFT_TEXT
  jsr text_line
  lda.l #RIGHT_TEXT
  jsr text_line
  lda.l #BUTTON_TEXT
  bra last_line
drawing_screen:
  lda.l #LEFT_NAME
  jsr text_line
  lda.l #RIGHT_NAME
  jsr text_line
  lda.l #DRAW_TEXT
last_line:
  pha
  lda HOLD_NOW
  lsr
  pla
  adc.l #0               ; the next line if the picture stays
  jmp text_line

;; Send line A of the strings to the text LCD.
text_line:
  jsr string_address
  sep #0x20
text_character:
  lda 0,x
  jsr text_lcd
  inx
  dey
  bne text_character
  rep #0x20
  rts

;; X = strings + 20 A, Y = 20
string_address:
  asl
  asl
  sta T
  asl
  asl
  clc
  adc T
  adc.l #strings
  tax
  ldy.l #20
  rts

;; Send the name of the zoom to the serial port.
print_zoom:
  ldx RECORD
  lda 16,x
  jsr string_address
print_character:
  lda 0,x
  jsr putc
  inx
  dey
  bne print_character
  rts

;; Send the text at X, up to its 0, to the serial port.
print:
  lda 0,x
  and.l #0xff
  beq print_end
  jsr putc
  inx
  bra print
print_end:
  rts

;; Send the 4 decimal digits of A.
print_digits:
  xba
  jsr print_two
  xba
print_two:
  pha
  lsr
  lsr
  lsr
  lsr
  jsr print_digit
  pla
print_digit:
  pha
  and.l #0x0f
  ora.l #0x30
  jsr putc
  pla
  rts

;; Send the low byte of A to the serial port. A has 32 bits.
putc:
  php
  sep #0x20
  pha
putc_wait:
  lda UART_CTL
  and.b #1
  bne putc_wait
  pla
  sta UART_TX
  plp
  rts

;; Send A (8 bits) as a command to the color LCD.
lcd_command:
  pha
wait_pixel:              ; the last pixel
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

;; Send A (8 bits) to the text LCD.
text_lcd:
  sta SPI_TX_1
  lda.b #2
  sta SPI_CTL_1
wait_text:
  lda SPI_CTL_1
  and.b #1
  bne wait_text
  rts

;; The handlers change no register. INC has the size of A of the program. With 8 or 16 bits it
;; loses the carry, but the program uses only the lowest bits and compares for a change.
irq_handler:
  inc COLORS
  rti
nmi_handler:
  inc HOLD
none:
  rti

.org 0xffd4              ; 65832
  .dw none, none, none, nmi_handler, none, irq_handler
.org 0xffe4              ; 65816
  .dw none, none, none, nmi_handler, none, irq_handler
.org 0xfff4              ; 6502 emulation
  .dw none, none, none, nmi_handler, begin, irq_handler
