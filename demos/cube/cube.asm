;; A cube of 1016 points and a ring of 1024 points turn around 3 axes, with perspective, on the color LCD of page 2.
;;
;; Two methods make the same picture, so you can compare their speed. S1 changes the method:
;;
;;   Math unit    The CPU writes one number of 32 bits for a point and reads one back. While the unit calculates the next
;;                point, the CPU draws this one. See draw_unit. The program of the unit is in turn.math
;;   CPU alone    No multiplication at all, see draw_cpu:
;;     Matrix       A product of a sine and a cosine is half of a sum of two sines: sin a cos b = (sin(a+b) + sin(a-b)) / 2.
;;                  So all 9 numbers of the matrix are sums of sines from a table
;;     Turn         A coordinate has 4 digits, each is -3, -1, 1 or 3. One digit of x, y and z together: 64 cases. For each
;;                  digit, the program adds these 64 sums before the points. Then a point needs 4 loads and 3 additions for
;;                  the depth, and the same for column and row together: both are in one number of 32 bits
;;     Perspective  A division is a subtraction of logarithms. Two tables: logarithm, and back to a pixel
;;
;; Both methods read the same 4 bytes for a point. The places are equal, or in the next pixel.
;;
;; The picture is made in RAM, only the columns 16 to 79. The objects never leave them. Nearer things have a larger color
;; number, and a pixel keeps the larger one. So no sort is necessary.
;;
;; No tearing: the color LCD has two pictures (remap 0xf2). See "Pictures without tearing" in docs/hdmi-monitor.md.
;;
;; S1 (IRQ): math unit or CPU. Before the first S1, the method changes alone each 4 seconds. S2 (NMI): cube or ring.
;; Without the unit, the CPU does the math, and the text LCD says so.
;;
;; Memory:
;;   0x0010  variables, see below
;;   0x0800  SUMS: for each of the 4 digits 64 sums for the places and 64 for the depth, 32 bits each
;;   0x1000  FRAME: the picture, 64 rows of 64 bytes, RRRGGGBB
;;   0x4000  this program, text, points, tables for the sine and the depth
;;   0xc000  the other tables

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

UNIT_DATA    equ 0x8030   ; the math unit, see docs/math-unit.md
UNIT_CONTROL equ 0x8038
UNIT_REG     equ 0x8039
UNIT_START   equ 0x803a
UNIT_LIB     equ 0x803b
UNIT_AUTO    equ 0x803c
UNIT_PROGRAM equ 0x803d
UNIT_PADDR   equ 0x803e
UNIT_ID      equ 0x803f   ; 0x31 = the math unit is there
UNIT_ROT     equ 0x80     ; in the library

;; Variables, 32 bits each, direct page. D is always 0. check.py reads ANGLE_A to LEFT.
ANGLE_A   equ 0x10       ; around x. 2^32 = one turn
ANGLE_B   equ 0x14       ; around y
ANGLE_C   equ 0x18       ; around z
PICTURES  equ 0x1c       ; + 1 for each picture
MATH      equ 0x20       ; + 1 for each press of S1
OBJECT    equ 0x24       ; + 1 for each press of S2
FLIP      equ 0x28       ; + 1 when the method changes alone. MATH + FLIP is odd = use the unit
LEFT      equ 0x2c       ; so many pictures until the method changes alone

UNIT      equ 0x30       ; 1 = the math unit is there
METHOD    equ 0x34       ; this picture: 0 = CPU, 1 = the user wants the unit, but it is not there, 2 = unit
SHOWN     equ 0x38       ; the text LCD shows this: METHOD x 2 + RING
POINT     equ 0x3c       ; address of the next point

T         equ 0x40       ; for short use
RING      equ 0x44       ; this picture: 0 = cube, 1 = ring. It must be behind T: a load of 32 bits at T+3 gives
                         ; byte 3 of T + 256 x RING, and this is the index for the table "colors"
POINT_W   equ 0x48       ; the 4 bytes of a point
PLACE     equ 0x4c
LOG_Z     equ 0x50
SIGN      equ 0x54
SUM_1     equ 0x58       ; ANGLE_A + ANGLE_B
SUM_2     equ 0x5c       ; ANGLE_A - ANGLE_B
ANGLE     equ 0x60       ; for the routine wave
ACROSS    equ 0x64       ; for row_sums: what one step of a digit adds. These 3 are one list
DOWN      equ 0x68
DEEP      equ 0x6c
CAMERA_1  equ 0x70
CAMERA_2  equ 0x74
AT        equ 0x78

WAVES     equ 0x0100     ; sine and cosine of 10 sums of angles, 80 bytes. The stack is above
AB_P      equ WAVES      ; a + b
AB_M      equ WAVES+8    ; a - b
AC_P      equ WAVES+16
AC_M      equ WAVES+24
BC_P      equ WAVES+32
BC_M      equ WAVES+40
PPP       equ WAVES+48   ; a + b + c
PPM       equ WAVES+56   ; a + b - c
PMP       equ WAVES+64
PMM       equ WAVES+72
COS       equ 4
ROW_X     equ 0x0150     ; the matrix, 3 rows of 3 numbers x 2^18
ROW_Y     equ 0x015c
ROW_Z     equ 0x0168

SUMS      equ 0x0800     ; 512 bytes for each digit, the digit x 1 first
PLACES_0  equ SUMS       ; 65536 x column + row. Each is the coordinate x 2^5, with half of the depth
DEPTHS_0  equ SUMS+0x100 ; the coordinate x 2^18
PLACES_1  equ SUMS+0x200
DEPTHS_1  equ SUMS+0x300
PLACES_2  equ SUMS+0x400
DEPTHS_2  equ SUMS+0x500
PLACES_3  equ SUMS+0x600
DEPTHS_3  equ SUMS+0x700
FRAME     equ 0x1000

UNIT_TIME equ 243        ; pictures in 4 seconds, with the unit
CPU_TIME  equ 116        ; and with the CPU

.org 0xc000
.include "tables.inc"

.org 0x4000
  jmp begin

;; Data is before the code that reads it (docs/naken-asm.md).
.include "points.inc"
.include "turn.inc"

;; Set up the LCD: one picture, one byte for each pixel (remap 0x32).
lcd_setup:
  .db 0xae, 0xa0, 0x32, 0xa1, 0x00, 0xa2, 0x00, 0xa4, 0xa8, 0x3f, 0xad, 0x8e, 0xb0, 0x0b
  .db 0xb1, 0x31, 0xb3, 0xf0, 0x8a, 0x64, 0x8b, 0x78, 0x8c, 0x64, 0xbb, 0x3a, 0xbe, 0x3e
  .db 0x87, 0x06, 0x81, 0x91, 0x82, 0x50, 0x83, 0x7d, 0xaf
lcd_setup_end:

;; Only the columns 16 to 79. The others stay black. The pointer of the LCD goes to the first pixel.
lcd_window:
  .db 0x15, 16, 79, 0x75, 0, 63
lcd_window_end:

;; The text LCD: the object, the method with its pictures each second, a bar for this speed, the buttons.
;; 20 characters each. check.py measures the speed.
text_object:
  .db "CUBE: 1016 points   "
  .db "RING: 1024 points   "
text_method:
  .db "CPU alone       29/s"
  .db "##########          "
  .db "NO UNIT: CPU    29/s"
  .db "##########          "
  .db "MATH UNIT x2.1  61/s"
  .db "####################"
text_buttons:
  .db "S1 math    S2 object"

serial_text:
  .db 13, 10, "A cube of 1016 points and a ring of 1024 points turn around 3 axes, live.", 13, 10
  .db "Two methods make the same picture. S1 changes the method, S2 the object.", 13, 10
  .db "Before the first S1, the method changes alone each 4 seconds.", 13, 10
  .db "Clocks for math and drawing of one picture, from the simulation:", 13, 10
  .db "  cube: CPU 765400, unit 222400.   ring: CPU 770200, unit 224200.", 13, 10
  .db "Pictures each second: about 29 with the CPU alone, 60.7 with the math unit.", 13, 10
  .db "The CPU version adds, shifts and uses tables. It has no multiplication.", 13, 10, 0, 0, 0

begin:                   ; 6502 emulation, A, X and Y have 8 bits
  clc
  xce
  sec
  clv
  .db 0x42, 0xfb         ; xfe: 65832 mode with E8 = 1
  rep #0x30              ; A, X and Y have 32 bits
  ldx.l #0x01ff
  txs

  stz ANGLE_A
  stz ANGLE_B
  stz ANGLE_C
  stz PICTURES
  stz MATH
  stz OBJECT
  stz FLIP
  stz UNIT
  lda.l #UNIT_TIME
  sta LEFT
  lda.l #0xffffffff      ; no text is there
  sta SHOWN
  cli

  ldx.l #4092            ; the picture is black
clear_frame:
  stz FRAME,x
  dex
  dex
  dex
  dex
  bpl clear_frame

  sep #0x20              ; 8 bit A
  stz SPI_DIV_0          ; the fastest SPI clock
  stz SPI_DIV_1
  stz SPI_CS_1

  ;; Is the math unit there? Without it, no register has this address. Then a read gives the byte of the last read
  ;; again. So read a register first that cannot be 0x31: SPI_DIV_0 has only 3 bits.
  lda SPI_DIV_0
  lda UNIT_ID
  cmp.b #0x31
  bne no_unit
  inc UNIT
  inc FLIP               ; so begin with it
  stz UNIT_CONTROL
  lda.b #TURN_FIRST      ; its program
  sta UNIT_PADDR
  ldx.l #0
load_unit:
  lda turn_code,x
  sta UNIT_PROGRAM
  inx
  cpx.l #TURN_BYTES
  bne load_unit
no_unit:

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
clear_lcd:
  lda.b #0
  jsr lcd_send
  dex
  bne clear_lcd
  lda.b #1               ; D/C = 0: commands
  sta PORT1
  lda.b #0xa0
  jsr lcd_send
  lda.b #0xf2
  jsr lcd_send
  rep #0x20

;; ---- One picture ----
picture:
  ;; The buttons count for the complete picture. So read them only here.
  lda OBJECT
  and.l #1
  sta RING
  lda MATH
  bne method_known       ; the user has pressed S1
  lda UNIT
  beq method_known
  lda LEFT
  bne same_method
  inc FLIP               ; 4 seconds are over: the other method
  ldx.l #CPU_TIME
  lda FLIP
  and.l #1
  beq new_time
  ldx.l #UNIT_TIME
new_time:
  stx LEFT
same_method:
  dec LEFT
method_known:
  clc
  lda MATH
  adc FLIP
  and.l #1
  beq method             ; 0: the CPU
  clc
  adc UNIT
method:
  sta METHOD
  asl
  adc RING
  cmp SHOWN
  beq text_right
  sta SHOWN
  jsr show_text
text_right:

  ldy.l #points_cube
  lda RING
  beq math_start
  ldy.l #points_ring
math_start:              ; check.py measures from here to drawn
  lda METHOD
  cmp.l #2
  beq with_unit
  jsr draw_cpu
  bra drawn
with_unit:
  jsr draw_unit
drawn:

  ;; The picture before this one is sent. Wait until it is on the screen. The pixels that come
  ;; before that are lost. To ask, send a byte with CS = 1: the answer is 0xff when it is there.
  sep #0x20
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
  jsr send_frame

  ;; Turn the object.
  clc
  lda ANGLE_A
  adc.l #STEP_A
  sta ANGLE_A
  clc
  lda ANGLE_B
  adc.l #STEP_B
  sta ANGLE_B
  clc
  lda ANGLE_C
  adc.l #STEP_C
  sta ANGLE_C
  inc PICTURES           ; check.py stops here
  jmp picture

;; ==== The math and the drawing ====
;;
;; draw_cpu and draw_unit: the 3 angles and a list of points in, the picture in FRAME out.
;;
;;   In   ANGLE_A, ANGLE_B, ANGLE_C: the turn around x, then y, then z. 2^32 = one turn
;;        Y = address of the points (points.inc), 4 bytes for each. A 0 is the end
;;        RING: which colors
;;   A, X and Y have 32 bits and can change.
;;
;; The matrix is the one of the library program "rot" of the math unit. The place of a point, with the eye at 2.375:
;; column = 48 + 64 x / z, row = 32 + 64 y / z. In FRAME: column 32 of 64 is the middle.

;; ---- With the math unit ----
draw_unit:
  sep #0x20
  stz UNIT_CONTROL
  stz UNIT_REG
  rep #0x20
  lda ANGLE_A
  sta UNIT_DATA
  lda ANGLE_B
  sta UNIT_DATA
  lda ANGLE_C
  sta UNIT_DATA
  sep #0x20
  lda.b #UNIT_ROT        ; the matrix
  sta UNIT_LIB
  lda.b #MATH_PREPARE    ; this write waits for the end of "rot"
  sta UNIT_START
  lda.b #MATH_POINT
  sta UNIT_AUTO
  stz UNIT_REG
  lda.b #0x80            ; automatic start in the user page after register 0
  sta UNIT_CONTROL
  rep #0x20

  lda.w 0x0000,y
  sta UNIT_DATA          ; the first point
unit_point:
  iny
  iny
  iny
  iny
  lda.w 0x0000,y           ; the next point
  beq unit_last
  ldx UNIT_DATA          ; the result of this one. This read waits for the end of the program
  sta UNIT_DATA          ; now the unit works on the next point, while the CPU draws this one
.macro draw_result       ; bits 11:0 the address, bits 27:24 the color. The bits from 24 on have no effect in an address
  stx T
  ldx T+3
  sep #0x20
  lda colors,x
  ldx T
.scope
  cmp FRAME,x            ; keep the nearer color
  bcc hidden
  sta FRAME,x
hidden:
.ends
  rep #0x20
.endm
  draw_result
  bra unit_point
unit_last:
  ldx UNIT_DATA
  draw_result
  rts

;; ---- With the CPU alone ----
draw_cpu:
  sty POINT
  jsr make_matrix
  jsr make_sums

next_point:
  ldx POINT
  lda 0x00,x
  bne turn_point
  rts
turn_point:
  sta POINT_W
  inx
  inx
  inx
  inx
  stx POINT
  sep #0x10              ; X and Y have 8 bits: one digit of x, y and z
  ldx POINT_W
  ldy POINT_W+1
  clc
  lda PLACES_3,x         ; column and row together
  adc PLACES_2,y
  ldx POINT_W+2
  ldy POINT_W+3
  adc PLACES_1,x
  adc PLACES_0,y
  lsr
  lsr
  lsr
  sta PLACE              ; two numbers: the coordinate x 4
  lda DEPTHS_1,x         ; C can add 1 to the last bit, here and in the next additions. This has no effect
  adc DEPTHS_0,y
  ldx POINT_W
  ldy POINT_W+1
  adc DEPTHS_3,x
  adc DEPTHS_2,y
  sta T                  ; bits 31:16 are the depth x 1024, so byte 3 is the depth x 4
  rep #0x10

  lda T+2
  and.l #0xfffe
  tax
  lda log_depth-NEAR-NEAR,x
  sta LOG_Z
  lda PLACE+2
  and.l #0x1ffe
  tax
  lda log_table,x
  sec
  sbc LOG_Z              ; bits 15:0 are the address in the table "pixels". The bits above have no meaning, and
  tay                    ; an access with 8 bits of address and X does not use them
  lda PLACE
  and.l #0x1ffe
  tax
  lda log_table,x
  sec
  sbc LOG_Z
  tax
  lda 0x02,x             ; 64 x row
  tyx
  ora 0x00,x             ; FRAME + column
  tax                    ; again only bits 15:0
  ldy T+3
  sep #0x20
  lda colors,y
  cmp 0x00,x             ; keep the nearer color
  bcc dot_hidden
  sta 0x00,x
dot_hidden:
  rep #0x20
  jmp next_point

;; Sine and cosine of all sums of the angles, then the matrix.
.macro add(value)
  clc
  adc value
.endm
.macro add_number(value)
  clc
  adc.l #value
.endm
.macro sub(value)
  sec
  sbc value
.endm
.macro halve             ; with sign
  cmp.l #0x80000000
  ror
.endm

make_matrix:
  ldy.l #0
  lda ANGLE_A
  add(ANGLE_B)
  sta SUM_1
  jsr wave
  lda ANGLE_A
  sub(ANGLE_B)
  sta SUM_2
  jsr wave
  lda ANGLE_A
  add(ANGLE_C)
  jsr wave
  lda ANGLE_A
  sub(ANGLE_C)
  jsr wave
  lda ANGLE_B
  add(ANGLE_C)
  jsr wave
  lda ANGLE_B
  sub(ANGLE_C)
  jsr wave
  lda SUM_1
  add(ANGLE_C)
  jsr wave
  lda SUM_1
  sub(ANGLE_C)
  jsr wave
  lda SUM_2
  add(ANGLE_C)
  jsr wave
  lda SUM_2
  sub(ANGLE_C)
  jsr wave

  ;; A sine is x 2^16 here, a number of the matrix is x 2^18. A product of two has a sum of 2 sines / 2, a product
  ;; of three has a sum of 4 sines / 4.
  lda BC_M+COS           ; xx = cos b cos c
  add(BC_P+COS)
  asl
  sta ROW_X
  lda AC_M               ; xy = sin a sin b cos c - cos a sin c
  sub(AC_P)
  asl
  add(PMM+COS)
  add(PMP+COS)
  sub(PPM+COS)
  sub(PPP+COS)
  sta ROW_X+4
  lda AC_M+COS           ; xz = cos a sin b cos c + sin a sin c
  sub(AC_P+COS)
  asl
  add(PPP)
  add(PPM)
  sub(PMP)
  sub(PMM)
  sta ROW_X+8
  lda BC_P               ; yx = cos b sin c
  sub(BC_M)
  asl
  sta ROW_Y
  lda AC_M+COS           ; yy = sin a sin b sin c + cos a cos c
  add(AC_P+COS)
  asl
  add(PMP)
  sub(PMM)
  sub(PPP)
  add(PPM)
  sta ROW_Y+4
  lda.l #0               ; yz = cos a sin b sin c - sin a cos c
  sub(AC_P)
  sub(AC_M)
  asl
  add(PPM+COS)
  sub(PPP+COS)
  sub(PMM+COS)
  add(PMP+COS)
  sta ROW_Y+8
  lda.l #0               ; zx = - sin b
  sub(ANGLE_B)
  jsr sine
  asl
  asl
  sta ROW_Z
  lda AB_P               ; zy = sin a cos b
  add(AB_M)
  asl
  sta ROW_Z+4
  lda AB_M+COS           ; zz = cos a cos b
  add(AB_P+COS)
  asl
  sta ROW_Z+8

  ;; The middle of the screen: 32 + 64 x / z is 64 (x + z / 2) / z. So add half of the last row to the other two.
  ldx.l #8
middle:
  lda ROW_Z,x
  halve
  sta T
  clc
  adc ROW_X,x
  sta ROW_X,x
  lda T
  clc
  adc ROW_Y,x
  sta ROW_Y,x
  dex
  dex
  dex
  dex
  bpl middle
  rts

;; The sine of A goes to WAVES + Y, the cosine behind it. Y = Y + 8.
wave:
  sta ANGLE
  jsr sine
  sta WAVES,y
  lda ANGLE
  add_number(0x40000000)
  jsr sine
  sta WAVES+4,y
  tya
  add_number(8)
  tay
  rts

;; A = 65535 x sine of A, with sign.
sine:
  sta SIGN
  asl                    ; N = 1 in the second and the fourth quarter: the table runs backward there
  bpl forward
  eor.l #0xffffffff
  inc
forward:
  sta T                  ; 0 to 2^31
  lda T+2
  lsr
  lsr
  lsr
  lsr
  and.l #0x0ffe
  tax
  lda sine_table,x
  and.l #0xffff
  bit SIGN
  bpl sine_end
  eor.l #0xffffffff
  inc
sine_end:
  rts

;; For each digit of the coordinates: all 64 sums of  +-1 or +-3 x (first number of a row)  +  the same for the other two.
;; First for column and row together, then for the depth. The first sums also have the camera.
make_sums:
  ldx.l #20              ; the first two rows x 2^21: then bits 31:16 are x 2^5
places_shift:
  lda ROW_X,x
  asl
  asl
  asl
  sta ROW_X,x
  dex
  dex
  dex
  dex
  bpl places_shift
  lda.l #CAMERA_PLACE
  sta CAMERA_1
  lda.l #CAMERA_DEPTH
  sta CAMERA_2
  ldx.l #0
next_digit:
  stx AT
  ldx.l #8
join_rows:               ; 65536 x (number of ROW_X)  +  (number of ROW_Y, with sign), both rounded
  lda ROW_Y,x
  add_number(0x8000)
  sta T
  lda T+2
  and.l #0xffff
  eor.l #0x8000
  sec
  sbc.l #0x8000
  sta ACROSS,x
  lda ROW_X,x
  add_number(0x8000)
  and.l #0xffff0000
  clc
  adc ACROSS,x
  sta ACROSS,x
  dex
  dex
  dex
  dex
  bpl join_rows
  ldx AT
  lda CAMERA_1
  jsr row_sums
  lda ROW_Z
  sta ACROSS
  lda ROW_Z+4
  sta DOWN
  lda ROW_Z+8
  sta DEEP
  lda CAMERA_2
  jsr row_sums
  stz CAMERA_1
  stz CAMERA_2
  stx AT
  ldx.l #32              ; the next digit counts 4 times as much
digit_shift:
  lda ROW_X,x
  asl
  asl
  sta ROW_X,x
  dex
  dex
  dex
  dex
  bpl digit_shift
  ldx AT
  cpx.l #2048
  bne next_digit
  rts

;; 64 sums. A = the camera, X = the place behind SUMS. X = X + 256.
row_sums:
  tay
  lda ACROSS
  add(DOWN)
  add(DEEP)
  sta T
  asl
  add(T)
  sta T
  tya                    ; the camera - 3 x all three
  sub(T)
  tay
  asl ACROSS             ; the steps are 2
  asl DOWN
  asl DEEP
.macro sums_8(at)        ; 4 forward, one down, 4 backward
  sta at,x
  add(ACROSS)
  sta at+4,x
  add(ACROSS)
  sta at+8,x
  add(ACROSS)
  sta at+12,x
  add(DOWN)
  sta at+28,x
  sub(ACROSS)
  sta at+24,x
  sub(ACROSS)
  sta at+20,x
  sub(ACROSS)
  sta at+16,x
.endm
sums_16:
  tya
  sums_8(SUMS)
  add(DOWN)
  sums_8(SUMS+32)
  tya
  add(DEEP)
  tay
  txa
  add_number(64)
  tax
  and.l #0xff
  bne sums_16
  rts

;; ==== The picture ====

;; Send the 4096 pixels of FRAME and make FRAME black again. A write of 2 to SPI_CTL_0 starts a byte (19 clocks). The next write
;; comes 22 clocks later or more, so no wait is necessary. SPI_TX_0 keeps its value: a black pixel needs only the start.
.macro black_4
  sty SPI_CTL_0          ; 32 bits: 2 to SPI_CTL_0, 0 to SPI_DIV_0. The other two are read only
  sty SPI_CTL_0
  sty SPI_CTL_0
  sty SPI_CTL_0
.endm
.macro send_4(at)
.scope
  lda FRAME+at,x         ; 4 pixels. Most are black
  beq black
  sep #0x20
  sta SPI_TX_0
  sty SPI_CTL_0
  xba
  sta SPI_TX_0
  sty SPI_CTL_0
  lda FRAME+at+2,x
  sta SPI_TX_0
  sty SPI_CTL_0
  lda FRAME+at+3,x
  sta SPI_TX_0
  sty SPI_CTL_0
  stz SPI_TX_0           ; the SPI port has its copy already
  rep #0x20
  stz FRAME+at,x
  bra next
black:
  black_4
next:
.ends
.endm
send_frame:
  ldy.l #2
  stz SPI_TX_0           ; this also writes 0 to SPI_CTL_0. It has no effect
  ldx.l #0
send_row:
  send_4(0)
  send_4(4)
  send_4(8)
  send_4(12)
  send_4(16)
  send_4(20)
  send_4(24)
  send_4(28)
  send_4(32)
  send_4(36)
  send_4(40)
  send_4(44)
  send_4(48)
  send_4(52)
  send_4(56)
  send_4(60)
  txa
  add_number(64)
  tax
  cpx.l #4096
  beq send_end
  jmp send_row
send_end:
  rts

;; ==== The rest ====

;; The 4 lines of the text LCD. After the last character, the LCD goes back to the first place.
show_text:
  ldx.l #text_object
  lda RING
  beq object_text
  ldx.l #text_object+20
object_text:
  ldy.l #20
  jsr send_text
  ldx.l #text_method
  ldy METHOD
  beq method_text
next_method:
  txa
  add_number(40)
  tax
  dey
  bne next_method
method_text:
  ldy.l #40
  jsr send_text
  ldx.l #text_buttons
  ldy.l #20

;; Send Y characters from the address X.
send_text:
  sep #0x20
next_character:
  lda 0x0000,x
  sta SPI_TX_1
  lda.b #2
  sta SPI_CTL_1
wait_text:
  lda SPI_CTL_1
  and.b #1
  bne wait_text
  inx
  dey
  bne next_character
  rep #0x20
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
  inc MATH
  rti
nmi_handler:
  inc OBJECT
none:
  rti

.org 0xffd4              ; 65832
  .dw none, none, none, nmi_handler, none, irq_handler
.org 0xffe4              ; 65816
  .dw none, none, none, nmi_handler, none, irq_handler
.org 0xfff4              ; 6502 emulation
  .dw none, none, none, nmi_handler, begin, irq_handler
