;; Self test for the W65C832 on the Tang Nano 20K (system build).
;;
;; Goes from 6502 mode to 65832 mode with 32 bit A, X and Y, then runs five
;; tests that need 32 bit registers, memory and math. The results go to the USB
;; serial port (115200 8N1). Then it counts on the LEDs, prints a line about
;; once a second with the state of button S2, and echoes received bytes.
;; The color LED is blue while the tests run. After them it is green when all
;; passed, and blinks red when one failed.
;; Ctrl-S reads the SD card. Ctrl-B receives up to 3072 bytes without an echo and
;; prints their number and a checksum. Ctrl-A calculates with the math unit and the
;; multiplier, with numbers that came with Ctrl-B (see math_test).
;;
;; The program is longer than 1 KB, so it also needs the whole 4 KB ROM.

.65832
.include "tangnano20k/tools/math_library.inc"

;; Peripherals (upstream memory map, bank 2).
BUTTON        equ 0x8000
PORT0         equ 0x8008
PORT1         equ 0x800a
LOAD_COUNT    equ 0x8013
LED_RED       equ 0x8014
LED_GREEN     equ 0x8015
LED_BLUE      equ 0x8016
LED_DIM       equ 0x10  ; the color LED is very bright
UART_TX       equ 0x800b
UART_RX       equ 0x800c
UART_CTL      equ 0x800d
UART_TX_FULL  equ 1     ; no room for a byte
UART_RX_READY equ 2
UART_SENDING  equ 5     ; 0 when all bytes have left the pin, with and without a send buffer
SD_KEY        equ 0x13  ; received byte that reads the SD card (Ctrl-S)
BYTES_KEY     equ 0x02  ; received byte that starts the receive test (Ctrl-B)
MATH_KEY      equ 0x01  ; received byte that starts the math test (Ctrl-A)
MU_DATA       equ 0x8030  ; the math unit, see docs/math-unit.md
MU_STATUS     equ 0x8034
MU_CONTROL    equ 0x8038
MU_REG        equ 0x8039
MU_LIB        equ 0x803b
MU_AUTO_PC    equ 0x803c
MU_PROGRAM    equ 0x803d
MU_PADDR      equ 0x803e
MU_ID         equ 0x803f
MUL_A         equ 0x20    ; the multiplier, with D = 0x8000
MUL_B         equ 0x24
MUL_P         equ 0x28
MUL_STEPS     equ 256     ; as in tools/selftest_board.py

;; Direct page variables (RAM bank 0), 4 bytes each.
CRC   equ 0x10
FA    equ 0x14
FB    equ 0x18
MA    equ 0x1c
MB    equ 0x20
MP    equ 0x24
TICKS equ 0x28
FAILS equ 0x2c
HEXT  equ 0x30
RT_T    equ 0x34
RT_MASK equ 0x38
RT_BAD  equ 0x3c
BYTES   equ 0x40
M_ROUND equ 0x44
M_BAD   equ 0x48        ; wrong numbers
M_STATE equ 0x4c        ; all STATUS bytes with OR, then the ID

;; Numbers of the math test. The PC sends them with Ctrl-B.
M_IN     equ 0x0400     ; how many rounds
M_ANGLES equ 0x0404
M_MOVE   equ 0x0410
M_VIEW   equ 0x041c
M_POINTS equ 0x0428     ; 64 points of 12 bytes
M_SIZE   equ 768        ; of the points, and of the results
M_OUT    equ 0x0800     ; results of the first round: 64 x 3 numbers, then a product of 64 bits

;; One pass of delay_x is 45 clocks at 67.5 MHz: 44 steps, and 1 wait clock for UART_CTL.
TICK_DELAY equ 321000     ; about 0.21 s per LED step
GAP_DELAY  equ 2520       ; about 1.7 ms after each line

.org 0x4000
start:
  ;; Reset leaves the CPU in 6502 emulation mode (E16=1, E8=1, M=1, X=1).
  clc
  xce                    ; E8 <- 0: 65C816 mode
  sec
  clv
  .db 0x42, 0xfb         ; xfe: E8 <- C (1), E16 <- V (0): 65C832, E8 = 1
  rep #0x30              ; M=0, X=0: A, X and Y are 32 bits

  lda.l #0
  sta FAILS
  sep #0x20
  sta PORT0              ; LEDs off
  sta PORT1
  lda.b #LED_DIM
  sta LED_BLUE           ; the tests run
  lda.b #0
  rep #0x20

  ldx.l #s_banner - strings
  jsr puts
  jsr newline
  ldx.l #s_mode - strings
  jsr puts
  jsr newline

  ;; ---- Test 1: Fibonacci, fib(47) = 0xB11924E1 ----
  lda.l #0
  sta FA
  lda.l #1
  sta FB
  ldx.l #46
fib_loop:
  lda FA
  clc
  adc FB                 ; A = fib(n-1) + fib(n)
  ldy FB
  sty FA
  sta FB
  dex
  bne fib_loop
  ldx.l #s_fib - strings
  jsr puts
  lda FB
  jsr puthex32
  ldx.l #s_exp - strings
  jsr puts
  lda.l #0xb11924e1
  jsr puthex32
  lda FB
  cmp.l #0xb11924e1
  jsr passfail

  ;; ---- Test 2: CRC-32 of "123456789" = 0xCBF43926 ----
  lda.l #0xffffffff
  sta CRC
  ldx.l #0
crc_byte:
  lda crc_data, x        ; 32-bit load, keep the low byte
  and.l #0xff
  eor CRC
  ldy.l #8
crc_bit:
  lsr                    ; 32-bit shift, bit 0 -> C
  bcc crc_no_xor
  eor.l #0xedb88320
crc_no_xor:
  dey
  bne crc_bit
  sta CRC
  inx
  cpx.l #9
  bne crc_byte
  lda CRC
  eor.l #0xffffffff
  sta CRC
  ldx.l #s_crc - strings
  jsr puts
  lda CRC
  jsr puthex32
  ldx.l #s_exp - strings
  jsr puts
  lda.l #0xcbf43926
  jsr puthex32
  lda CRC
  cmp.l #0xcbf43926
  jsr passfail

  ;; ---- Test 3: 123456 * 7890 = 0x3A0F1880 (shift and add) ----
  lda.l #123456
  sta MA
  lda.l #7890
  sta MB
  lda.l #0
  sta MP
mul_loop:
  lsr MB                 ; 32-bit memory RMW, bit 0 -> C
  bcc mul_skip
  lda MP
  clc
  adc MA
  sta MP
mul_skip:
  asl MA                 ; 32-bit memory RMW
  lda MB
  bne mul_loop
  ldx.l #s_mul - strings
  jsr puts
  lda MP
  jsr puthex32
  ldx.l #s_exp - strings
  jsr puts
  lda.l #0x3a0f1880
  jsr puthex32
  lda MP
  cmp.l #0x3a0f1880
  jsr passfail

  ;; ---- Test 4: RAM 0x0400 to 0x0fff, each long word holds a value made
  ;; from its address, then the inverse ----
  ldy.l #0
ram_pass:
  ldx.l #0x0400
ram_write:
  jsr ram_value
  sta 0, x
  inx
  inx
  inx
  inx
  cpx.l #0x1000
  bne ram_write
  ldx.l #0x0400
ram_check:
  jsr ram_value
  cmp 0, x
  bne ram_done
  inx
  inx
  inx
  inx
  cpx.l #0x1000
  bne ram_check
  iny
  cpy.l #2
  bne ram_pass
ram_done:
  phx
  ldx.l #s_ram - strings
  jsr puts
  pla                    ; address where the test stopped
  jsr puthex32
  ldx.l #s_exp - strings
  jsr puts
  lda.l #0x1000
  jsr puthex32
  cpy.l #2
  jsr passfail

  ;; ---- Test 5: RAM blocks. A write must not change the byte at the address
  ;; of the read before it (see ramtest.asm). For every address T from 0x0400
  ;; to 0x0fff and every address bit: a pointer to T is at T ^ mask ----
  lda.l #0
  sta RT_BAD
  lda.l #1
  sta RT_MASK
rt_mask:
  lda.l #0x0404
  sta RT_T
rt_loop:
  lda RT_T
  eor RT_MASK
  tax
  cpx.l #0x0402
  bmi rt_next
  cpx.l #0x0fff
  bpl rt_next
  dex                    ; the high byte of the pointer is at T ^ mask
  sep #0x20
  lda RT_T
  sta 0, x
  lda RT_T + 1
  sta 1, x
  eor.b #0xff
  sta 0x0300             ; leaves the inverse of that byte on the data bus
  rep #0x20
  txa
  tcd
  sep #0x20
  .db 0x92, 0x00         ; sta (0): reads the pointer, then writes to T
  rep #0x20
  lda.l #0
  tcd
  sep #0x20
  lda 1, x
  cmp RT_T + 1
  beq rt_good
  rep #0x20
  inc RT_BAD
rt_good:
  rep #0x20
rt_next:
  inc RT_T
  lda RT_T
  cmp.l #0x1000
  bne rt_loop
  asl RT_MASK
  lda RT_MASK
  cmp.l #0x1000
  bne rt_mask
  ldx.l #s_blk - strings
  jsr puts
  lda RT_BAD
  jsr puthex32
  ldx.l #s_exp - strings
  jsr puts
  lda.l #0
  jsr puthex32
  lda RT_BAD
  cmp.l #0
  jsr passfail

  ;; ---- Summary ----
  sep #0x20
  lda.b #0
  sta LED_BLUE
  rep #0x20
  lda FAILS
  bne summary_fail
  sep #0x20
  lda.b #LED_DIM
  sta LED_GREEN
  rep #0x20
  ldx.l #s_allpass - strings
  jsr puts
  jmp summary_done
summary_fail:
  ldx.l #s_failed - strings
  jsr puts
  lda FAILS
  jsr puthex32
summary_done:
  jsr newline

  ;; ---- Main loop: LED counter, heartbeat, UART echo ----
  lda.l #0
  sta TICKS
main_loop:
  lda TICKS
  inc
  sta TICKS
  lda FAILS
  bne led_fail
  lda TICKS
  jmp led_set
led_fail:
  lda TICKS
  and.l #1
  beq led_fail_0
  lda.l #0x2a
  jmp led_set
led_fail_0:
  lda.l #0x15
led_set:
  sep #0x20
  sta PORT0              ; bit 0: LED 0
  lsr
  sta PORT1              ; bits 3:0: LEDs 1 to 4
  rep #0x20

  lda FAILS
  beq no_red
  lda TICKS              ; color LED: red and off in turn
  and.l #1
  sep #0x20
  beq red_off
  lda.b #LED_DIM
red_off:
  sta LED_RED
  rep #0x20
no_red:

  lda TICKS
  and.l #3
  cmp.l #1
  bne no_heartbeat
  ldx.l #s_tick - strings
  jsr puts
  lda TICKS
  jsr puthex32
  ldx.l #s_s2 - strings
  jsr puts
  sep #0x20
  lda BUTTON             ; bit 0 = 1 while S2 is pressed
  and.b #1
  clc
  adc.b #'0'
  jsr putc
  rep #0x20
  jsr newline
no_heartbeat:
  jsr delay_poll
  jmp main_loop

;; Z set (from cmp) -> print " PASS", else count a failure and print " FAIL".
passfail:
  beq passfail_pass
  inc FAILS              ; 32-bit memory increment
  ldx.l #s_fail - strings
  jsr puts
  jsr newline
  rts
passfail_pass:
  ldx.l #s_pass - strings
  jsr puts
  jsr newline
  rts

;; Wait ~0.2 s, echoing any received UART byte.
delay_poll:
  ldx.l #TICK_DELAY
;; Wait X iterations, echoing any received UART byte. Returns with M=0.
;; The byte SD_KEY (Ctrl-S) is not echoed: it reads the SD card.
delay_x:
  sep #0x20
  lda UART_CTL
  and.b #UART_RX_READY
  beq delay_x_none
  lda UART_RX
  cmp.b #SD_KEY
  bne delay_x_not_sd
  jsr sd_probe
  jmp delay_x_none
delay_x_not_sd:
  cmp.b #BYTES_KEY
  bne delay_x_not_bytes
  jsr receive
  jmp delay_x_none
delay_x_not_bytes:
  cmp.b #MATH_KEY
  bne delay_x_echo
  jsr math_test
  jmp delay_x_none
delay_x_echo:
  jsr putc
delay_x_none:
  rep #0x20
  dex
  bne delay_x
  rts

;; Value of the RAM test for the long word at X (X * 0x01010101 with the byte
;; order mixed, inverted when Y is 1).
ram_value:
  txa
  asl
  asl
  asl
  asl
  asl
  asl
  asl
  eor.l #0x5a3c96f0
  stx HEXT
  clc
  adc HEXT
  cpy.l #0
  beq ram_value_done
  eor.l #0xffffffff
ram_value_done:
  rts

;; Print the first 16 bytes at 0x00c000 (bank 3 is the SD card) and the number
;; of sectors loaded. Without a card the core waits here until reset (S1).
sd_probe:
  php
  rep #0x30
  phx
  ldx.l #s_sd - strings
  jsr puts
  ldx.l #0
sd_probe_loop:
  lda 0xc000, x
  phx
  jsr puthex32
  plx
  inx
  inx
  inx
  inx
  cpx.l #16
  bne sd_probe_loop
  ldx.l #s_loads - strings
  jsr puts
  lda.l #0
  sep #0x20
  lda LOAD_COUNT
  rep #0x20
  jsr puthex32
  sep #0x20
  lda.b #13
  jsr putc
  lda.b #10
  jsr putc
  plx
  plp
  rts

;; Receive test: "ready", then bytes until 3072 have come or none comes for
;; about 0.2 s. Checksum: rotate left by one bit, exclusive or with the byte.
receive:
  php
  rep #0x30
  phx
  ldx.l #s_ready - strings
  jsr puts
  sep #0x20
  lda.b #10
  jsr putc
  rep #0x20
  lda.l #0
  sta BYTES
  ldx.l #0
receive_next:
  ldy.l #187500
receive_wait:
  sep #0x20
  lda UART_CTL
  and.b #UART_RX_READY
  bne receive_byte
  rep #0x20
  dey
  bne receive_wait
  jmp receive_end
receive_byte:
  lda UART_RX
  sta 0x0400, x
  rep #0x20
  inx
  cpx.l #3072
  bne receive_next
receive_end:
  stx BYTES
  lda.l #0
  sta CRC
  ldx.l #0
receive_sum:
  cpx BYTES
  beq receive_print
  lda 0x0400, x
  and.l #0xff
  sta HEXT
  lda CRC
  asl
  bcc receive_no_carry
  inc
receive_no_carry:
  eor HEXT
  sta CRC
  inx
  jmp receive_sum
receive_print:
  ldx.l #s_bytes - strings
  jsr puts
  lda BYTES
  jsr puthex32
  ldx.l #s_sum - strings
  jsr puts
  lda CRC
  jsr puthex32
  sep #0x20
  lda.b #13
  jsr putc
  lda.b #10
  jsr putc
  rep #0x20
  plx
  plp
  rts

;; Math test. Each round calculates the same: a matrix from 3 angles, the places of 64 points, and
;; a chain of products. The first round stores its results. The other rounds compare with them, so
;; one wrong bit in any round shows. Then it prints the results of the first round, 8 numbers in a
;; line, the number of rounds, the number of wrong numbers, STATUS and ID. At the end it writes and
;; reads the user page of the program memory, and prints a checksum of the library.
math_test:
  php
  rep #0x30
  phx
  sei                    ; an interrupt of the unit only ends WAI
  lda.l #0
  sta M_ROUND
  sta M_BAD
  sta M_STATE
  sep #0x20
  lda.b #0x46
  sta MU_STATUS          ; DONE, OVERFLOW and ERROR = 0
  rep #0x20
math_round:
  jsr math_one
  inc M_ROUND
  lda M_ROUND
  cmp M_IN
  bne math_round
  sep #0x20
  lda MU_ID
  sta M_STATE + 1

  ;; The user page: what the RAM has from 0x0400 to 0x07ff.
  stz MU_CONTROL
  stz MU_PADDR
  ldx.l #0
math_write:
  lda 0x0400, x
  sta MU_PROGRAM
  inx
  cpx.l #1024
  bne math_write
  stz MU_PADDR
  ldx.l #0
math_read:
  lda MU_PROGRAM
  cmp 0x0400, x
  beq math_byte_good
  rep #0x20
  inc M_BAD
  sep #0x20
math_byte_good:
  inx
  cpx.l #1024
  bne math_read
  rep #0x20

  ldx.l #s_math - strings
  jsr puts
  jsr newline
  ldx.l #0
math_print:
  lda M_OUT, x
  jsr puthex32
  inx
  inx
  inx
  inx
  txa
  and.l #31
  bne math_same_line
  jsr newline
math_same_line:
  cpx.l #M_SIZE + 8
  bne math_print
  jsr newline
  ldx.l #s_rounds - strings
  jsr puts
  lda M_ROUND
  jsr puthex32
  ldx.l #s_wrong - strings
  jsr puts
  lda M_BAD
  jsr puthex32
  ldx.l #s_state - strings
  jsr puts
  lda M_STATE
  jsr puthex32
  jsr newline

  ;; The library: to 0x0400, then the checksum of the receive test.
  sep #0x20
  lda.b #0x40
  sta MU_CONTROL
  stz MU_PADDR
  ldx.l #0
math_library:
  lda MU_PROGRAM
  sta 0x0400, x
  inx
  cpx.l #1024
  bne math_library
  stz MU_CONTROL
  rep #0x20
  jmp receive_end        ; prints, and takes X and the flags from the stack

;; One round. In odd rounds the CPU sleeps until the interrupt of the unit. In even rounds it reads
;; the result at once, and the unit makes it wait.
math_one:
  sep #0x20
  stz MU_CONTROL
  stz MU_REG
  rep #0x20
  lda M_ANGLES
  sta MU_DATA
  lda M_ANGLES + 4
  sta MU_DATA
  lda M_ANGLES + 8
  sta MU_DATA
  sep #0x20
  lda.b #MATH_ROT
  sta MU_LIB
  lda.b #6
  sta MU_REG             ; waits for the end of rot
  rep #0x20
  lda M_MOVE
  sta MU_DATA
  sep #0x20
  lda.b #10
  sta MU_REG
  rep #0x20
  lda M_MOVE + 4
  sta MU_DATA
  sep #0x20
  lda.b #14
  sta MU_REG
  rep #0x20
  lda M_MOVE + 8
  sta MU_DATA
  sep #0x20
  lda.b #29
  sta MU_REG
  rep #0x20
  lda M_VIEW
  sta MU_DATA
  lda M_VIEW + 4
  sta MU_DATA
  lda M_VIEW + 8
  sta MU_DATA
  sep #0x20
  stz MU_REG
  lda.b #MATH_PROJECT
  sta MU_AUTO_PC
  lda.b #0xe2            ; the write of r2 starts project. Interrupt on
  sta MU_CONTROL
  rep #0x20
  ldx.l #0
math_point:
  lda M_POINTS, x
  sta MU_DATA
  lda M_POINTS + 4, x
  sta MU_DATA
  lda M_POINTS + 8, x
  sta MU_DATA
  lda M_ROUND
  lsr
  bcc math_no_sleep
math_sleep:
  wai
  bit MU_STATUS          ; V = DONE
  bvc math_sleep
math_no_sleep:
  lda MU_DATA
  jsr math_result
  lda MU_DATA
  jsr math_result
  lda MU_DATA
  jsr math_result
  sep #0x20
  lda MU_STATUS
  tsb M_STATE
  rep #0x20
  cpx.l #M_SIZE
  bne math_point
  sep #0x20
  stz MU_CONTROL
  rep #0x20

  ;; The multiplier. Each product makes the next operands. With D = 0x8000 a read comes as soon as
  ;; possible after the write. The last part writes the low byte of an operand and reads the top byte
  ;; of the product at once: this is the longest way through the multiplier in the shortest time.
  lda.l #0x8000
  tcd
  lda M_POINTS
  sta MUL_A
  lda M_POINTS + 4
  sta MUL_B
  ldy.l #MUL_STEPS
math_multiply:
  lda MUL_P
  clc
  adc.l #0x9e3779b9
  sta MUL_A              ; A = low half + a constant
  lda MUL_P
  eor MUL_P + 4
  sta MUL_B              ; B = low half ^ high half
  sep #0x20
  lda MUL_P + 7
  sta MUL_A
  eor MUL_P + 7
  sta MUL_B
  eor MUL_P + 7
  sta MUL_A + 1
  rep #0x20
  dey
  bne math_multiply
  ldx MUL_P
  ldy MUL_P + 4
  lda.l #0
  tcd
  phy
  txa
  ldx.l #M_SIZE
  jsr math_result
  pla
;; Store A as the result at X in the first round, or compare. X goes to the next one.
math_result:
  ldy M_ROUND
  bne math_compare
  sta M_OUT, x
math_compare:
  cmp M_OUT, x
  beq math_result_good
  inc M_BAD
math_result_good:
  inx
  inx
  inx
  inx
  rts

;; Print CR LF, wait until the line has left the pin, then pause. So no burst on the
;; wire is longer than one line, also with a send buffer. Received bytes are echoed
;; during the pause. Call with M=0.
newline:
  php
  sep #0x20
  lda.b #13
  jsr putc
  lda.b #10
  jsr putc
newline_sent:
  lda UART_CTL
  and.b #UART_SENDING
  bne newline_sent
  plp
  phx
  ldx.l #GAP_DELAY
  jsr delay_x
  plx
  rts

;; Print the zero terminated string at strings + X.
puts:
  php
  sep #0x20
puts_loop:
  lda strings, x
  beq puts_done
  jsr putc
  inx
  jmp puts_loop
puts_done:
  plp
  rts

;; Print 32-bit A as 8 hex digits (call with M=0, X=0).
puthex32:
  php
  sta HEXT
  phx
  sep #0x20
  ldx.l #3
puthex32_loop:
  lda HEXT, x
  lsr
  lsr
  lsr
  lsr
  jsr putnib
  lda HEXT, x
  and.b #0x0f
  jsr putnib
  dex
  bpl puthex32_loop
  plx
  plp
  rts

;; Print the low nibble of 8-bit A as a hex digit (M=1).
;; Tests the sign: A is 0 to 15 here.
putnib:
  cmp.b #10
  bpl putnib_af
  clc
  adc.b #'0'
  jmp putc
putnib_af:
  clc
  adc.b #'A' - 10
  jmp putc

;; Send 8-bit A (M=1) once there is room for it.
putc:
  pha
putc_wait:
  lda UART_CTL
  and.b #UART_TX_FULL
  bne putc_wait
  pla
  sta UART_TX
  rts

crc_data:
  .ascii "123456789"
  db 0, 0, 0, 0

strings:
s_banner:
  .asciiz "W65C832 (Mike Kohn core) on Tang Nano 20K"
s_mode:
  .asciiz "65C832 native mode, A/X/Y = 32 bit"
s_fib:
  .asciiz "fib(47)     = "
s_crc:
  .asciiz "crc32(1-9)  = "
s_mul:
  .asciiz "123456*7890 = "
s_ram:
  .asciiz "ram stop    = "
s_blk:
  .asciiz "ram blocks  = "
s_sd:
  .asciiz "sd "
s_ready:
  .asciiz "ready"
s_bytes:
  .asciiz "bytes "
s_sum:
  .asciiz " sum "
s_loads:
  .asciiz " loads "
s_math:
  .asciiz "math"
s_rounds:
  .asciiz "rounds "
s_wrong:
  .asciiz " wrong "
s_state:
  .asciiz " state "
s_exp:
  .asciiz " exp "
s_pass:
  .asciiz " PASS"
s_fail:
  .asciiz " FAIL"
s_allpass:
  .asciiz "RESULT: ALL 5 TESTS PASSED"
s_failed:
  .asciiz "RESULT: FAILED TESTS = "
s_tick:
  .asciiz "tick "
s_s2:
  .asciiz " S2="
