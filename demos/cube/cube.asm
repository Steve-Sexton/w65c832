;; A wire cube and a ring of 512 points turn around 3 axes, with perspective, on the color LCD of page 2.
;;
;; This is the first program for the math unit at 0x8030. The program looks for the unit at the start. If the unit is there,
;; it does the math: "rot" makes the matrix, "project" turns a point and divides. See transform_unit.
;; Without the unit, or after S1, the CPU does all the math alone. Both ways give the same places, or the next pixel.
;;
;; The CPU version has no multiplication at all:
;;
;;   Matrix       A product of a sine and a cosine is half of a sum of two sines: sin a cos b = (sin(a+b) + sin(a-b)) / 2.
;;                So all 9 numbers of the matrix are sums of sines from a table
;;   Turn         A coordinate has 4 digits, each is -3, -1, 1 or 3. One digit of x, y and z together: 64 cases. For each
;;                row of the matrix, the program adds these 64 sums before the points. Then a point needs 4 additions
;;                and 3 shifts for a row, and not 3 multiplications
;;   Perspective  A division is a subtraction of logarithms. Two tables: logarithm, and back to a pixel
;;
;; The picture is made in RAM, only the columns 16 to 79. The objects never leave them. Nearer things have a larger color
;; number, and a pixel keeps the larger one. So no sort is necessary.
;;
;; No tearing: the color LCD has two pictures (remap 0xf2). See "Pictures without tearing" in docs/hdmi-monitor.md.
;;
;; S1 (IRQ): math unit or CPU. Without a unit, the text LCD says so. S2 (NMI): cube or ring.
;;
;; Memory:
;;   0x0010  variables, see below
;;   0x0200  PLACES: the result of "transform", 4 bytes for each point
;;   0x0d00  SUMS: 3 x 64 sums, 32 bits each. No space is between them and FRAME
;;   0x1000  FRAME: the picture, 64 rows of 64 bytes, RRRGGGBB
;;   0x4000  this program, text, points
;;   0xc000  tables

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
UNIT_ID   equ 0x803f     ; 0x31 = the math unit is there

;; Variables, 32 bits each, direct page. D is always 0. check.py reads ANGLE_A to OBJECT.
ANGLE_A   equ 0x10       ; around x. 2^32 = one turn
ANGLE_B   equ 0x14       ; around y
ANGLE_C   equ 0x18       ; around z
PICTURES  equ 0x1c       ; + 1 for each picture
MATH      equ 0x20       ; + 1 for each press of S1. Odd = the user wants the unit. 1 at the start if it is there
OBJECT    equ 0x24       ; + 1 for each press of S2

UNIT      equ 0x28       ; 1 = the math unit is there
RING      equ 0x2c       ; this picture: 0 = cube, 1 = ring
METHOD    equ 0x30       ; this picture: 0 = CPU, 1 = the user wants the unit, 2 = and it is there
SHOWN     equ 0x34       ; the text LCD shows this: METHOD x 2 + RING
POINT     equ 0x38       ; the points for transform: 4 x the number of the first one
POINT_END equ 0x3c       ; and of the first one after them

T         equ 0x40       ; for short use
ZERO      equ 0x44       ; always 0: a read at T+2 gives bits 31:16 of T
SIGN      equ 0x48
SUM_1     equ 0x4c       ; ANGLE_A + ANGLE_B
SUM_2     equ 0x50       ; ANGLE_A - ANGLE_B
DEPTH     equ 0x54
LOG_Z     equ 0x58
ANGLE     equ 0x5c       ; for the routine wave
ACROSS_2  equ 0x60       ; 2 x a number of the matrix
DOWN_2    equ 0x64
DEEP_2    equ 0x68

LINE      equ 0x6c
FROM      equ 0x70
TO        equ 0x74
X0        equ 0x78
Y0        equ 0x7c
WIDE      equ 0x80
HIGH      equ 0x84
STEP_X    equ 0x88
STEP_Y    equ 0x8c
STEP      equ 0x90
STEP_BOTH equ 0x94
MINOR_2   equ 0x98
MAJOR_2   equ 0x9c
COLOR     equ 0xa0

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

PLACES    equ 0x0200     ; for each point: 4 x (column - 16), row, depth x 1024 (16 bits)
SUMS_X    equ 0x0d00     ; for the point loop. Before that, 3 numbers x 2^18 of the matrix are at the start of each
SUMS_Y    equ 0x0e00
SUMS_Z    equ 0x0f00
FRAME     equ 0x1000

.org 0xc000
.include "tables.inc"

.org 0x4000
  jmp begin

;; Data is before the code that reads it (docs/naken-asm.md).
.include "points.inc"
.include "points_16.inc"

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

;; The text LCD: 2 lines for the object, 1 for the math, 1 for the buttons. 20 characters each.
text_object:
  .db "CUBE: 8 points      "
  .db "60.7 pictures/second"
  .db "RING: 512 points    "
  .db "about 30 pictures/s "
  .db "RING: 512 points    " ; with the math unit
  .db "about 43 pictures/s "
text_math:
  .db "Math: CPU alone     "
  .db "NO MATH UNIT: CPU   "
  .db "Math: MATH UNIT     "
text_buttons:
  .db "S1 math    S2 object"

serial_text:
  .db 13, 10, "A cube (8 points) and a ring (512 points) turn around 3 axes, live.", 13, 10
  .db "The math unit does the math. Without it, or after S1, the CPU does it:", 13, 10
  .db "it adds, shifts and uses tables. It has no multiplication.", 13, 10
  .db "Clocks for the math of one picture, from the simulation:", 13, 10
  .db "  cube: CPU 25043, unit 5968.   ring: CPU 551759, unit 291736.", 13, 10
  .db "The screen takes a new picture each 444600 clocks. So the cube has 60.7", 13, 10
  .db "pictures each second. The ring has about 30 (CPU) or 43 (math unit).", 13, 10
  .db "S1: math unit or CPU   S2: cube or ring", 13, 10, 0, 0, 0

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
  stz UNIT
  stz ZERO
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
  inc MATH               ; so use it. S1 changes to the CPU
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

  lda RING
  bne points_of_ring
  stz POINT
  lda.l #CUBE_END
  bra points_set
points_of_ring:
  lda.l #CUBE_END
  sta POINT
  lda.l #RING_END
points_set:
  sta POINT_END
math_start:              ; check.py measures from here to math_done
  jsr transform
math_done:
  lda RING
  bne ring
  jsr draw_lines
  bra drawn
ring:
  jsr draw_dots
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

;; ==== The math ====
;;
;; transform: 3 angles and a list of points in, a list of places out.
;;
;;   In   ANGLE_A, ANGLE_B, ANGLE_C: the turn around x, then y, then z. 2^32 = one turn
;;        POINT, POINT_END: the points, 4 x their number in points.inc
;;   Out  PLACES + POINT to PLACES + POINT_END, 4 bytes for each point:
;;          byte 0     4 x (column - 16). Bits 1:0 can have any value
;;          byte 1     row. So bits 13:2 of bytes 0 and 1 are the address in FRAME
;;          byte 2, 3  depth x 1024: 1.0 is the size of the object, the eye is at 2.375
;;   A, X and Y have 32 bits and can change.
;;
;; The matrix is the one of the library program "rot" of the math unit, and the place is the one of "project":
;; column = 48 + 64 x / z, row = 32 + 64 y / z.
transform:
  lda METHOD
  cmp.l #2
  bne transform_cpu
  jmp transform_unit
transform_cpu:
  jsr make_matrix
  jsr make_sums

  ldy POINT
next_point:
.macro turn(sums)        ; C can add 1 to the last bit of 27 or more. This has no effect
  ldx digit_3,y
  lda sums,x
  asl
  asl
  ldx digit_2,y
  adc sums,x
  asl
  asl
  ldx digit_1,y
  adc sums,x
  asl
  asl
  ldx digit_0,y
  adc sums,x
  sta T                  ; the coordinate x 2^18
  lda T+2                ; x 4. ZERO is behind it, so bits 31:16 are 0
.endm
  turn(SUMS_Z)
  sta DEPTH
  and.l #0xfffe
  tax
  lda log_depth-NEAR-NEAR,x
  sta LOG_Z

  turn(SUMS_X)
  and.l #0xfffe
  tax
  lda log_table,x
  sec
  sbc LOG_Z
  and.l #0x1fff          ; the tables have 16 bits: remove the number behind it
  tax
  lda power_x-FIRST_X,x
  sta PLACES,y           ; this store and the next one also change the bytes behind. They come later

  turn(SUMS_Y)
  and.l #0xfffe
  tax
  lda log_table,x
  sec
  sbc LOG_Z
  and.l #0x1fff
  tax
  lda power_y,x
  sta PLACES+1,y
  lda DEPTH
  sta PLACES+2,y
  iny
  iny
  iny
  iny
  cpy POINT_END
  beq transform_end
  jmp next_point
transform_end:
  rts

;; The same with the math unit: "rot" makes the matrix, "project" gives the place of each point. The third number of a
;; point starts "project" (automatic start). A read of DATA waits for its end.
UNIT_DATA    equ 0x8030
UNIT_CONTROL equ 0x8038
UNIT_REG     equ 0x8039
UNIT_LIB     equ 0x803b
UNIT_AUTO    equ 0x803c
UNIT_ROT     equ 0x80
UNIT_PROJECT equ 0xba
transform_unit:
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
  lda.b #UNIT_ROT
  sta UNIT_LIB
  sep #0x20
  lda.b #6
  sta UNIT_REG
  rep #0x20
  stz UNIT_DATA          ; the move: x and y = 0, z = 2.375
  sep #0x20
  lda.b #10
  sta UNIT_REG
  rep #0x20
  stz UNIT_DATA
  sep #0x20
  lda.b #14
  sta UNIT_REG
  rep #0x20
  lda.l #0x02600000
  sta UNIT_DATA
  sep #0x20
  lda.b #29
  sta UNIT_REG
  rep #0x20
  lda.l #0x00400000      ; the size of the picture: 64
  sta UNIT_DATA
  lda.l #0x00200000      ; its center: column 48 - 16, row 32
  sta UNIT_DATA
  sta UNIT_DATA
  sep #0x20
  stz UNIT_REG
  lda.b #UNIT_PROJECT
  sta UNIT_AUTO
  lda.b #0xc2            ; automatic start in the library after register 2
  sta UNIT_CONTROL
  rep #0x20

  ldy POINT
  tya                    ; X = 6 x the number of the point
  lsr
  clc
  adc POINT
  tax
                         ; bits 31:16 of each load are the number
  lda words_16-2,x
  and.l #0xffff0000
  sta UNIT_DATA
  lda words_16,x
  and.l #0xffff0000
  sta UNIT_DATA
  lda words_16+2,x
  and.l #0xffff0000
  sta UNIT_DATA
unit_point:              ; the unit works on the next point while the CPU stores this one
  txa
  clc
  adc.l #6
  tax
  lda UNIT_DATA          ; column - 16. Waits for the end of "project"
  sta SUM_1
  lda UNIT_DATA          ; row
  sta SUM_2
  lda UNIT_DATA          ; depth x 2^24
  sta DEPTH
  lda words_16-2,x
  and.l #0xffff0000
  sta UNIT_DATA
  lda words_16,x
  and.l #0xffff0000
  sta UNIT_DATA
  lda words_16+2,x
  and.l #0xffff0000
  sta UNIT_DATA
  lda SUM_1              ; after the last point, the unit gets one more. Nobody reads its result
  asl
  asl
  sta SUM_1
  lda SUM_1+2
  sta PLACES,y
  lda SUM_2+2
  sta PLACES+1,y
  lda DEPTH
  asl
  asl
  sta DEPTH
  sep #0x20
  lda DEPTH+2
  sta PLACES+2,y
  lda DEPTH+3
  sta PLACES+3,y
  rep #0x20
  iny
  iny
  iny
  iny
  cpy POINT_END
  bne unit_point
  rts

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
  sta SUMS_X
  lda AC_M               ; xy = sin a sin b cos c - cos a sin c
  sub(AC_P)
  asl
  add(PMM+COS)
  add(PMP+COS)
  sub(PPM+COS)
  sub(PPP+COS)
  sta SUMS_X+4
  lda AC_M+COS           ; xz = cos a sin b cos c + sin a sin c
  sub(AC_P+COS)
  asl
  add(PPP)
  add(PPM)
  sub(PMP)
  sub(PMM)
  sta SUMS_X+8
  lda BC_P               ; yx = cos b sin c
  sub(BC_M)
  asl
  sta SUMS_Y
  lda AC_M+COS           ; yy = sin a sin b sin c + cos a cos c
  add(AC_P+COS)
  asl
  add(PMP)
  sub(PMM)
  sub(PPP)
  add(PPM)
  sta SUMS_Y+4
  lda.l #0               ; yz = cos a sin b sin c - sin a cos c
  sub(AC_P)
  sub(AC_M)
  asl
  add(PPM+COS)
  sub(PPP+COS)
  sub(PMM+COS)
  add(PMP+COS)
  sta SUMS_Y+8
  lda.l #0               ; zx = - sin b
  sub(ANGLE_B)
  jsr sine
  asl
  asl
  sta SUMS_Z
  lda AB_P               ; zy = sin a cos b
  add(AB_M)
  asl
  sta SUMS_Z+4
  lda AB_M+COS           ; zz = cos a cos b
  add(AB_P+COS)
  asl
  sta SUMS_Z+8

  ;; The middle of the screen: 48 + 64 x / z is 64 (x + 3/4 z) / z. So add 3/4 of the last row to the first one, and
  ;; 1/2 of it to the second one.
  ldx.l #8
middle:
  lda SUMS_Z,x
  halve
  sta T
  clc
  adc SUMS_Y,x
  sta SUMS_Y,x
  lda T
  halve
  add(T)
  clc
  adc SUMS_X,x
  sta SUMS_X,x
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

;; For each row of the matrix: all 64 sums of  +-1 or +-3 x (first number)  +  the same for the other two  +  the camera.
make_sums:
  ldy.l #CAMERA_X
  ldx.l #0
  jsr row_sums
  ldy.l #CAMERA_Y
  ldx.l #SUMS_Y-SUMS_X
  jsr row_sums
  ldy.l #CAMERA_Z
  ldx.l #SUMS_Z-SUMS_X

;; Y = the camera, X = the place of the row behind SUMS_X.
row_sums:
  lda SUMS_X,x
  asl
  sta ACROSS_2
  lda SUMS_X+4,x
  asl
  sta DOWN_2
  lda SUMS_X+8,x
  asl
  sta DEEP_2
  tya                    ; the camera - 3 x all three
  sub(ACROSS_2)
  sec
  sbc SUMS_X,x
  sub(DOWN_2)
  sec
  sbc SUMS_X+4,x
  sub(DEEP_2)
  sec
  sbc SUMS_X+8,x
  tay
.macro sums_8(at)        ; 4 forward, one down, 4 backward
  sta at,x
  add(ACROSS_2)
  sta at+4,x
  add(ACROSS_2)
  sta at+8,x
  add(ACROSS_2)
  sta at+12,x
  add(DOWN_2)
  sta at+28,x
  sub(ACROSS_2)
  sta at+24,x
  sub(ACROSS_2)
  sta at+20,x
  sub(ACROSS_2)
  sta at+16,x
.endm
sums_16:
  tya
  sums_8(SUMS_X)
  add(DOWN_2)
  sums_8(SUMS_X+32)
  tya
  add(DEEP_2)
  tay
  txa
  add_number(64)
  tax
  and.l #0xff
  bne sums_16
  rts

;; ==== The picture ====

;; Y = the point. Gives A = its address in FRAME.
.macro address
  lda PLACES,y
  and.l #0x3ffc
  lsr
  lsr
.endm

;; The 12 lines of the cube. A line has one pixel in each column if it is more wide than high, else one in each row. The
;; other coordinate goes to the nearest pixel.
draw_lines:
  ldx.l #0
next_line:
  stx LINE
  ldy lines,x
  address
  add_number(FRAME)
  sta FROM
  lda PLACES,y
  and.l #0xfc
  sta X0                 ; 4 x the column
  lda PLACES+1,y
  and.l #0x3f
  sta Y0
  lda PLACES+2,y
  and.l #0xffff
  sta T
  ldx LINE
  ldy lines+4,x
  address
  add_number(FRAME)
  sta TO

  lda PLACES+2,y         ; the color comes from the mean depth of both ends
  and.l #0xffff
  add(T)
  lsr
  sta T
  lda T+1
  and.l #0xff
  tax
  lda ice-FIRST_COLOR,x
  sta COLOR

  ldx.l #1
  lda PLACES,y
  and.l #0xfc
  sub(X0)
  bpl to_the_right
  eor.l #0xffffffff
  inc
  ldx.l #0-1
to_the_right:
  lsr
  lsr
  sta WIDE
  stx STEP_X
  ldx.l #64
  lda PLACES+1,y
  and.l #0x3f
  sub(Y0)
  bpl down
  eor.l #0xffffffff
  inc
  ldx.l #0-64
down:
  sta HIGH
  stx STEP_Y
  txa
  add(STEP_X)
  sta STEP_BOTH

  lda HIGH
  cmp WIDE
  bcs steep
  asl
  sta MINOR_2
  lda STEP_X
  sta STEP
  lda WIDE
  bra major
steep:
  lda WIDE
  asl
  sta MINOR_2
  lda STEP_Y
  sta STEP
  lda HIGH
major:
  tay
  asl
  sta MAJOR_2
  tya
  eor.l #0xffffffff
  inc
  tay                    ; Y: negative until the line is half a pixel away
  ldx FROM
line_pixel:
  sep #0x20
  lda COLOR
  cmp 0x00,x             ; keep the nearer color
  bcc line_hidden
  sta 0x00,x
line_hidden:
  rep #0x20
  cpx TO
  beq line_end
  tya
  add(MINOR_2)
  bmi line_straight
  sub(MAJOR_2)
  tay
  txa
  add(STEP_BOTH)
  tax
  bra line_pixel
line_straight:
  tay
  txa
  add(STEP)
  tax
  bra line_pixel
line_end:
  lda LINE
  add_number(8)
  tax
  cpx.l #lines_end-lines
  beq lines_done
  jmp next_line
lines_done:
  rts

;; The points of the ring: 2 x 2 pixels if they are near, else one pixel.
.macro dot(at)
.scope
  cmp FRAME+at,y         ; keep the nearer color
  bcc hidden
  sta FRAME+at,y
hidden:
.ends
.endm
draw_dots:
  ldy POINT
next_dot:
  lda PLACES+3,y         ; bits 15:8 of the depth
  and.l #0xff
  tax
  lda fire-FIRST_COLOR,x
  sta COLOR
  tyx
  address
  tay
  sep #0x20
  lda COLOR
  dot(0)
  cmp.b #BIG
  bcc small
  dot(1)
  dot(64)
  dot(65)
small:
  rep #0x20
  txa
  add_number(4)
  tay
  cpy POINT_END
  bne next_dot
  rts

;; Send all 6144 pixels and make FRAME black again. A write of 2 to SPI_CTL_0 starts a byte (19 clocks). The next write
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
  black_4                ; the columns 0 to 15
  black_4
  black_4
  black_4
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
  black_4                ; the columns 80 to 95
  black_4
  black_4
  black_4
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
  ldx.l #text_object+40
  lda METHOD
  cmp.l #2
  bne object_text
  ldx.l #text_object+80
object_text:
  ldy.l #40
  jsr send_text
  ldx.l #text_math
  ldy METHOD
  beq math_text
next_method:
  txa
  add_number(20)
  tax
  dey
  bne next_method
math_text:
  ldy.l #20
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
