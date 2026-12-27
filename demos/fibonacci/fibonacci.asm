;; Fibonacci numbers up to 576 digits, for page 2 of the monitor design.
;;
;; Each number is the sum of the two numbers before it. The program adds in decimal mode: one
;; ADC with a 32 bit A adds 8 decimal digits. So the digits go to the screen as they are, with
;; no conversion, no multiplier and no division.
;;
;; The loop at add_32 adds 576 digits. INX and DEY do not change the carry, so the carry of one
;; ADC goes to the next ADC with no more work.
;;
;; S1 (IRQ): stop, and go on. S2 (NMI): other colors on the color LCD.
;;
;; Memory:
;;   0x0010  variables, see below
;;   0x0200  number A, 288 bytes, 2 digits in each byte, the last digits first
;;   0x0400  number B
;;   0x0600  the colors of the digits 0 to 9 and of an empty place
;;   0x0700  the digits of the present number, one in each byte, the first digit first
;;   0x4000  this program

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

;; Variables, 32 bits each, direct page. D is always 0. check.py reads and writes them.
HOLD    equ 0x10         ; + 1 for each press of S1. Odd = stop
COLORS  equ 0x14         ; + 1 for each press of S2
NEWEST  equ 0x18         ; the address of the present number: A or B
INDEX   equ 0x1c         ; the present number is F(INDEX). Decimal
PAGE    equ 0x20         ; the number of full lines on the next page, x 4
WAIT    equ 0x24         ; pictures until the program goes on
TEMP    equ 0x28
SEEN    equ 0x2c         ; not 0 after the first digit that is not 0
CELLS   equ 0x30         ; first digit of a line of the color LCD
CELLS_END equ 0x34
REPEAT  equ 0x38
LANE    equ 0x3c         ; 0, 4, 8: 8, 16, 32 bits
STEPS   equ 0x40         ; additions that are left
MARK    equ 0x44         ; additions until the next mark of the bar

A_NUMBER equ 0x0200
B_NUMBER equ 0x0400
OTHER   equ 0x0600       ; A_NUMBER xor B_NUMBER
SIZE    equ 288          ; bytes of a number
palette equ 0x0600
digits  equ 0x0700
COUNT   equ 576          ; digits of a number
EMPTY   equ 10           ; a place before the first digit

INTRO_WAIT equ 400       ; pictures. One picture needs 0.012 s
PAGE_WAIT  equ 700
RACE_WAIT  equ 900
ADDITIONS  equ 2756      ; from F(1) to F(2757)
LINES      equ 8         ; full lines of the last number

.org 0x4000
  jmp begin

;; Tables and data are before the code that reads them (docs/naken-asm.md).

;; Set up the LCD, with one byte for each pixel (remap 0x32).
lcd_setup:
  .db 0xae, 0xa0, 0x32, 0xa1, 0x00, 0xa2, 0x00, 0xa4, 0xa8, 0x3f, 0xad, 0x8e, 0xb0, 0x0b
  .db 0xb1, 0x31, 0xb3, 0xf0, 0x8a, 0x64, 0x8b, 0x78, 0x8c, 0x64, 0xbb, 0x3a, 0xbe, 0x3e
  .db 0x87, 0x06, 0x81, 0x91, 0x82, 0x50, 0x83, 0x7d, 0xaf
lcd_setup_end:

;; 96 x 54 pixels in the middle: 18 lines of 32 digits, 3 x 3 pixels for each digit.
lcd_window:
  .db 0x15, 0, 95, 0x75, 5, 58
lcd_window_end:

;; RRRGGGBB for the digits 0 to 9 and for an empty place. Bit 17 starts the SPI port.
colors:
  .dc32 0x20049, 0x20003, 0x20013, 0x2001f, 0x2001c, 0x200fc, 0x200f0, 0x200e0, 0x200e3, 0x200ff, 0x20000
  .dc32 0x20020, 0x20040, 0x20080, 0x200c0, 0x200e4, 0x200ec, 0x200f4, 0x200fc, 0x200fe, 0x200ff, 0x20000
  .dc32 0x20004, 0x20008, 0x2000c, 0x20010, 0x20014, 0x20018, 0x2001c, 0x2005d, 0x2009e, 0x200ff, 0x20000
  .dc32 0x20001, 0x20002, 0x20003, 0x20007, 0x2000b, 0x2000f, 0x20013, 0x20017, 0x2001f, 0x200ff, 0x20000
COLOR_SET equ 44

;; F(n) is the last number with 72, 144, ... 576 digits.
page_ends:
  .dc32 0x0346, 0x0690, 0x1035, 0x1379, 0x1724, 0x2068, 0x2413, 0x2757

page_digits:
  .dc32 0x072, 0x144, 0x216, 0x288, 0x360, 0x432, 0x504, 0x576

;; The clocks are measured in the simulation. check.py measures them again.
lcd_text:
  .db "|-"
  .db "576 + 576 DIGITS:   "
  .db " 8 bit: 15586 clocks"
  .db "16 bit:  9538 clocks"
  .db "32 bit:  6514 clocks", 0

intro_text:
  .db 13, 10, 12
  .db "W65C832: a 6502 with 32 bit registers. One ADC adds 8 decimal digits.", 13, 10
  .db "Fibonacci: each number is the sum of the two numbers before it.", 13, 10
  .db "COLOR LCD: each square is one digit.   S1: stop / go on   S2: other colors", 13, 10, 0
page_text:
  .db 13, 10, 12, 0
number_text:
  .db "Fibonacci number ", 0
digits_text:
  .db ": ", 0
adc_text:
  .db " digits. One 32 bit ADC adds 8 of them at a time.", 0
new_line:
  .db 13, 10, 0
mark_text:
  .db "#", 0

race_text:
  .db 13, 10, 12
  .db "The same CPU adds with 8, 16 and 32 bits, live. Shorter is faster.", 13, 10
  .db "Each bar: 2756 additions of 576 digits. Each # is 0.04 s.", 13, 10, 10, 0
lane_text_8:
  .db " 8 bit ADC ", 0
lane_text_16:
  .db 13, 10, "16 bit ADC ", 0
lane_text_32:
  .db 13, 10, "32 bit ADC ", 0
result_8:
  .db " 15586 clocks", 0
result_16:
  .db " 9538 clocks", 0
result_32:
  .db " 6514 clocks", 13, 10, 10
  .db "Clocks for one addition of 576 digits. All bars calculate the same number.", 0

;; For each lane.
lane_texts:
  .dc32 lane_text_8, lane_text_16, lane_text_32
results:
  .dc32 result_8, result_16, result_32
marks:                   ; additions for each # of the bar: 0.04 s
  .dc32 69, 111, 159
adders:                  ; for jsr (adders,x), X = 0, 4, 8
  .dw add_8, 0, add_16, 0, add_32, 0

;; ---- The addition ----

;; One step: the older number = the older number + the newer number. The size of A gives the
;; number of digits. INX and DEY keep the carry for the next step.
.macro ADD_STEP(older, newer)
  lda older,x
  adc newer,x
  sta older,x
.endm

;; The sum goes to the place of the older number, so nothing is copied. Each routine has one
;; loop for A = A + B and one for B = B + A. They start with a 32 bit A.
;; 8 digits in each step, 72 steps.
add_32:
  jsr exchange
  bne add_32_b
add_32_start:
  sed                    ; decimal mode
  clc
  ldx.l #0
  ldy.l #SIZE/4
add_32_loop_a:
  ADD_STEP(A_NUMBER, B_NUMBER)
  inx
  inx
  inx
  inx
  dey
  bne add_32_loop_a
add_32_end:
  cld
  rts
add_32_b:
add_32_start_b:
  sed                    ; decimal mode
  clc
  ldx.l #0
  ldy.l #SIZE/4
add_32_loop_b:
  ADD_STEP(B_NUMBER, A_NUMBER)
  inx
  inx
  inx
  inx
  dey
  bne add_32_loop_b
add_32_end_b:
  cld
  rts

;; 4 digits in each step, 144 steps.
add_16:
  jsr exchange
  bne add_16_b
  clc                    ; A has 16 bits
  clv
  .db 0x42, 0xfb         ; xfe
add_16_start:
  sed                    ; decimal mode
  clc
  ldx.l #0
  ldy.l #SIZE/2
add_16_loop_a:
  ADD_STEP(A_NUMBER, B_NUMBER)
  inx
  inx
  dey
  bne add_16_loop_a
add_16_end:
  cld
  sec                    ; A has 32 bits
  clv
  .db 0x42, 0xfb         ; xfe
  rts
add_16_b:
  clc                    ; A has 16 bits
  clv
  .db 0x42, 0xfb         ; xfe
add_16_start_b:
  sed                    ; decimal mode
  clc
  ldx.l #0
  ldy.l #SIZE/2
add_16_loop_b:
  ADD_STEP(B_NUMBER, A_NUMBER)
  inx
  inx
  dey
  bne add_16_loop_b
add_16_end_b:
  cld
  sec                    ; A has 32 bits
  clv
  .db 0x42, 0xfb         ; xfe
  rts

;; 2 digits in each step, 288 steps.
add_8:
  jsr exchange
  bne add_8_b
  sep #0x20              ; A has 8 bits
add_8_start:
  sed                    ; decimal mode
  clc
  ldx.l #0
  ldy.l #SIZE/1
add_8_loop_a:
  ADD_STEP(A_NUMBER, B_NUMBER)
  inx
  dey
  bne add_8_loop_a
add_8_end:
  cld
  rep #0x20
  rts
add_8_b:
  sep #0x20              ; A has 8 bits
add_8_start_b:
  sed                    ; decimal mode
  clc
  ldx.l #0
  ldy.l #SIZE/1
add_8_loop_b:
  ADD_STEP(B_NUMBER, A_NUMBER)
  inx
  dey
  bne add_8_loop_b
add_8_end_b:
  cld
  rep #0x20
  rts

;; The older number will be the present number. Z = 1: that is A.
exchange:
  lda NEWEST
  eor.l #OTHER
  sta NEWEST
  cmp.l #A_NUMBER
  rts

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
  stz HOLD
  stz COLORS
  jsr first_number
  cli

  sep #0x20              ; 8 bit A
  stz SPI_DIV_0          ; the fastest SPI clock
  stz SPI_DIV_1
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

  ;; The LCD still has the picture of the program before, also after a reset. draw does not
  ;; write the first and the last 5 lines, so all 6144 pixels become black here.
  lda.b #3               ; D/C = 1: pixels. The window is the complete LCD after the reset
  sta PORT1
  ldx.l #6144
clear_lcd:
  stz SPI_TX_0
  lda.b #2
  sta SPI_CTL_0
wait_clear:
  lda SPI_CTL_0
  and.b #1
  bne wait_clear
  dex
  bne clear_lcd
  rep #0x20

;; ---- The number grows ----

intro:
  jsr first_number
  ldx.l #intro_text
  jsr print
  lda.l #INTRO_WAIT
  jsr wait
  jsr print_number

;; Up to 72 digits: each number is a new line. It starts slowly.
line_numbers:
  jsr next_number
  ldx.l #new_line
  jsr print
  jsr print_number
  lda.l #0x20            ; fewer pictures for each number, and then 1
  sec
  sed
  sbc INDEX              ; INDEX is decimal
  cld
  beq fast
  bcs slow
fast:
  lda.l #1
slow:
  jsr wait
  lda INDEX
  cmp page_ends
  bne line_numbers

;; From 72 to 576 digits: a new page for each full line.
  stz PAGE
next_page:
  ldx.l #page_text
  jsr print
  jsr print_number
  ldx.l #new_line
  jsr print
  ldx.l #number_text
  jsr print
  lda INDEX
  jsr print_decimal
  ldx.l #digits_text
  jsr print
  ldx PAGE
  lda page_digits,x
  jsr print_decimal
  ldx.l #adc_text
  jsr print
page_ready:              ; check.py stops here
  ldx PAGE
  cpx.l #LINES*4-4
  beq last_page
  inx
  inx
  inx
  inx
  stx PAGE
grow:                    ; a picture after about 4 additions
  jsr next_number
  ldx PAGE
  lda INDEX
  cmp page_ends,x
  beq next_page
  and.l #3
  bne grow
  jsr show
  bra grow
last_page:
  lda.l #PAGE_WAIT
  jsr wait

;; ---- 8, 16 and 32 bits ----

  ldx.l #race_text
  jsr print
  stz LANE
next_lane:
  jsr show
  jsr first_number
  ldx LANE
  lda lane_texts,x
  tax
  jsr print
  lda.l #ADDITIONS
  sta STEPS
  ldx LANE
  lda marks,x
  lsr                    ; the first # comes after half of its time: the bar is rounded
  sta MARK
lane_step:
  ldx LANE
  jsr (adders,x)
  dec MARK
  bne no_mark
  ldx LANE
  lda marks,x
  sta MARK
  ldx.l #mark_text
  jsr print
no_mark:
  dec STEPS
  bne lane_step
  ldx LANE
  lda results,x
  tax
  jsr print
lane_ready:              ; check.py stops here
  lda LANE
  clc
  adc.l #4
  sta LANE
  cmp.l #12
  bne next_lane
  lda.l #RACE_WAIT
  jsr wait
  jmp intro

;; ---- Parts of the program. They start and end with a 32 bit A ----

;; F(0) = 0 and F(1) = 1.
first_number:
  ldx.l #SIZE-4
clear:
  stz A_NUMBER,x
  stz B_NUMBER,x
  dex
  dex
  dex
  dex
  bpl clear
  lda.l #1
  sta B_NUMBER
  sta INDEX
  lda.l #B_NUMBER
  sta NEWEST
  rts

next_number:
  jsr add_32
  sed
  clc
  lda INDEX
  adc.l #1
  cld
  sta INDEX              ; check.py stops here
  rts

;; Show A pictures.
wait:
  sta WAIT
wait_picture:
  jsr show
  dec WAIT
  bne wait_picture
  rts

;; Draw the present number. After S1, do it until S1 comes again. So S2 works all the time.
show:
  jsr draw
drawn:
  lda HOLD
  and.l #1
  bne show
  rts

;; Write one digit of the present number to each byte of digits. EMPTY = before the first one.
unpack:
  lda NEWEST
  clc
  adc.l #SIZE-1
  tax                    ; the byte with the first two digits
  ldy.l #0
  sep #0x20
empty_byte:
  lda 0,x
  bne first_digit
  lda.b #EMPTY
  sta digits,y
  iny
  sta digits,y
  iny
  dex
  bra empty_byte         ; a Fibonacci number is never 0, so this ends
first_digit:
  cmp.b #0x10
  bcs two_digits
  lda.b #EMPTY
  sta digits,y
  iny
  lda 0,x
  bra second_digit
two_digits:
  lda 0,x
  lsr
  lsr
  lsr
  lsr
  sta digits,y
  iny
  lda 0,x
  and.b #0x0f
second_digit:
  sta digits,y
  iny
  dex
  cpy.l #COUNT
  bne two_digits
  rep #0x20
  rts

;; Draw the present number on the color LCD, 3 x 3 pixels for each digit. The last digit is at
;; the lower right corner.
draw:
  jsr unpack
  lda COLORS
  and.l #3
  tax
  lda.l #0
add_set:                 ; x COLOR_SET
  dex
  bmi set_found
  clc
  adc.l #COLOR_SET
  bra add_set
set_found:
  tax
  ldy.l #0
copy_colors:
  lda colors,x
  sta palette,y
  inx
  inx
  inx
  inx
  iny
  iny
  iny
  iny
  cpy.l #COLOR_SET
  bne copy_colors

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

  ldx.l #0
line_of_cells:
  stx CELLS
  txa
  clc
  adc.l #32
  sta CELLS_END
  lda.l #3
  sta REPEAT
line_of_pixels:
  ldx CELLS
cell:
  lda digits,x
  and.l #0xff
  asl
  asl
  tay
  lda palette,y          ; the color, and in bits 23:16 the start bit for 0x8003
first_pixel:
  sta SPI_TX_0           ; one store writes the pixel and starts the SPI port
second_pixel:            ; no wait is necessary: the byte before is complete
  sta SPI_TX_0
third_pixel:
  sta SPI_TX_0
  inx
  cpx CELLS_END
  bne cell
  dec REPEAT
  bne line_of_pixels
  cpx.l #COUNT
  bne line_of_cells
  rts

;; Send A (8 bits) as a command to the color LCD.
lcd_command:
  pha
wait_pixel:              ; the last pixel of the picture before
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

;; Send the present number to the serial port. The digits are ready, only 0x30 is missing.
;; A full line of page 2 has 72 digits here.
print_number:
  jsr unpack
  sep #0x20
  ldx.l #0
skip_empty:
  lda digits,x
  inx
  cmp.b #EMPTY
  beq skip_empty
  dex
new_72:
  ldy.l #72
print_digit:
  lda digits,x
  ora.b #0x30
  jsr putc
  inx
  cpx.l #COUNT
  beq number_done
  dey
  bne print_digit
  lda.b #13
  jsr putc
  lda.b #10
  jsr putc
  bra new_72
number_done:
  rep #0x20
  rts

;; Send A, 8 decimal digits, without zeros at the start.
print_decimal:
  sta TEMP
  stz SEEN
  ldy.l #8
decimal_digit:
  lda.l #0
  ldx.l #4
decimal_bit:             ; the top digit goes to A
  asl TEMP
  rol
  dex
  bne decimal_bit
  tax
  ora SEEN
  sta SEEN
  beq no_digit
  txa
  ora.l #0x30
  sep #0x20
  jsr putc
  rep #0x20
no_digit:
  dey
  bne decimal_digit
  rts

;; Send the text at X.
print:
  sep #0x20
print_next:
  lda 0,x
  beq print_done
  jsr putc
  inx
  bra print_next
print_done:
  rep #0x20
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

;; The handlers change no register. INC has the size of A of the program, each size is right.
irq_handler:
  inc HOLD
  rti
nmi_handler:
  inc COLORS
none:
  rti

;; Addresses for check.py.
.org 0xff00
  .dw add_8_start, add_8_end, add_16_start, add_16_end, add_32_start, add_32_end
  .dw add_8_start_b, add_8_end_b, add_16_start_b, add_16_end_b, add_32_start_b, add_32_end_b
  .dw page_ready, lane_ready, intro, drawn, begin, first_pixel, second_pixel, third_pixel

.org 0xffd4              ; 65832
  .dw none, none, none, nmi_handler, none, irq_handler
.org 0xffe4              ; 65816
  .dw none, none, none, nmi_handler, none, irq_handler
.org 0xfff4              ; 6502 emulation
  .dw none, none, none, nmi_handler, begin, irq_handler
