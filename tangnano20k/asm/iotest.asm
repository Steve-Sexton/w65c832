;; Test of the parts around the CPU, for the iotest build (rtl/iotest_top.v).
;; Prints values; tools/iotest_board.py knows what they must be.
;; FIRST_NOTE, NOTE_WAIT, SECTORS, FILL, ROUNDS and JOBS are filled in by the tool.

.65832
.include "tangnano20k/tools/math_library.inc"

PORT0     equ 0x8008
PORT1     equ 0x800a
SPI_TX_0  equ 0x8001
SPI_CTL_0 equ 0x8003
SPI_RX_0  equ 0x8004
SPI_DIV_0 equ 0x8005
SOUND     equ 0x8009
UART_TX   equ 0x800b
UART_CTL  equ 0x800d
SPI_TX_1  equ 0x800e
SPI_RX_1  equ 0x800f
SPI_CTL_1 equ 0x8010
SPI_CS_1  equ 0x8011
SPI_DIV_1 equ 0x8012
LOADS     equ 0x8013
LED_RED   equ 0x8014
LED_GREEN equ 0x8015
LED_BLUE  equ 0x8016
LED_DIM   equ 0x10
;; The multiplier, with D = 0x8000.
MUL_A     equ 0x20
MUL_B     equ 0x24
MUL_P     equ 0x28
;; The math unit, see docs/math-unit.md.
MU_DATA    equ 0x8030
MU_STATUS  equ 0x8034
MU_CONTROL equ 0x8038
MU_REG     equ 0x8039
MU_START   equ 0x803a
MU_LIB     equ 0x803b
MU_PROGRAM equ 0x803d
MU_PADDR   equ 0x803e

SUM    equ 0x10
VALUE  equ 0x14
HEXT   equ 0x18
SEEN   equ 0x1c          ; low byte of the vector slot + 2
COUNT  equ 0x1d
PAGE   equ 0x20
ERRS   equ 0x24
DIV    equ 0x28
NOTE   equ 0x2c
S_0    equ 0x30          ; low byte of S
S_A    equ 0x31          ; after a push of A
S_X    equ 0x32          ; after a push of X
FAILED equ 0x34          ; not 0: the program saw an error
RGB    equ 0x38          ; color to set: blue, green, red, 0
FRAME  equ 0x3c          ; frame counter of the color LED at the last write
PINS   equ 0x40          ; interrupts of the pin that the handler saw
UNITS  equ 0x41          ; interrupts of the math unit that the handler saw
AFTER  equ 0x42          ; STATUS and CONTROL of the unit after the second reset
ST_A   equ 0x44          ; the numbers of the math test go around in these three
ST_B   equ 0x48
ST_C   equ 0x4c

.org 0x4000
start:
  clc
  xce
  sec
  clv
  .db 0x42, 0xfb         ; xfe: 65832, 32 bit A
  sep #0x20
  rep #0x10              ; A 8 bits, X and Y 32 bits
  lda.b #0
  sta PORT1
  sta FAILED
  lda.b #1
  sta SPI_CS_1
  ldx.l #s_start - strings
  jsr puts
  jsr newline

  ;; SPI: every byte value with every divisor, through the loop.
  ldx.l #0
  stx ERRS
  stx DIV
spi_div:
  lda DIV
  sta SPI_DIV_0
  sta SPI_DIV_1
  ldy.l #300             ; let the slowest clock take the new divisor
spi_settle:
  dey
  bne spi_settle
  lda.b #0
  sta VALUE
spi_value:
  lda VALUE
  sta SPI_TX_0
  eor.b #0xff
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
  cmp VALUE
  beq spi_0_good
  ldx ERRS
  inx
  stx ERRS
spi_0_good:
  lda SPI_RX_1
  eor.b #0xff
  cmp VALUE
  beq spi_1_good
  ldx ERRS
  inx
  stx ERRS
spi_1_good:
  inc VALUE
  bne spi_value
  ;; The clock of SPI 0 and of SPI 1 with this divisor.
  ldx.l #s_sclk - strings
  jsr puts
  lda DIV
  jsr hex8
  lda.b #' '
  jsr putc
  lda.b #3
  sta SPI_DIV_1
  lda.b #1
  sta PORT0
  jsr period
  ldx VALUE
  jsr hex32
  lda.b #' '
  jsr putc
  lda.b #0
  sta PORT0
  lda.b #1
  sta PORT1
  jsr period
  lda.b #0
  sta PORT1
  ldx VALUE
  jsr hexline
  inc DIV
  lda DIV
  cmp.b #8
  beq spi_done
  jmp spi_div
spi_done:
  ldx.l #s_spi - strings
  jsr puts
  ldx ERRS
  jsr hexline
  ldx ERRS
  beq spi_all_good
  lda.b #1
  sta FAILED
spi_all_good:

  ;; Speaker: the period of each note.
  lda.b #3
  sta SPI_DIV_1
  lda.b #FIRST_NOTE
  sta NOTE
note:
  lda NOTE
  sta SOUND
  ldx.l #NOTE_WAIT
note_wait:
  dex
  bne note_wait
  jsr period
  ldx.l #s_note - strings
  jsr puts
  lda.b #0
  xba
  ldx.l #0
  lda NOTE
  jsr hex8
  lda.b #' '
  jsr putc
  ldx VALUE
  jsr hexline
  inc NOTE
  lda NOTE
  cmp.b #97
  bne note
  lda.b #0
  sta SOUND

  ;; SD card: a checksum of sectors all over the 16 MB.
  ldx.l #0
  stx PAGE
sector:
  lda PAGE
  jsr sector_address     ; X = address of sector number A
  phx
  lda.l 0x01c000         ; the sector before it: only one address bit changes
  jsr sum512
  ldx.l #s_sector - strings
  jsr puts
  plx
  jsr hex32
  lda.b #' '
  jsr putc
  ldx SUM
  jsr hexline
  inc PAGE
  lda PAGE
  cmp.b #SECTORS
  bne sector

  ;; The buffer holds 4 sectors. 5 sectors in turn, 4 times: 20 loads. The last 4 again:
  ;; none. A write: none, and it throws no sector out.
  lda LOADS
  sta VALUE
  ldy.l #4
swap:
  lda.l 0x034200
  lda.l 0x056400
  lda.l 0x078600
  lda.l 0x09a800
  lda.l 0x0bca00
  dey
  bne swap
  lda.l 0x0bcbff         ; its last byte
  ;; Wait for the end of this load, the CRC and 8 clocks for the card. In that time the reader
  ;; takes no new sector, so a wrong load for a write would not show.
  ldy.l #50
load_ends:
  dey
  bne load_ends
  sta.l 0x034200
  sta.l 0x0dee00
  sta.l 0x034200
  sta.l 0x0dee00
  lda.l 0x0565ff
  lda.l 0x078601
  lda.l 0x09a9ff
  lda.l 0x0bca01
  lda LOADS
  sec
  sbc VALUE
  pha
  ldx.l #s_loads - strings
  jsr puts
  pla
  jsr hex8
  jsr newline

  ;; A block move from the SD card to RAM over a sector border.
  rep #0x20
  lda.l #599
  ldx.l #0x1235c1
  ldy.l #0x0600
  .db 0x54               ; mvn, 32 bit form
  sep #0x20
  ldx.l #0x0600
  ldy.l #600
  jsr sum
  ldx.l #s_move - strings
  jsr puts
  ldx SUM
  jsr hexline

  ;; Vectors through the SD card, in all four modes.
  ldx.l #s_vectors - strings
  jsr puts
  jsr vectors_832
  clc
  clv
  .db 0x42, 0xfb         ; xfe: E8 = 0
  sep #0x20
  rep #0x10
  jsr vectors_832
  sep #0x40
  clc
  .db 0x42, 0xfb         ; xfe: 65816
  sep #0x20
  rep #0x10
  jsr vectors_any
  sep #0x41
  xce                    ; 6502
  jsr vectors_any
  clc
  xce
  sec
  clv
  .db 0x42, 0xfb         ; xfe
  sep #0x20
  rep #0x10
  jsr newline

  ;; Color LED: the registers read back, and what goes out of the pin.
  lda.b #3
  sta SPI_DIV_1
  ldx.l #0x123456
  jsr led_test
  ldx.l #0x8001a5
  jsr led_test
  ldx.l #0xfffe7f
  jsr led_test
  ldx.l #0
  jsr led_test
  ldx.l #s_rgbbad - strings
  jsr puts
  jsr led_status         ; frames (8 bits), frames with bad timing (8 bits), 0
  lda VALUE + 1
  beq led_timing_good
  lda.b #1
  sta FAILED
led_timing_good:
  lda VALUE + 1
  jsr hex8
  jsr newline

  ;; Send buffer of the serial port. How long is bit 2 of UART_CTL 1 after 1 byte, and after
  ;; 8 bytes that are written with no wait? The unit is one pass of sending. The third number
  ;; is UART_CTL directly after the 8 bytes.
  jsr sending
  lda.b #'.'
  sta UART_TX
  jsr sending
  sty VALUE
  lda.b #'.'
  sta UART_TX
  sta UART_TX
  sta UART_TX
  sta UART_TX
  sta UART_TX
  sta UART_TX
  sta UART_TX
  sta UART_TX
  lda UART_CTL
  sta DIV
  jsr sending
  sty PAGE
  jsr newline
  ldx.l #s_sent - strings
  jsr puts
  ldx VALUE
  jsr hex32
  lda.b #' '
  jsr putc
  ldx PAGE
  jsr hex32
  lda.b #' '
  jsr putc
  lda DIV
  jsr hex8
  jsr newline
  ;; Send more bytes than the buffer takes, with the usual wait for bit 0. Count the bytes
  ;; that had to wait.
  ldx.l #s_fill - strings
  jsr puts
  ldx.l #0
  stx VALUE
  ldy.l #FILL
  lda.b #'0'
fill_next:
  sta HEXT
  lda UART_CTL
  and.b #1
  beq fill_room
  ldx VALUE
  inx
  stx VALUE
fill_wait:
  lda UART_CTL
  and.b #1
  bne fill_wait
fill_room:
  lda HEXT
  sta UART_TX
  inc
  cmp.b #'z' + 1
  bne fill_same
  lda.b #'0'
fill_same:
  dey
  bne fill_next
  jsr newline
  ldx.l #s_waits - strings
  jsr puts
  ldx VALUE
  jsr hexline

  ;; Multiplier. Each round makes the next operands from the product, so one wrong bit
  ;; changes the result. D points to the registers: then a read of the product comes as soon as
  ;; possible after the write. The operands are written with 32 bits, with 8 bits, and by INC
  ;; and ASL (high byte first). tools/iotest_board.py has the same rounds in Python.
  rep #0x20
  lda.l #0x8000
  tcd
  lda.l #0x12345678
  sta MUL_A
  lda.l #0x9abcdef1
  sta MUL_B
  ldy.l #ROUNDS
mul_round:
  lda MUL_P
  clc
  adc.l #0x9e3779b9
  sta MUL_A              ; A = low half + a constant
  lda MUL_P
  eor MUL_P + 4
  sta MUL_B              ; B = low half ^ high half
  lda MUL_P + 2          ; the 32 bits in the middle
  sta MUL_A
  inc MUL_A
  lda MUL_P
  asl MUL_B
  eor MUL_P + 4
  sta MUL_B
  sep #0x20
  lda MUL_P + 7
  sta MUL_B + 1          ; one byte
  eor MUL_P + 3
  sta MUL_A + 3
  lda MUL_P
  sta MUL_B
  rep #0x20
  dey
  bne mul_round
  ldx MUL_P
  ldy MUL_P + 4
  lda.l #0
  tcd
  stx VALUE
  sty PAGE
  sep #0x20
  ldx.l #s_mul - strings
  jsr puts
  ldx PAGE
  jsr hex32
  ldx VALUE
  jsr hexline

  ;; Math unit. Each job makes the numbers of the next one: 3 angles to a matrix, then one point.
  ;; During rot the CPU uses the multiplier. tools/iotest_board.py has the same jobs in Python.
  rep #0x20
  lda.l #0x12345678
  sta ST_A
  lda.l #0x9abcdef1
  sta ST_B
  lda.l #0x2468ace3
  sta ST_C
  ldy.l #JOBS
math_job:
  sep #0x20
  lda.b #0x46
  sta MU_STATUS          ; DONE, OVERFLOW, ERROR = 0
  stz MU_CONTROL
  stz MU_REG
  rep #0x20
  lda ST_A
  sta MU_DATA
  lda ST_B
  sta MU_DATA
  lda ST_C
  sta MU_DATA
  sep #0x20
  lda.b #MATH_ROT
  sta MU_LIB
  rep #0x20
  lda ST_A               ; the unit works now
  sta 0x8020
  lda ST_B
  sta 0x8024
  lda 0x802a             ; the 32 bits in the middle
  pha
  sep #0x20
  lda.b #6
  sta MU_REG             ; waits for the end of rot. Then the move and the view
  rep #0x20
  lda.l #0x00003000
  sta MU_DATA
  sep #0x20
  lda.b #10
  sta MU_REG
  rep #0x20
  lda.l #0xffffe000
  sta MU_DATA
  sep #0x20
  lda.b #14
  sta MU_REG
  rep #0x20
  lda.l #0x00050000
  sta MU_DATA
  sep #0x20
  lda.b #29
  sta MU_REG
  rep #0x20
  lda.l #0x003c0000
  sta MU_DATA
  lda.l #0x00300000
  sta MU_DATA
  lda.l #0x00200000
  sta MU_DATA
  sep #0x20
  stz MU_REG
  lda.b #0x20
  sta MU_CONTROL         ; interrupt on, for WAI
  rep #0x20
  lda ST_A
  and.l #0xffff
  sta MU_DATA
  lda ST_B
  and.l #0xffff
  sta MU_DATA
  lda ST_C
  and.l #0xffff
  sta MU_DATA
  sep #0x20
  lda.b #MATH_PROJECT
  sta MU_LIB
math_sleep:
  wai                    ; I is 1: no handler
  bit MU_STATUS          ; V = DONE
  bvc math_sleep
  rep #0x20
  lda MU_DATA
  eor ST_B
  sta ST_A               ; A = place x ^ B
  lda MU_DATA
  clc
  adc ST_C
  sta ST_B               ; B = place y + C
  pla
  eor MU_DATA
  sta ST_C               ; C = depth ^ product
  dey
  beq math_jobs_end
  jmp math_job
math_jobs_end:
  sep #0x20
  ldx.l #s_math - strings
  jsr puts
  ldx ST_A
  jsr hex32
  ldx ST_B
  jsr hex32
  ldx ST_C
  jsr hexline

  ;; The interrupt of the unit and the one of the pin have the same handler. Each group shows how
  ;; often the CPU entered it, and how often it saw the pin and the unit.
  ldx.l #s_irqs - strings
  jsr puts
  lda.b #0x46
  sta MU_STATUS
  jsr math_counts
  ;; 1. only the unit
  cli
  jsr math_start_rot
  ldy.l #200
irqs_wait:
  dey
  bne irqs_wait
  jsr math_show
  ;; 2. both wait when the CPU looks
  jsr math_start_rot
  lda.b #8
  sta PORT1
  ldy.l #200
irqs_both:
  dey
  bne irqs_both
  cli
  nop
  nop
  jsr math_show
  ;; 3. the pin while the unit works. Then the CPU waits for the unit, and its interrupt comes
  cli
  jsr math_start_rot
  lda.b #8
  sta PORT1
  nop
  nop
  nop
  nop
  nop
  nop                    ; the CPU enters the handler here
  lda MU_DATA + 3
  nop
  nop
  jsr math_show
  jsr newline

  ;; The unit runs a program with no end when the second reset comes. The reset must stop it.
  stz MU_CONTROL
  stz MU_PADDR
  lda.b #12              ; JMP 0
  sta MU_PROGRAM
  stz MU_PROGRAM
  stz MU_PROGRAM
  stz MU_PROGRAM
  lda.b #0x20
  sta MU_CONTROL
  stz MU_START

  ldx.l #s_boot - strings
  jsr puts
  lda.b #2
  sta PORT1              ; reset, then start from the SD card
hang:
  jmp hang

;; Start rot, with the interrupt on: 500 clocks.
math_start_rot:
  lda.b #0x20
  sta MU_CONTROL
  lda.b #MATH_ROT
  sta MU_LIB
  rts

math_show:
  sei
  lda COUNT
  jsr hex8
  lda PINS
  jsr hex8
  lda UNITS
  jsr hex8
  lda.b #' '
  jsr putc
math_counts:
  stz COUNT
  stz PINS
  stz UNITS
  rts

;; Wait until all bytes have left the serial port. Y = passes that this takes.
sending:
  ldy.l #0
sending_wait:
  lda UART_CTL
  and.b #4
  beq sending_done
  iny
  jmp sending_wait
sending_done:
  rts

;; BRK, COP, IRQ and NMI. Prints the number of the vector for each one. Works
;; in every mode: A is 8 bits wide, X is not used.
vectors_832:
vectors_any:
  sei
  jsr mode_show
  jsr vector_clear
  .db 0x00, 0xea         ; brk
  jsr vector_show
  .db 0x02, 0xea         ; cop
  jsr vector_show
  lda.b #8
  sta PORT1
  nop
  nop
  lda COUNT              ; masked: nothing yet
  sta ERRS
  cli
  nop
  nop
  sei
  lda ERRS
  beq vector_masked
  sta SEEN
vector_masked:
  jsr vector_show
  lda.b #4
  sta PORT1
  nop
  nop
  jsr vector_show
  rts

;; The size of A and of X in this mode, as two digits.
mode_show:
  sep #0x20
  tsc
  sta S_0
  rep #0x30
  pha
  sep #0x20
  tsc
  sta S_A
  phx
  tsc
  sta S_X
  sec
  lda S_0
  sbc S_A
  asl
  asl
  asl
  asl
  sta DIV
  sec
  lda S_A
  sbc S_X
  ora DIV
  sta DIV
mode_pull:
  pla
  inc S_X
  lda S_X
  cmp S_0
  bne mode_pull
  lda DIV
  jsr hex8
  lda.b #' '
  jmp putc

vector_clear:
  lda.b #0
  sta PORT1
  sta COUNT
  sta SEEN
  rts

;; Slot number, or ff when there was not exactly one interrupt.
vector_show:
  lda COUNT
  cmp.b #1
  bne vector_bad
  lda SEEN
  lsr
  lsr
  jmp vector_print
vector_bad:
  lda.b #0xff
vector_print:
  jsr hex8
  lda.b #' '
  jsr putc
  jmp vector_clear

;; X = 0x00RRGGBB. Prints "rgb", the three registers read back and the color
;; that went out of the pin.
led_test:
  stx RGB
  jsr led_set
  ldx.l #s_rgb - strings
  jsr puts
  lda LED_RED
  jsr hex8
  lda LED_GREEN
  jsr hex8
  lda LED_BLUE
  jsr hex8
  lda.b #' '
  jsr putc
  ldx VALUE
  jsr hexline
  lda LED_RED
  cmp RGB + 2
  bne led_wrong_color
  lda LED_GREEN
  cmp RGB + 1
  bne led_wrong_color
  lda LED_BLUE
  cmp RGB
  bne led_wrong_color
  ldx VALUE
  cpx RGB
  beq led_test_done
led_wrong_color:
  lda.b #1
  sta FAILED
led_test_done:
  rts

;; Write the color in RGB, wait for two frames, and read the color that the
;; test device saw into VALUE. The second frame started after the write. With
;; no frames the wait ends after 2000 reads.
led_set:
  lda RGB + 2
  sta LED_RED
  lda RGB + 1
  sta LED_GREEN
  lda RGB
  sta LED_BLUE
  jsr led_status
  lda VALUE + 2
  sta FRAME
  ldy.l #2000
led_frames:
  jsr led_status
  sec
  lda VALUE + 2
  sbc FRAME
  cmp.b #2
  bcs led_frames_done
  dey
  bne led_frames
led_frames_done:
  lda.b #0               ; PORT1 bit 3: the color LED. No IRQ: I is set
  sta PORT0
  lda.b #8
  sta PORT1
  jsr period
  lda.b #0
  sta PORT1
  rts

led_status:
  lda.b #1
  sta PORT0
  lda.b #8
  sta PORT1
  jsr period
  lda.b #0
  sta PORT0
  sta PORT1
  rts

;; Speaker period into VALUE (24 bits).
period:
  ldx.l #0
  stx VALUE
  lda.b #0
  sta SPI_CS_1
  jsr period_byte
  sta VALUE + 2
  jsr period_byte
  sta VALUE + 1
  jsr period_byte
  sta VALUE
  lda.b #1
  sta SPI_CS_1
  rts
period_byte:
  lda.b #0
  sta SPI_TX_1
  lda.b #2
  sta SPI_CTL_1
period_wait:
  lda SPI_CTL_1
  and.b #1
  bne period_wait
  lda SPI_RX_1
  rts

;; Sector number A to address X: 0 = 0x00c000, 1 = 0x00fe00, then 0x01c000 with
;; one address bit inverted, from 23 down to 9.
sector_address:
  cmp.b #0
  bne sector_not_0
  ldx.l #0x00c000
  rts
sector_not_0:
  cmp.b #1
  bne sector_bit
  ldx.l #0x00fe00
  rts
sector_bit:
  dec
  dec
  rep #0x20
  and.l #0xff
  tay
  lda.l #0x800000
sector_shift:
  cpy.l #0
  beq sector_done
  lsr
  dey
  jmp sector_shift
sector_done:
  eor.l #0x01c000
  tax
  lda.l #0
  sep #0x20
  rts

;; Checksum of 512 bytes at X, or of Y bytes: rotate left, add.
sum512:
  ldy.l #512
sum:
  rep #0x20
  lda.l #0
  sta SUM
sum_next:
  sep #0x20
  .db 0xbf, 0, 0, 0      ; lda long,x: the assembler makes dp,x, which stays in bank 0
  sta HEXT
  lda.b #0
  sta HEXT + 1
  sta HEXT + 2
  sta HEXT + 3
  rep #0x20
  lda SUM
  asl
  bcc sum_no_carry
  inc
sum_no_carry:
  clc
  adc HEXT
  sta SUM
  inx
  dey
  bne sum_next
  lda.l #0
  sep #0x20
  rts

hexline:
  jsr hex32
newline:
  lda.b #13
  jsr putc
  lda.b #10
  jmp putc

;; X as 8 digits.
hex32:
  stx HEXT
  lda HEXT + 3
  jsr hex8
  lda HEXT + 2
  jsr hex8
  lda HEXT + 1
  jsr hex8
  lda HEXT
hex8:
  pha
  lsr
  lsr
  lsr
  lsr
  jsr digit
  pla
  and.b #15
digit:
  cmp.b #10
  bcc digit_low
  adc.b #6               ; and the carry
digit_low:
  adc.b #'0'
putc:
  pha
putc_wait:
  lda UART_CTL
  and.b #1               ; 1: no room for a byte
  bne putc_wait
  pla
  sta UART_TX
  rts

puts:
  lda strings, x
  beq puts_done
  jsr putc
  inx
  jmp puts
puts_done:
  rts

strings:
s_start:   .db 13, 10
  .asciiz "iotest"
s_spi:     .asciiz "spi "
s_sclk:    .asciiz "sclk "
s_note:    .asciiz "note "
s_sector:  .asciiz "sector "
s_loads:   .asciiz "loads "
s_move:    .asciiz "move "
s_vectors: .asciiz "vectors "
s_leds:    .asciiz "leds "
s_boot:    .asciiz "boot "
s_rgb:     .asciiz "rgb "
s_rgbbad:  .asciiz "rgbbad "
s_lit:     .asciiz "lit "
s_sent:    .asciiz "sent "
s_fill:    .asciiz "fill "
s_waits:   .asciiz "waits "
s_mul:     .asciiz "mul "
s_math:    .asciiz "math "
s_irqs:    .asciiz "irqs "
s_after:   .asciiz "after "

;; One entry for each vector. The return address tells which one it was.
.org 0x4e00
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop
  jsr vector
  nop

.org 0x4e80
;; JMP at 0x00c000 on the SD card comes here after the second reset.
from_sd:
  lda MU_STATUS
  sta AFTER
  lda MU_CONTROL
  sta AFTER + 1
  lda.b #'S'
  jsr putc
  lda.b #'D'
  jsr putc
  lda.b #13
  jsr putc
  lda.b #10
  jsr putc
  clc
  xce
  sec
  clv
  .db 0x42, 0xfb         ; xfe: 65832, as at the start
  sep #0x20
  rep #0x10
  lda.b #1
  sta SPI_CS_1
  sta PORT0
  sta PORT1
  lda.b #3
  sta SPI_DIV_1
  ldx.l #s_after - strings
  jsr puts
  lda AFTER
  jsr hex8
  lda AFTER + 1
  jsr hex8
  jsr newline
  ;; The color LED: green when the program saw no error, else red.
  ldx.l #LED_DIM << 8
  lda FAILED
  beq led_result
  ldx.l #LED_DIM << 16
led_result:
  stx RGB
  jsr led_set
  ldx.l #s_lit - strings
  jsr puts
  ldx VALUE
  jsr hexline
  lda.b #1
  sta PORT0
  sta PORT1
  jsr period             ; the LED pins
  ldx.l #s_leds - strings
  jsr puts
  ldx VALUE
  jsr hexline
from_sd_end:
  jmp from_sd_end

vector:
  sep #0x20
  lda 1, s
  sta SEEN
  lda PORT1
  and.b #8
  beq vector_not_pin
  inc PINS
vector_not_pin:
  lda.b #0
  sta PORT1
  lda MU_STATUS          ; never waits, also when the unit works
  and.b #0x40
  beq vector_not_unit
  sta MU_STATUS          ; DONE = 0: the request of the unit ends
  inc UNITS
vector_not_unit:
  inc COUNT
  pla
  pla
  rti
