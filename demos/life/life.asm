;; Conway's Game of Life on the color LCD of the monitor design: 96 x 64 cells.
;;
;; One row is three 32 bit words. The left cell is bit 31. The program never looks at one cell to
;; find its next state. It adds the 8 neighbors of 32 cells at the same time, with AND, EOR and ORA:
;; bit n of each word belongs to cell n.
;;
;; The field has no edge: the left side touches the right side, and the top touches the bottom.
;;
;; S1 (IRQ) or S2 (NMI): the next pattern. A new pattern also comes when the picture repeats itself,
;; and after 3000 generations.
;;
;; The CPU stays in the 65832 mode with E8 = 1: A, X and Y have 32 bits.

.65832

SPI_TX    equ 0x8001       ; port 0: the color LCD
SPI_CTL   equ 0x8003
SPI_DIV   equ 0x8005
LCD_PINS  equ 0x800a       ; bit 0: reset, active low. Bit 1: data, not command. Bit 2: chip select, active low
UART_TX   equ 0x800b
UART_CTL  equ 0x800d
TEXT_LCD  equ 0x800e       ; port 1: the text LCD
TEXT_CTL  equ 0x8010
TEXT_CS   equ 0x8011
TEXT_DIV  equ 0x8012

;; One 32 bit store to 0x8000 writes 0x8000 to 0x8003: the color goes to SPI_TX, and the 2 to
;; SPI_CTL starts the transfer. So one instruction sends one pixel. The transfer needs 19 clocks
;; (src/spi.v) and the instruction 22, so the program does not have to wait.
PIXEL     equ 0x8000
BLACK     equ 0x02000000   ; colors: RRRGGGBB in bits 15:8
NEW       equ 0x0200ff00   ; white
ALIVE     equ 0x02005c00   ; green
GHOST     equ 0x02000200   ; blue

;; ---- Memory ----
;; Each row of the field has a record of 80 bytes. D points to a record, so all rows use the same
;; short direct page addresses. Records 1 to 64 are the field. Record 0 has the sums of row 64, and
;; record 65 those of row 1.
ONES      equ 0            ; 3 words: left + cell + right, bit 0 of the sum
TWOS      equ 12           ; 3 words: bit 1 of the sum
CELL      equ 24           ; 3 words: the cells
TRAIL     equ 36           ; 3 words: the cells that were alive a moment ago
SIDE1     equ 48           ; 3 words: left + right, bit 0 of the sum
SIDE2     equ 60           ; 3 words: bit 1 of the sum
TEMP      equ 72           ; 2 words
RECORD    equ 80
UP        equ 0            ; when D points to the row above
MID       equ RECORD
DOWN      equ 2 * RECORD

FIELD     equ 0x0400       ; record 0
ROW_1     equ FIELD + RECORD
ROW_64    equ FIELD + 64 * RECORD
FIELD_END equ FIELD + 65 * RECORD
MEM_END   equ FIELD + 66 * RECORD

;; These are above 0x00ff, so the assembler takes 16 bit addresses for them: D does not count.
count     equ 0x0100       ; generation, 8 decimal digits
next      equ 0x0104       ; not 0: a button wants a new pattern
pattern   equ 0x0108       ; number of the pattern * 4
random    equ 0x010c       ; the last random number
fade      equ 0x0110       ; the cells that keep their trail
sum       equ 0x0114       ; sum of all cells, to find out if the picture repeats itself
until_sum equ 0x0118       ; generations until the next sum
char      equ 0x011c       ; address of the next character for the serial port
rows      equ 0x0120
repeat    equ 0x0124
copies    equ 0x0128
place     equ 0x012c
line      equ 0x0140       ; the text with the generation

LIMIT     equ 0x3000       ; decimal

.org 0x4000
  jmp start

;; ---- Data ---- (before the code that reads it)

lcd_commands:              ; as in test/winbond_lcd.asm, but with 1 byte for each pixel
  .db 0xae, 0xa0, 0x32, 0xa1, 0x00, 0xa2, 0x00, 0xa4, 0xa8, 0x3f, 0xad, 0x8e, 0xb0, 0x0b
  .db 0xb1, 0x31, 0xb3, 0xf0, 0x8a, 0x64, 0x8b, 0x78, 0x8c, 0x64, 0xbb, 0x3a, 0xbe, 0x3e
  .db 0x87, 0x06, 0x81, 0x91, 0x82, 0x50, 0x83, 0x7d, 0x15, 0, 95, 0x75, 0, 63, 0xaf
lcd_commands_end:

title:                     ; 12 clears the text of page 2
  .db 12
  .db "GAME OF LIFE on the W65C832: 96 x 64 cells, each row is three 32 bit words", 10
  .db "One 32 bit register holds 32 cells. AND, OR, EOR and shifts give the next", 10
  .db "state of all 32 together. With 8 bit registers this needs 2.6 x the clocks.", 10
  .db "White: a new cell.  Green: it lives on.  Blue: it was alive a moment ago.", 10
  .db "S1 or S2: the next pattern", 10, 10, 0
pattern_text:
  .db "Pattern: ", 0
new_line:
  .db 10, 0
line_text:
  .db 13, "Generation "
line_digits:               ; 8 digits and a 0
DIGITS    equ line + (line_digits - line_text)

lcd_title:
  .db "|-    GAME OF LIFE    32 cells at one timePattern:            ", 0

;; A pattern: a name with 20 characters and a 0. The address of the cells of its first row. Its number of
;; rows. How many times each row comes. Then 3 words for each row. 0 rows: random cells.
pattern_65832:
  .db "65832               ", 0
  .dc32 ROW_1 + 20 * RECORD + CELL, 7, 3
  .dc32 0b00000011111111111111100111111111, 0b11111100111111111111111001111111, 0b11111111001111111111111110000000
  .dc32 0b00000011100000000000000111000000, 0b00000000111000000000111000000000, 0b00000111000000000000001110000000
  .dc32 0b00000011100000000000000111000000, 0b00000000111000000000111000000000, 0b00000111000000000000001110000000
  .dc32 0b00000011111111111111100111111111, 0b11111100111111111111111000001111, 0b11111111001111111111111110000000
  .dc32 0b00000011100000000011100000000000, 0b00011100111000000000111000000000, 0b00000111001110000000000000000000
  .dc32 0b00000011100000000011100000000000, 0b00011100111000000000111000000000, 0b00000111001110000000000000000000
  .dc32 0b00000011111111111111100111111111, 0b11111100111111111111111001111111, 0b11111111001111111111111110000000
pattern_gun:
  .db "Gosper glider gun   ", 0
  .dc32 ROW_1 + 4 * RECORD + CELL, 9, 1
  .dc32 0b00000000000000000000000000100000, 0b00000000000000000000000000000000, 0b00000000000000000000000000000000
  .dc32 0b00000000000000000000000010100000, 0b00000000000000000000000000000000, 0b00000000000000000000000000000000
  .dc32 0b00000000000000110000001100000000, 0b00001100000000000000000000000000, 0b00000000000000000000000000000000
  .dc32 0b00000000000001000100001100000000, 0b00001100000000000000000000000000, 0b00000000000000000000000000000000
  .dc32 0b00110000000010000010001100000000, 0b00000000000000000000000000000000, 0b00000000000000000000000000000000
  .dc32 0b00110000000010001011000010100000, 0b00000000000000000000000000000000, 0b00000000000000000000000000000000
  .dc32 0b00000000000010000010000000100000, 0b00000000000000000000000000000000, 0b00000000000000000000000000000000
  .dc32 0b00000000000001000100000000000000, 0b00000000000000000000000000000000, 0b00000000000000000000000000000000
  .dc32 0b00000000000000110000000000000000, 0b00000000000000000000000000000000, 0b00000000000000000000000000000000
pattern_acorn:
  .db "Acorn, 7 cells      ", 0
  .dc32 ROW_1 + 30 * RECORD + CELL, 3, 1
  .dc32 0b00000000000000000000000000000000, 0b00000000000001000000000000000000, 0b00000000000000000000000000000000
  .dc32 0b00000000000000000000000000000000, 0b00000000000000010000000000000000, 0b00000000000000000000000000000000
  .dc32 0b00000000000000000000000000000000, 0b00000000000011001110000000000000, 0b00000000000000000000000000000000
pattern_random:
  .db "Random cells        ", 0
  .dc32 0, 0, 0
patterns:
  .dc32 pattern_65832, pattern_gun, pattern_acorn, pattern_random
patterns_end:

;; ---- Start ----

start:
  sec
  clv
  .db 0x42, 0xfb           ; xfe: 65832 mode, E8 = 1
  rep #0x30                ; A, X and Y have 32 bits
  ldx.l #0x1fff
  txs
  lda.l #0
  tcd
  stz next
  stz pattern
  stz count                ; a reset does not clear the RAM, and count changes the random cells
  lda.l #0x65832
  sta random
  lda.l #0xfffefffe        ; one cell of 16 loses its trail
  sta fade
  jsr lcd_start
  cli

new_pattern:
  stz next
  lda random               ; the time of the button makes the random cells different
  eor count
  bne new_random
  inc
new_random:
  sta random
  stz count
  stz sum
  lda.l #6
  sta until_sum
  jsr load_pattern
  jsr show_text
  jsr picture

  ;; Show the start for about 1 second.
  ldx.l #800000
pause:
  lda next
  bne pause_end
  dex
  bne pause
pause_end:

generation:
  lda next
  bne choose
  jsr add_sides
  jsr new_cells
calculated:
  sed                      ; 8 decimal digits with one addition
  lda count
  clc
  adc.l #1
  sta count
  cld
  jsr picture
generation_end:
  lda count
  cmp.l #LIMIT
  beq choose               ; for a pattern that never repeats itself

  ;; Each 6 generations: a sum of all cells. The same sum again: nothing new comes. This finds
  ;; pictures that repeat after 1, 2, 3 or 6 generations.
  dec until_sum
  bne generation
  lda.l #6
  sta until_sum
  jsr add_cells
  cmp sum
  sta sum
  bne generation

choose:
  lda pattern
  clc
  adc.l #4
  cmp.l #patterns_end - patterns
  bne choose_end
  lda.l #0
choose_end:
  sta pattern
  jmp new_pattern

;; IRQ and NMI. They come at any time: A can have 8 or 32 bits, and D can point to a row. So the
;; handler uses no register, and the address of next has 16 bits. RTI gives the flags back.
button:
  inc next
  rti

;; ---- The next generation ----

.macro next_row(end)
  tdc
  clc
  adc.l #RECORD
  tcd
  cmp.l #end
.endm

;; East is the cell on the right side: all 32 cells move one place to the left. The bit that is
;; missing comes with the carry from the word on the right side.
.macro add_word(word)
  lda CELL + word
  rol                      ; the 32 cells on the right side
  tax
  and SIDE1 + word         ; and those on the left side
  sta SIDE2 + word
  txa
  eor SIDE1 + word
  sta SIDE1 + word
  tax
  eor CELL + word
  sta ONES + word
  txa
  and CELL + word
  ora SIDE2 + word
  sta TWOS + word
.endm

;; For each row: SIDE = left + right, and ONES, TWOS = left + cell + right.
add_sides:
  lda.l #ROW_1
  tcd
add_row:
  lda CELL + 8
  lsr                      ; C = the last cell of the row: it is on the left of the first one
  lda CELL
  ror
  sta SIDE1
  lda CELL + 4
  ror
  sta SIDE1 + 4
  lda CELL + 8
  ror
  sta SIDE1 + 8
  lda CELL
  asl                      ; C = the first cell of the row
  add_word(8)
  add_word(4)
  add_word(0)
  next_row(FIELD_END)
  beq add_edges
  jmp add_row
add_edges:                 ; row 64 is above row 1, and row 1 is below row 64
  lda.l #23
  ldx.l #ROW_64
  ldy.l #FIELD
  .db 0x54                 ; mvn, 32 bit form
  lda.l #23
  ldx.l #ROW_1
  ldy.l #FIELD_END
  .db 0x54
  rts

;; 32 new cells. The neighbors are the row above (0 to 3), the two sides (0 to 2) and the row below
;; (0 to 3). ONES and SIDE1 count 1, TWOS and SIDE2 count 2.
;; A cell is alive if it has 3 neighbors, or if it has 2 and is alive now.
.macro new_word(word)
  lda UP + ONES + word
  eor DOWN + ONES + word
  tax
  eor MID + SIDE1 + word
  sta MID + TEMP           ; the number of neighbors is odd
  txa
  and MID + SIDE1 + word
  sta MID + TEMP + 4
  lda UP + ONES + word
  and DOWN + ONES + word
  ora MID + TEMP + 4
  tay                      ; the carry: it counts 2
  ;; Now 4 bits count 2 each. For 2 or 3 neighbors, exactly one of them must be 1.
  and MID + SIDE2 + word
  sta MID + TEMP + 4
  lda UP + TWOS + word
  and DOWN + TWOS + word
  ora MID + TEMP + 4
  eor.l #0xffffffff
  sta MID + TEMP + 4       ; no pair has two 1 bits
  tya
  eor MID + SIDE2 + word
  eor UP + TWOS + word
  eor DOWN + TWOS + word   ; one or three of them are 1
  and MID + TEMP + 4
  sta MID + TEMP + 4       ; 2 or 3 neighbors
  lda MID + TEMP
  ora MID + CELL + word
  and MID + TEMP + 4
  sta MID + CELL + word
.endm

new_cells:
  lda.l #FIELD
  tcd
new_row:
  new_word(0)
  new_word(4)
  new_word(8)
  next_row(ROW_64)
  beq new_cells_end
  jmp new_row
new_cells_end:
  rts

;; ---- The picture ----

.macro asl_4
  asl
  asl
  asl
  asl
.endm

;; 16 pixels. A: 16 cells in bits 31:16, and their trails in bits 15:0.
.macro draw_cell
.scope
  asl                      ; C = the cell. Its trail goes to bit 16
  bcs lives
  bit.l #0x00010000
  bne ghost
  sty PIXEL
  bra done
lives:
  ldx.l #ALIVE
  bit.l #0x00010000
  bne send
  ldx.l #NEW
  bra send
ghost:
  ldx.l #GHOST
send:
  stx PIXEL
done:
.ends
.endm

.macro black_8
  sty PIXEL
  sty PIXEL
  sty PIXEL
  sty PIXEL
  sty PIXEL
  sty PIXEL
  sty PIXEL
  sty PIXEL
.endm

.macro draw_4
  draw_cell
  draw_cell
  draw_cell
  draw_cell
.endm

draw_16:
  cmp.l #0
  bne draw_cells           ; most groups are empty: only black
  black_8
  black_8
  rts
draw_cells:
  bit.l #0xff00ff00        ; the left 8 cells and their trails
  bne draw_left
  black_8
  asl_4
  asl_4
  jmp draw_right
draw_left:
  draw_4
  draw_4
draw_right:                ; the right 8 cells are now at the place of the left ones
  bit.l #0xff00ff00
  bne draw_last
  black_8
  rts
draw_last:
  draw_4
  draw_4
  rts

.macro draw_word(word)
  lda CELL + word
  sta TEMP + 4
  lda TRAIL + word
  sta TEMP + 2
  lda TEMP + 4             ; the upper halves of the two words
  jsr draw_16
  lda TRAIL + word
  sta TEMP
  lda CELL + word
  sta TEMP + 2
  lda TEMP                 ; the lower halves
  jsr draw_16
  lda TRAIL + word
  and fade
  ora CELL + word
  sta TRAIL + word
.endm

;; Send all 6144 pixels. The LCD goes back to the first pixel after the last one.
picture:
  ldx char                 ; a new text only if the old one is complete
  lda 0, x
  and.l #0xff
  bne picture_start
  jsr make_line
picture_start:
  lda.l #ROW_1
  tcd
  ldy.l #BLACK
picture_row:
  draw_word(0)
  draw_word(4)
  draw_word(8)
  lda fade                 ; the next row fades at another place
  asl
  adc.l #0
  asl
  adc.l #0
  asl
  adc.l #0
  sta fade
  ;; One character of the text for each row, if the serial port is free. So the program never
  ;; waits for the port.
picture_text:
  sep #0x20
  lda UART_CTL
  lsr
  bcs picture_next
  ldx char
  lda.l 0, x
  beq picture_next
  sta UART_TX
  inx
  stx char
picture_next:
  rep #0x20
  next_row(FIELD_END)
  beq picture_end
  jmp picture_row
picture_end:
  lda fade
  asl
  adc.l #0
  sta fade
  lda.l #0
  tcd
  rts

;; ---- Text ----

;; The digits of count, with spaces in place of the first zeros.
make_line:
  lda.l #line_digits - line_text - 1
  ldx.l #line_text
  ldy.l #line
  .db 0x54                 ; mvn, 32 bit form
  lda count
  sta rows
  ldx.l #0
  ldy.l #0x20              ; a space, until the first digit that is not 0
make_digit:
  lda.l #0                 ; the upper digit of rows goes to A
  asl rows
  rol
  asl rows
  rol
  asl rows
  rol
  asl rows
  rol
  cmp.l #0
  bne make_zero
  cpx.l #7
  beq make_zero
  tya
  bra make_store
make_zero:
  ldy.l #0x30
  ora.l #0x30
make_store:
  sep #0x20
  sta DIGITS, x
  rep #0x20
  inx
  cpx.l #8
  bne make_digit
  stz DIGITS + 8
  lda.l #line
  sta char
  rts

;; Clear the text, and write the title and the name of the pattern on page 2 and on the text LCD.
show_text:
  ldx.l #title
  jsr print
  ldx.l #pattern_text
  jsr print
  ldx pattern
  lda patterns, x
  tax
  jsr print
  ldx.l #new_line
  jsr print
  stx char                 ; X points to the 0 at the end: no text waits
  ldx.l #lcd_title
  jsr print_lcd
  ldx pattern
  lda patterns, x
  tax
  jmp print_lcd

;; Send the text at X to the serial port. X stops at the 0.
print:
  sep #0x20
print_wait:
  lda UART_CTL
  lsr
  bcs print_wait
  lda 0, x
  beq print_end
  sta UART_TX
  inx
  bra print_wait
print_end:
  rep #0x20
  rts

;; Send the text at X to the text LCD. Again one store: the character, and the 2 that starts it.
print_lcd:
  lda 0, x
  and.l #0xff
  beq print_lcd_end
  ora.l #0x00020000
  sta TEXT_LCD
print_lcd_wait:
  lda TEXT_CTL
  lsr
  bcs print_lcd_wait
  inx
  bra print_lcd
print_lcd_end:
  rts

lcd_start:
  sep #0x20
  stz SPI_DIV              ; the fastest clock: 2 clocks of the CPU for each bit
  stz TEXT_DIV
  lda.b #1
  sta TEXT_CS
  stz TEXT_CS              ; the text LCD is selected all the time
  stz LCD_PINS             ; reset of the color LCD
  ldx.l #1000
lcd_reset:
  dex
  bne lcd_reset
  lda.b #1
  sta LCD_PINS             ; end of the reset, commands, the LCD is selected all the time
  ldx.l #0
lcd_command:
  lda lcd_commands, x
  sta SPI_TX
  lda.b #2
  sta SPI_CTL
lcd_wait:
  lda SPI_CTL
  lsr
  bcs lcd_wait
  inx
  cpx.l #lcd_commands_end - lcd_commands
  bne lcd_command
  lda.b #3
  sta LCD_PINS             ; from here on all bytes are pixels
  rep #0x20
  rts

;; ---- Patterns ----

load_pattern:
  ldx.l #MEM_END - FIELD - 4
load_clear:
  stz FIELD, x
  dex
  dex
  dex
  dex
  bpl load_clear
  ldx pattern
  lda patterns, x
  tax
  lda 21, x                ; D = 0, so this is the word at X + 21
  sta place
  lda 29, x
  sta copies
  lda 25, x
  beq random_cells
  sta rows
  txa
  clc
  adc.l #33
  tax
load_row:
  lda copies
  sta repeat
load_copy:
  phx
  lda.l #11                ; 12 bytes
  ldy place
  .db 0x54                 ; mvn, 32 bit form
  lda place
  clc
  adc.l #RECORD
  sta place
  txy
  plx
  dec repeat
  bne load_copy
  tyx
  dec rows
  bne load_row
  bra load_trail

random_cells:
  ldx.l #ROW_1
random_row:
  jsr random_word
  sta CELL, x
  jsr random_word
  sta CELL + 4, x
  jsr random_word
  sta CELL + 8, x
  txa
  clc
  adc.l #RECORD
  tax
  cpx.l #FIELD_END
  bne random_row

load_trail:                ; at the start no cell is new
  lda.l #ROW_1
  tcd
load_trail_row:
  lda CELL
  sta TRAIL
  lda CELL + 4
  sta TRAIL + 4
  lda CELL + 8
  sta TRAIL + 8
  next_row(FIELD_END)
  bne load_trail_row
  lda.l #0
  tcd
  rts

.macro lsr_4
  lsr
  lsr
  lsr
  lsr
.endm

;; The next random number, 32 bits: "xorshift" with 13, 17 and 5.
random_word:
  lda random
  asl_4
  asl_4
  asl_4
  asl
  eor random
  sta random
  lsr_4
  lsr_4
  lsr_4
  lsr_4
  lsr
  eor random
  sta random
  asl_4
  asl
  eor random
  sta random
  rts

;; A sum of all words of the field. ROL makes the row count too.
add_cells:
  ldx.l #ROW_1
  lda.l #0
add_cells_row:
  asl
  adc CELL, x
  adc CELL + 4, x
  adc CELL + 8, x
  tay
  txa
  clc
  adc.l #RECORD
  tax
  tya
  cpx.l #FIELD_END
  bne add_cells_row
  cmp.l #0
  rts

;; The vectors of the 65832 mode.
.org 0xffda
  .dw button               ; NMI
.org 0xffde
  .dw button               ; IRQ
;; After a reset the CPU is in the 6502 mode until XFE. S2 can come there too.
.org 0xfffa
  .dw button               ; NMI
