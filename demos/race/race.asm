;; Race of 8, 16 and 32 bits. One CPU does the same job in 3 lanes of the color LCD (page 2 of
;; the monitor design): Conway's Game of Life on 32 x 64 cells, 112 generations.
;;
;;   lane 1   8 bit code, 6502 emulation    a row is 4 bytes
;;   lane 2  16 bit code, 65816 mode        a row is 2 words
;;   lane 3  32 bit code, 65832 mode        a row is 1 long word
;;
;; All lanes use the same macros and so the same steps. Only the width of a step is different.
;; Each lane gets the same CPU time. A clock made from SPI port 1 measures the work of each lane.
;; The time to draw is not counted. README.md explains it.

.65832

.include "test/registers.inc"

GENERATIONS equ 112
BUDGET      equ 75000    ; clocks for each lane and picture
UNITS       equ 120      ; units of work in each picture, with the empty ones: a steady speed
HOLD        equ 24000000 ; turns of the loop between two races: about 8 s
START_1     equ SPI_START

;; ---- RAM ----
;; Direct page of the main program, D = 0.
dreg    equ 0x00         ; for each lane, 4 bytes: D of its next row
gen     equ 0x10         ; generations that are complete
used    equ 0x20         ; clocks x 64
empty   equ 0x30         ; loop turns of 64 empty units
sums    equ 0x40         ; checksums
speeds  equ 0x50         ; 100 x the speed of lane 1
allow   equ 0x60         ; clocks x 64 that each lane can use until now
units   equ 0x64
spins   equ 0x68
temp    equ 0x6c
bcd     equ 0x70
number  equ 0x74
product equ 0x78
seen    equ 0x9c         ; the generation before a unit
rows    equ 0x7c
cells   equ 0x80         ; one row of a lane while it is drawn
back    equ 0x84
colors  equ 0x88
lane    equ 0x8c
source  equ 0x90
races   equ 0x98

;; Each lane has 68 rows of 20 bytes: 2 empty rows, 64 rows and 2 empty rows.
ROW     equ 20
FIELD_1 equ 0x0200
FIELD_2 equ 0x0800
FIELD_3 equ 0x0e00
FIELD   equ 0x0600       ; from one lane to the next
STEPS   equ 66           ; rows that one generation calculates
picture equ 0x1400       ; the last complete generation: 256 bytes for each lane
board   equ 0x1700       ; 4 x 20 characters of the text LCD
line    equ 0x1780       ; a line of text for the serial port

;; The parts of a row.
C       equ 0            ; the cells
M0      equ 4            ; left + right: bit 0
M1      equ 8            ;               bit 1
H0      equ 12           ; left + cell + right: bit 0
H1      equ 16           ;                      bit 1

.macro XFE
  .db 0x42, 0xfb
.endm

;; ---- The Game of Life. The macros are the same for all lanes ----
;; D points to the row above (p), then come the row itself (p + 20) and the row below (p + 40).
;; w is the place of the byte, word or long word in the row.

;; Row below: the left neighbors. After the shift of the cells.
.macro LEFT(p, w)
  sta p + 40 + M1 + w
.endm

;; Row below: A has the right neighbors. Count left, cell and right of 8, 16 or 32 cells
;; at the same time. No instruction here changes the carry.
.macro COUNT(p, w)
  tax
  eor p + 40 + M1 + w
  sta p + 40 + M0 + w
  eor p + 40 + C + w
  sta p + 40 + H0 + w
  txa
  and p + 40 + M1 + w
  sta p + 40 + M1 + w
  lda p + 40 + M0 + w
  and p + 40 + C + w
  ora p + 40 + M1 + w
  sta p + 40 + H1 + w
.endm

;; The row itself: 8 neighbors = (3 above) + (2 beside) + (3 below).
;; A cell lives if they are 3, or if they are 2 and the cell lives now.
.macro RULE(p, w)
  lda p + H0 + w
  eor p + 40 + H0 + w
  tax
  eor p + 20 + M0 + w    ; bit 0 of the sum
  ora p + 20 + C + w
  sta p + 20 + C + w
  txa
  and p + 20 + M0 + w
  sta p + 20 + M0 + w
  lda p + H0 + w
  and p + 40 + H0 + w
  ora p + 20 + M0 + w
  sta p + 20 + M0 + w    ; the carry to bit 1
  eor p + H1 + w         ; exactly one of 4 bits must be 1: the number of bits is odd
  eor p + 40 + H1 + w
  eor p + 20 + M1 + w
  and p + 20 + C + w
  sta p + 20 + C + w
  lda p + 20 + M1 + w    ; and it is not 3
  and p + 20 + M0 + w
  sta p + 20 + M1 + w
  lda p + H1 + w
  and p + 40 + H1 + w
  ora p + 20 + M1 + w
  trb p + 20 + C + w
.endm

.macro ROW_8(p)
  lda p + 40 + 0
  asl
  LEFT(p, 0)
  lda p + 40 + 1
  rol
  LEFT(p, 1)
  lda p + 40 + 2
  rol
  LEFT(p, 2)
  lda p + 40 + 3
  rol
  LEFT(p, 3)
  lda p + 40 + 3
  lsr
  COUNT(p, 3)
  lda p + 40 + 2
  ror
  COUNT(p, 2)
  lda p + 40 + 1
  ror
  COUNT(p, 1)
  lda p + 40 + 0
  ror
  COUNT(p, 0)
  RULE(p, 0)
  RULE(p, 1)
  RULE(p, 2)
  RULE(p, 3)
.endm

.macro ROW_16(p)
  lda p + 40 + 0
  asl
  LEFT(p, 0)
  lda p + 40 + 2
  rol
  LEFT(p, 2)
  lda p + 40 + 2
  lsr
  COUNT(p, 2)
  lda p + 40 + 0
  ror
  COUNT(p, 0)
  RULE(p, 0)
  RULE(p, 2)
.endm

.macro ROW_32(p)
  lda p + 40 + 0
  asl
  LEFT(p, 0)
  lda p + 40 + 0
  lsr
  COUNT(p, 0)
  RULE(p, 0)
.endm

.org 0x4000
  jmp start

;; ---- Tables. They are before the code that reads them ----
;; The start pattern, 64 rows. Bit 31 is the left cell. 3 spaceships fly up: 1 row in 2 generations.
pattern:
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x0001c000, 0x00024000, 0x07004070, 0x09044090, 0x01044010, 0x01004010, 0x0a0280a0, 0x00000000
;; Behind the cells: the finish line, and the number 8, 16 or 32.
background:
  .dc32 0xcccccccc, 0x33333333, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x007ffc00, 0x007ffc00, 0x007ffc00, 0x007ffc00, 0x00783c00, 0x00783c00
  .dc32 0x00783c00, 0x00783c00, 0x00783c00, 0x00783c00, 0x00783c00, 0x007ffc00, 0x007ffc00, 0x007ffc00
  .dc32 0x007ffc00, 0x00783c00, 0x00783c00, 0x00783c00, 0x00783c00, 0x00783c00, 0x00783c00, 0x00783c00
  .dc32 0x007ffc00, 0x007ffc00, 0x007ffc00, 0x007ffc00, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0xcccccccc, 0x33333333, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x0787ffc0, 0x0787ffc0, 0x0787ffc0, 0x0787ffc0, 0x07878000, 0x07878000
  .dc32 0x07878000, 0x07878000, 0x07878000, 0x07878000, 0x07878000, 0x0787ffc0, 0x0787ffc0, 0x0787ffc0
  .dc32 0x0787ffc0, 0x078783c0, 0x078783c0, 0x078783c0, 0x078783c0, 0x078783c0, 0x078783c0, 0x078783c0
  .dc32 0x0787ffc0, 0x0787ffc0, 0x0787ffc0, 0x0787ffc0, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0xcccccccc, 0x33333333, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x7ffc7ffc, 0x7ffc7ffc, 0x7ffc7ffc, 0x7ffc7ffc, 0x003c003c, 0x003c003c
  .dc32 0x003c003c, 0x003c003c, 0x003c003c, 0x003c003c, 0x003c003c, 0x7ffc7ffc, 0x7ffc7ffc, 0x7ffc7ffc
  .dc32 0x7ffc7ffc, 0x003c7800, 0x003c7800, 0x003c7800, 0x003c7800, 0x003c7800, 0x003c7800, 0x003c7800
  .dc32 0x7ffc7ffc, 0x7ffc7ffc, 0x7ffc7ffc, 0x7ffc7ffc, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
  .dc32 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000
;; Colors RRRGGGBB: back, cell, number behind, cell on it.
palette:
  .db 0x20, 0xf5, 0x60, 0xf5    ; red, yellow and green lane
  .db 0x24, 0xfc, 0x6c, 0xfc
  .db 0x04, 0x5d, 0x0c, 0x5d
  .db 0x20, 0xff, 0xe0, 0xff    ; the same at the finish
  .db 0x24, 0xff, 0xd8, 0xff
  .db 0x04, 0xff, 0x1c, 0xff
  .db 0x00, 0xf5, 0xb6, 0xf5    ; the finish line
  .db 0x00, 0xfc, 0xb6, 0xfc
  .db 0x00, 0x5d, 0xb6, 0x5d
init_commands:                  ; as in test/winbond_lcd.asm, but one byte for each pixel
  .db 0xae, 0xa0, 0x32, 0xa1, 0x00, 0xa2, 0x00, 0xa4, 0xa8, 0x3f, 0xad, 0x8e
  .db 0xb0, 0x0b, 0xb1, 0x31, 0xb3, 0xf0, 0x8a, 0x64, 0x8b, 0x78, 0x8c, 0x64
  .db 0xbb, 0x3a, 0xbe, 0x3e, 0x87, 0x06, 0x81, 0x91, 0x82, 0x50, 0x83, 0x7d, 0xaf
init_end:
field_table:
  .dc32 FIELD_1 + 2 * ROW, FIELD_2 + 2 * ROW, FIELD_3 + 2 * ROW
bits_table:
  .dc32 8, 16, 32
board_place:
  .dc32 board + 29, board + 34, board + 39
unit_table:
  .dw time_8, time_16, time_32, empty_8, empty_16, empty_32
digits:
  .db "0123456789ABCDEF"
board_text:
  .db "BITS     8   16   32"
  .db "GEN                 "
  .db "KCLK                "
  .db "SAME CPU TIME = FAIR"
speed_text:
  .db "SPEED               "
intro_text:
  .db 12
  .db "W65C832: one CPU, one job, code of 3 widths. Who is first at the top?", 13, 10
  .db "Conway's Game of Life: 32 x 64 cells, 112 generations, the same steps.", 13, 10
  .db "Left: 8 bits, 6502 mode. Middle: 16 bits, 65816. Right: 32 bits, 65832.", 13, 10
  .db "Each lane gets the same CPU time. Slow motion: drawing is not counted.", 13, 10
  .db 0
table_text:
  .db "bits     CPU clocks    1 generation        speed      checksum", 13, 10
  .db 0
line_text:
  .db "                                               x              ", 13, 10
  .db 0
line_end:
same_text:
  .db "The 3 checksums are the same: the same result in less time.", 0
wrong_text:
  .db "ERROR: the checksums are NOT the same.", 0

;; ---- One unit of work: 2 rows, and the step to the next rows ----
unit_8:                  ; 8 bit A, X and Y
  ROW_8(0)
  ROW_8(20)
  tdc
  clc
  adc.b #2 * ROW
  xba
  adc.b #0
  xba
  tcd
  cmp.b #(FIELD_1 + STEPS * ROW) & 255
  bne unit_8_end
  xba
  cmp.b #(FIELD_1 + STEPS * ROW) >> 8
  bne unit_8_end
  stz 0                  ; the empty row below the last one must stay empty
  stz 1
  stz 2
  stz 3
  inc.w gen + 0
  lda.b #FIELD_1 >> 8
  xba
  lda.b #FIELD_1 & 255
  tcd
unit_8_end:
  rts

unit_16:                 ; 16 bit A, X and Y
  ROW_16(0)
  ROW_16(20)
  tdc
  clc
  adc.w #2 * ROW
  tcd
  cmp.w #FIELD_2 + STEPS * ROW
  bne unit_16_end
  stz 0
  stz 2
  inc.w gen + 4
  lda.w #FIELD_2
  tcd
unit_16_end:
  rts

unit_32:                 ; 32 bit A, X and Y
  ROW_32(0)
  ROW_32(20)
  tdc
  clc
  adc.l #2 * ROW
  tcd
  cmp.l #FIELD_3 + STEPS * ROW
  bne unit_32_end
  stz 0
  inc.w gen + 8
  lda.l #FIELD_3
  tcd
unit_32_end:
unit_empty:
  rts

;; ---- The clock ----
;; A transfer on SPI port 1 with the largest divisor and chip select off takes 18 x 256 clocks.
;; It ends at a fixed time after the end of the transfer before, if the program starts it soon.
;; So: wait for an end, start the next transfer, work, then count the turns of a loop until
;; it ends. More work gives fewer turns. An empty unit gives the turns for no work.

.macro CLOCK_START       ; 8 bit A
.scope
wait:
  lda SPI_CTL_1
  bne wait
  lda.b #START_1
  sta SPI_CTL_1
.ends
.endm

.macro CLOCK_END         ; 8 bit A, 32 bit X
.scope
  ldx.l #0
  ldy.l #0
spin:
  inx
  lda.w SPI_CTL_1, y     ; the index makes a turn 1 clock longer: 23. This is odd and prime, so
  bne spin               ; the ends come at all places of the loop, and the errors cancel
  lda.b #START_1         ; the next unit waits for the end of this transfer
  sta SPI_CTL_1
  stx.w spins
.ends
.endm

.macro TIME_8(work)
  CLOCK_START
  pei (dreg + 0)
  pld
  sep #0x41
  XFE                    ; E8 = 1, E16 = 1
  jsr work
  sec
  clv
  XFE                    ; E8 = 1, E16 = 0
  rep #0x10
  CLOCK_END
.endm

.macro TIME_16(work)
  CLOCK_START
  pei (dreg + 4)
  pld
  sep #0x40
  clc
  XFE                    ; E8 = 0, E16 = 1
  rep #0x30
  jsr work
  sec
  clv
  XFE                    ; E8 = 1, E16 = 0
  sep #0x20
  CLOCK_END
.endm

.macro TIME_32(work)
  CLOCK_START
  pei (dreg + 8)
  pld
  rep #0x30
  jsr work
  sep #0x20
  CLOCK_END
.endm

;; Run one unit and count its turns. 8 bit A, 32 bit X. X = 2 x lane, + 6 for an empty unit.
run_unit:
  jsr (unit_table, x)
  phd
  pea 0
  pld
  ldx lane
  pla
  sta dreg, x
  pla
  sta dreg + 1, x
  rts
time_8:
  TIME_8(unit_8)
  rts
time_16:
  TIME_16(unit_16)
  rts
time_32:
  TIME_32(unit_32)
  rts
empty_8:
  TIME_8(unit_empty)
  rts
empty_16:
  TIME_16(unit_empty)
  rts
empty_32:
  TIME_32(unit_empty)
  rts

;; ---- Main program: 65832 mode with E8 = 1. A has 8 or 32 bits, X and Y have 32 bits ----
start:
  sei
  clc
  xce
  sec
  clv
  XFE
  rep #0x30
  ldx.l #0x01ff
  txs
  lda.l #0
  tcd
  sta races
  sep #0x20
  lda.b #1
  sta SPI_IO_1           ; the text LCD does not listen to the clock
  lda.b #7
  sta SPI_DIV_1
  stz SPI_DIV_0
  jsr lcd_init
  jsr calibrate

race:
  jsr prepare
  jsr print_intro
picture_loop:
  jsr run_lanes
  jsr draw
  jsr show_board
picture_done:            ; check.py stops here
  rep #0x20
  lda gen + 0
  cmp.l #GENERATIONS
  bne picture_loop_1
  lda gen + 4
  cmp.l #GENERATIONS
  bne picture_loop_1
  lda gen + 8
  cmp.l #GENERATIONS
  beq race_end
picture_loop_1:
  sep #0x20
  bra picture_loop

race_end:
  sep #0x20
  jsr results
  jsr show_board
race_done:               ; check.py stops here
  rep #0x20
  inc races
  lda.l #HOLD
hold_loop:
  dec
  bne hold_loop
  sep #0x20
  jmp race

;; Count the loop turns of 64 empty units for each lane. 8 bit A.
calibrate:
  ldx.l #0
calibrate_lane:
  stx lane
  rep #0x20
  stz empty, x
  lda.l #64
  sta rows
  sep #0x20
  lda.b #START_1
  sta SPI_CTL_1
calibrate_loop:
  rep #0x20
  lda lane
  lsr
  clc
  adc.l #6
  tax
  sep #0x20
  jsr run_unit
  rep #0x20
  lda spins
  clc
  adc empty, x
  sta empty, x
  dec rows
  sep #0x20
  bne calibrate_loop
  inx
  inx
  inx
  inx
  cpx.l #12
  bne calibrate_lane
  rts

;; Start pattern in all lanes, counters = 0. 8 bit A.
prepare:
  rep #0x20
  ldx.l #FIELD_1
prepare_clear:
  stz.w 0, x
  inx
  inx
  inx
  inx
  cpx.l #picture
  bne prepare_clear
  ldx.l #0
  ldy.l #0
prepare_row:             ; X = 20 x row, Y = 4 x row
  lda.w pattern, y
  sta.w FIELD_1 + 2 * ROW, x
  sta.w FIELD_2 + 2 * ROW, x
  sta.w FIELD_3 + 2 * ROW, x
  sta.w picture + 0x000, y
  sta.w picture + 0x100, y
  sta.w picture + 0x200, y
  txa
  clc
  adc.l #ROW
  tax
  iny
  iny
  iny
  iny
  cpy.l #256
  bne prepare_row
  lda.l #0
  sta allow
  ldx.l #8
prepare_lane:
  stz gen, x
  stz used, x
  stz speeds, x
  stz sums, x
  dex
  dex
  dex
  dex
  bpl prepare_lane
  lda.l #FIELD_1
  sta dreg + 0
  lda.l #FIELD_2
  sta dreg + 4
  lda.l #FIELD_3
  sta dreg + 8
  sep #0x20
  rts

;; Give each lane its CPU time for one picture. 8 bit A.
run_lanes:
  rep #0x20
  lda allow
  clc
  adc.l #BUDGET * 64
  sta allow
  stz units
  ldx.l #0
  sep #0x20
  lda.b #START_1
  sta SPI_CTL_1
lane_loop:
  stx lane
  rep #0x20
  lda gen, x
  cmp.l #GENERATIONS
  beq lane_next          ; this lane is at the finish
  sta seen
  lda used, x
  cmp allow
  bcs lane_next          ; its time is used
  txa
  lsr
  tax
  sep #0x20
  jsr run_unit
  rep #0x20
  inc units
  ;; used = used + (empty - 64 x turns) x 23: a turn has 23 clocks
  lda spins
  asl
  asl
  asl
  asl
  asl
  asl
  sta temp
  lda empty, x
  sec
  sbc temp
  sta temp
  asl
  clc
  adc temp               ; 3
  asl
  asl
  asl
  sec
  sbc temp               ; 23
  clc
  adc used, x
  sta used, x
  lda gen, x
  cmp seen
  beq lane_again
  jsr copy_lane          ; a generation is complete
lane_again:
  ldx lane
  sep #0x20
  bra lane_loop
lane_next:
  inx
  inx
  inx
  inx
  sep #0x20
  cpx.l #12
  bne lane_loop
  ;; Empty units, until each picture takes the same time.
lane_fill:
  rep #0x20
  lda units
  cmp.l #UNITS
  inc units
  sep #0x20
  bcs lane_end
  CLOCK_START
  CLOCK_START
  bra lane_fill
lane_end:
  rts

;; Copy the cells of a lane to its picture. 32 bit A, X = 4 x lane. Then start the clock again.
copy_lane:
  phx
  lda.w field_table, x
  pha
  txa                    ; 4 x lane x 64
  asl
  asl
  asl
  asl
  asl
  asl
  tay
  plx
  lda.l #64
  sta rows
copy_loop:
  lda.w 0, x
  sta.w picture, y
  txa
  clc
  adc.l #ROW
  tax
  iny
  iny
  iny
  iny
  dec rows
  bne copy_loop
  sep #0x20
  CLOCK_START
  rep #0x20
  plx
  rts

;; ---- Color LCD ----

;; Draw the 3 lanes. The code is the same for all. 8 bit A.
draw:
  lda.b #LCD_RES
  sta SPI_IO
  lda.b #0x15
  jsr lcd_byte
  lda.b #0
  jsr lcd_byte
  lda.b #95
  jsr lcd_byte
  lda.b #0x75
  jsr lcd_byte
  lda.b #0
  jsr lcd_byte
  lda.b #63
  jsr lcd_byte
  lda.b #LCD_RES + LCD_DC
  sta SPI_IO
  ldy.l #0               ; 4 x row
draw_row:
  ldx.l #0
draw_lane:               ; X = 4 x lane
  stx lane
  rep #0x20
  txa
  asl
  asl
  asl
  asl
  asl
  asl
  sta temp
  tya
  clc
  adc temp
  tax
  lda.w picture, x
  sta cells
  lda.w background, x
  sta back
  lda lane
  cpy.l #8               ; the first 2 rows are the finish line
  bcs draw_colors
  adc.l #24
  bra draw_colors_1
draw_colors:
  ldx lane
  pha
  lda gen, x
  cmp.l #GENERATIONS
  pla
  bcc draw_colors_1
  adc.l #11              ; and the carry: 12
draw_colors_1:
  tax
  lda.w palette, x
  sta colors
  lda.l #0
  sep #0x20
  ldx.l #3
draw_byte:               ; bit 31 is the left cell
  phx
  lda cells, x
  sta cells + 3
  lda back, x
  sta back + 3
  phy
  ldy.l #8
  ora cells + 3
  bne draw_pixel
draw_empty:              ; the same color 8 times: this is most of the picture
  lda colors
  sta SPI_TX_0
  lda.b #SPI_START
  sta SPI_CTL_0
  dey
  bne draw_empty
  bra draw_byte_end
draw_pixel:
  lda.b #0
  asl back + 3
  rol
  asl cells + 3
  rol
  tax
  lda colors, x
  sta SPI_TX_0
  lda.b #SPI_START
  sta SPI_CTL_0          ; the transfer is complete before the next pixel is ready
  dey
  bne draw_pixel
draw_byte_end:
  ply
  plx
  dex
  bpl draw_byte
  ldx lane
  inx
  inx
  inx
  inx
  cpx.l #12
  beq draw_next
  jmp draw_lane
draw_next:
  iny
  iny
  iny
  iny
  cpy.l #256
  beq draw_end
  jmp draw_row
draw_end:
  rts

;; Send A to the color LCD.
lcd_byte:
  sta SPI_TX_0
  lda.b #SPI_START
  sta SPI_CTL_0
lcd_wait:
  lda SPI_CTL_0
  bne lcd_wait
  rts

lcd_init:
  lda.b #LCD_CS
  sta SPI_IO
  ldx.l #1000
  jsr delay
  lda.b #LCD_CS + LCD_RES
  sta SPI_IO
  ldx.l #1000
  jsr delay
  lda.b #LCD_RES
  sta SPI_IO
  ldy.l #0
lcd_init_loop:
  lda.w init_commands, y
  jsr lcd_byte
  iny
  cpy.l #init_end - init_commands
  bne lcd_init_loop
  rts

delay:
  dex
  bne delay
  rts

;; ---- Text ----

;; Fill the text LCD: generations and CPU time of each lane. 8 bit A.
show_board:
  ldx.l #79
board_copy:
  lda.w board_text, x
  sta.w board, x
  dex
  bpl board_copy
  lda speeds
  beq board_numbers      ; 0: the race is not over
  ldx.l #19
board_name:
  lda.w speed_text, x
  sta.w board + 60, x
  dex
  bpl board_name
board_numbers:
  rep #0x20
  ldx.l #0
board_lane:
  stx lane
  lda gen, x
  ldy.w board_place, x   ; the last digit of this lane in line 2
  jsr decimal
  ldx lane
  lda used, x
  jsr shift_6
  jsr to_bcd
  jsr shift_6            ; without the last 3 digits
  jsr shift_6
  sta bcd
  ldx lane
  ldy.w board_place, x
  jsr plus_20
  jsr decimal_loop
  ldx lane
  lda speeds, x
  beq board_next
  ldy.w board_place, x
  jsr plus_20
  jsr plus_20
  jsr ratio
board_next:
  ldx lane
  inx
  inx
  inx
  inx
  cpx.l #12
  bne board_lane
  sep #0x20
board_send:              ; the clock is not in use now
  lda SPI_CTL_1
  bne board_send
  stz SPI_DIV_1
  stz SPI_IO_1
  ldx.l #0
board_loop:
  lda.w board, x
  sta SPI_TX_1
  lda.b #SPI_START
  sta SPI_CTL_1
board_wait:
  lda SPI_CTL_1
  bne board_wait
  inx
  cpx.l #80
  bne board_loop
  lda.b #1
  sta SPI_IO_1
  lda.b #7
  sta SPI_DIV_1
  rts

;; Send the text before a race. 8 bit A.
print_intro:
  ldx.l #intro_text
  bra print
;; Send the text at X until a 0.
print:
  lda.w 0, x
  beq print_end
  jsr putc
  inx
  bra print
print_end:
  rts
putc:
  pha
putc_wait:
  lda UART_CTL
  and.b #UART_TX_BUSY
  bne putc_wait
  pla
  sta UART_TX
  rts

;; Checksums, speeds and the table of the results. 8 bit A.
results:
  rep #0x20
  ldx.l #0               ; X = 4 x row, for all 3 lanes
results_sum:
  lda sums + 0
  jsr rotate
  clc
  adc.w picture + 0x000, x
  sta sums + 0
  lda sums + 4
  jsr rotate
  clc
  adc.w picture + 0x100, x
  sta sums + 4
  lda sums + 8
  jsr rotate
  clc
  adc.w picture + 0x200, x
  sta sums + 8
  inx
  inx
  inx
  inx
  cpx.l #256
  bne results_sum

  ldx.l #0
results_speed:           ; 100 x clocks of lane 1 / clocks of this lane, rounded
  stx lane
  lda used, x
  jsr shift_6
  sta number
  lda used + 0
  jsr shift_6
  jsr times_100
  sta temp
  lda number
  lsr
  clc
  adc temp
  ldy.l #0xffffffff
results_divide:
  iny
  sec
  sbc number
  bcs results_divide
  sty speeds, x
  inx
  inx
  inx
  inx
  cpx.l #12
  bne results_speed

  sep #0x20
  ldx.l #table_text
  jsr print
  rep #0x20
  ldx.l #0
results_line:
  stx lane
  sep #0x20
  ldx.l #0
results_copy:
  lda.w line_text, x
  sta.w line, x
  inx
  cpx.l #line_end - line_text
  bne results_copy
  rep #0x20
  ldx lane
  lda.w bits_table, x
  ldy.l #line + 3
  jsr decimal
  ldx lane
  lda used, x
  jsr shift_6
  ldy.l #line + 18
  jsr decimal
  ldx lane
  lda used, x            ; clocks of one generation, rounded
  jsr shift_6
  clc
  adc.l #GENERATIONS / 2
  ldy.l #0xffffffff
results_one:
  iny
  sec
  sbc.l #GENERATIONS
  bcs results_one
  tya
  ldy.l #line + 34
  jsr decimal
  ldx lane
  lda speeds, x
  ldy.l #line + 45
  jsr ratio
  ldx lane
  lda sums, x
  ldy.l #line + 61
  jsr hex
  sep #0x20
  ldx.l #line
  jsr print
  rep #0x20
  ldx lane
  inx
  inx
  inx
  inx
  cpx.l #12
  beq results_compare
  jmp results_line
results_compare:
  ldx.l #same_text
  lda sums + 0
  cmp sums + 4
  bne results_wrong
  cmp sums + 8
  beq results_print
results_wrong:
  ldx.l #wrong_text
results_print:
  sep #0x20
  jmp print

;; ---- Numbers. A, X and Y have 32 bits ----

rotate:                  ; A = A x 2, and bit 31 goes to bit 0
  asl
  adc.l #0
  rts

shift_6:                 ; A = A / 64
  lsr
  lsr
  lsr
  lsr
  lsr
  lsr
  rts

times_100:
  asl
  asl
  sta temp               ; 4
  asl
  asl
  asl
  sta product         ; 32
  asl                    ; 64
  clc
  adc product
  clc
  adc temp
  rts

plus_20:                 ; Y = Y + 20
  pha
  tya
  clc
  adc.l #20
  tay
  pla
  rts

;; A to 8 decimal digits in bcd. One 32 bit decimal add for each bit.
to_bcd:
  sta number
  stz bcd
  ldx.l #32
  sed
bcd_loop:
  asl number
  lda bcd
  adc bcd
  sta bcd
  dex
  bne bcd_loop
  cld
  lda bcd
  rts

;; Write A as a decimal number. Y is the place of the last digit.
decimal:
  jsr to_bcd
decimal_loop:
  jsr digit
  bne decimal_loop
  rts

;; Write A = 253 as 2.53
ratio:
  jsr to_bcd
  jsr digit
  jsr digit
  sep #0x20
  lda.b #0x2e
  sta.w 0, y
  dey
  rep #0x20
  bra decimal_loop

;; Write the last digit of bcd and remove it. Z = 1: no more digits.
digit:
  lda bcd
  and.l #15
  tax
  sep #0x20
  lda.w digits, x
  sta.w 0, y
  dey
  rep #0x20
  lda bcd
  lsr
  lsr
  lsr
  lsr
  sta bcd
  rts

hex:                     ; write A as 8 digits
  sta bcd
  lda.l #8
  sta number
hex_loop:
  jsr digit
  dec number
  bne hex_loop
  rts

interrupt:               ; the program uses no interrupt
  rti

;; Addresses for check.py
.org 0xff00
  .dw unit_8, unit_8_end, unit_16, unit_16_end, unit_32, unit_32_end
  .dw picture_done, race_done, pattern, background, palette

.org 0xffd4              ; 65832
  .dw interrupt, interrupt, 0, interrupt, 0, interrupt
.org 0xffe4              ; 65816
  .dw interrupt, interrupt, 0, interrupt, 0, interrupt
.org 0xfff4              ; 6502 emulation
  .dw interrupt, 0, 0, interrupt, 0, interrupt
