;; Is 2^521 - 1 prime? The Lucas-Lehmer test on a W65C832 with the 32 x 32 bit multiplier.
;;
;; Start with 4. Do this P - 2 times: square, subtract 2, keep the remainder of a division by
;; 2^P - 1. The number 2^P - 1 is prime if the last remainder is 0, and only then.
;;
;; The design "system" with this program in ROM: python build.py prime (see README.md).
;; The text goes to the serial port, 115200 baud.
;;
;; The board has no timer. The serial port is the clock here: it needs the same time for each
;; byte. While the program calculates, it keeps the send buffer full with carriage returns, which
;; a terminal does not show. The number of bytes that went in is the time.
;;
;; WIDTH 16 makes the same program with a 16 bit A, X and Y in the calculation (65816 mode).
;; check.py makes that one, to compare the clocks.
;;
;; Memory: 0x00 to 0x43 NUM, 0x44 to 0xcb SQ, 0xcc to 0xff variables, 0x100 to 0x1ff stack.

.65832

WIDTH     equ 32
P1        equ 521
P2        equ 523                 ; must have as many words of 16 bits as P1
;; .if of naken_asm knows only plain numbers. So these three are not calculated from P1.
WORDS     equ 17                  ; words of 32 bits for P1 bits
SQ_WORDS  equ 34                  ; two times that
ODD       equ 1                   ; WORDS modulo 2
LAST      equ (WORDS-1)

UART_TX   equ 0x800b
UART_RX   equ 0x800c
UART_CTL  equ 0x800d
BUTTON    equ 0x8000
LED_RED   equ 0x8014
LED_GREEN equ 0x8015
LED_BLUE  equ 0x8016
LED_DIM   equ 0x10
MUL_A     equ 0x8020
MUL_B     equ 0x8024
MUL_P     equ 0x8028

NUM       equ 0x00                ; the number, 17 words of 32 bits, low word first
SQ        equ 0x44                ; its square, 34 words. Also 160 decimal digits
MASK      equ 0xcc                ; the bits of P in the last word
TOP_BIT   equ 0xd0                ; MASK + 1
SHIFT     equ 0xd4                ; 2^32 / TOP_BIT. A product with it is a shift
COUNT     equ 0xd8
TIME      equ 0xdc                ; bytes that went to the serial port
FRACTION  equ 0xe0
STARTED   equ 0xe4                ; 0 before the first digit that is not 0
HIGH      equ 0xe8                ; only with WIDTH 16
PRIME     equ 0xec                ; 0: the last remainder is 0

BCD       equ 80                  ; bytes for the decimal digits
LINE      equ 64                  ; digits in a line
CR        equ 13
LF        equ 10

;; One byte on the serial port: 10 bits of 586 clocks, and 1 clock. SECOND is 2^32 * 5861 / 67500000.
SECOND    equ 372933

;; How long an answer and its color stay: passes of DEX and BNE. With 9 clocks for each, 1 second.
HOLD      equ 7500000

;; The word of NUM with bit P, and that bit in TOP_BIT.
TOP       equ NUM+(P1/WIDTH)*(WIDTH/8)
TOP_WORD  equ TOP_BIT+((P1/WIDTH)*(WIDTH/8))%4

.macro full_mode
  sec
  clv
  .db 0x42, 0xfb                  ; xfe: A, X and Y have 32 bits
  rep #0x30
.endm

.org 0x4000
  jmp start

;; ---------------------------------------------------------------- the calculation

;; One product NUM[i] * NUM[j], added to SQ[i + j]. MUL_A has NUM[i] and X is 4 * i. Loads and
;; stores do not change the carry. So one chain of carries goes through many products.
.macro product(j)
.if j < WORDS
.if WIDTH == 32
  lda NUM+4*j
  sta MUL_B
  lda MUL_P
  adc SQ+4*j,x
  sta SQ+4*j,x
  lda MUL_P+4
  adc SQ+4*j+4,x
  sta SQ+4*j+4,x
.else
  lda NUM+4*j
  sta MUL_B
  lda NUM+4*j+2
  sta MUL_B+2
  lda MUL_P
  adc SQ+4*j,x
  sta SQ+4*j,x
  lda MUL_P+2
  adc SQ+4*j+2,x
  sta SQ+4*j+2,x
  lda MUL_P+4
  adc SQ+4*j+4,x
  sta SQ+4*j+4,x
  lda MUL_P+6
  adc SQ+4*j+6,x
  sta SQ+4*j+6,x
.endif
.endif
.endm

;; The carry behind the last product of a chain.
.macro chain_carry
.if WIDTH == 32
  lda SQ+4*WORDS,x
  adc.l #0
  sta SQ+4*WORDS,x
.else
  lda SQ+4*WORDS,x
  adc.w #0
  sta SQ+4*WORDS,x
  lda SQ+4*WORDS+2,x
  adc.w #0
  sta SQ+4*WORDS+2,x
.endif
.endm

;; SQ[i] = 0, SQ[i] * 2 + carry, and SQ += NUM[i] * NUM[i].
.macro clear(i)
.if i < SQ_WORDS
  stz SQ+4*i
.if WIDTH == 16
  stz SQ+4*i+2
.endif
.endif
.endm

.macro double(i)
.if i < SQ_WORDS
  rol SQ+4*i
.if WIDTH == 16
  rol SQ+4*i+2
.endif
.endif
.endm

.macro own_square(i)
.if i < WORDS
.if WIDTH == 32
  lda NUM+4*i
  sta MUL_A
  sta MUL_B
  lda MUL_P
  adc SQ+8*i
  sta SQ+8*i
  lda MUL_P+4
  adc SQ+8*i+4
  sta SQ+8*i+4
.else
  lda NUM+4*i
  sta MUL_A
  sta MUL_B
  lda NUM+4*i+2
  sta MUL_A+2
  sta MUL_B+2
  lda MUL_P
  adc SQ+8*i
  sta SQ+8*i
  lda MUL_P+2
  adc SQ+8*i+2
  sta SQ+8*i+2
  lda MUL_P+4
  adc SQ+8*i+4
  sta SQ+8*i+4
  lda MUL_P+6
  adc SQ+8*i+6
  sta SQ+8*i+6
.endif
.endif
.endm

;; NUM[i] = SQ[i] + the word i of SQ / 2^P. The product with SHIFT moves a word to the right: X keeps
;; the high half for this word, and the low half is for the word below.
.macro reduce(i)
.if i < WORDS
.if WIDTH == 32
  lda SQ+4*i+4*WORDS
  sta MUL_B
  txa
  ora MUL_P
  adc SQ+4*i
  sta NUM+4*i
  ldx MUL_P+4
.else
  lda SQ+4*i+4*WORDS
  sta MUL_B
  lda SQ+4*i+4*WORDS+2
  sta MUL_B+2
  txa
  ora MUL_P
  adc SQ+4*i
  sta NUM+4*i
  lda HIGH
  ora MUL_P+2
  adc SQ+4*i+2
  sta NUM+4*i+2
  ldx MUL_P+4
  lda MUL_P+6
  sta HIGH
.endif
.endif
.endm

.macro subtract(n)
.if WIDTH == 32
  sbc.l #n
.else
  sbc.w #n
.endif
.endm

.macro load_x(n)
.if WIDTH == 32
  ldx.l #n
.else
  ldx.w #n
.endif
.endm

.macro compare_x(n)
.if WIDTH == 32
  cpx.l #n
.else
  cpx.w #n
.endif
.endm

;; Two chains for each i: the products with i + 1, i + 3 ... and those with i + 2, i + 4 ...
;; In a chain each product begins where the one before it ends. .dc16 of the first j of both.
chains:
  .dc16 p1, p2, p2, p3, p3, p4, p4, p5, p5, p6, p6, p7, p7, p8, p8, p9
  .dc16 p9, p10, p10, p11, p11, p12, p12, p13, p13, p14, p14, p15, p15, p16, p16, p17

p1:
  product(1)
p3:
  product(3)
p5:
  product(5)
p7:
  product(7)
p9:
  product(9)
p11:
  product(11)
p13:
  product(13)
p15:
  product(15)
p17:
.if ODD == 1
  chain_carry
.endif
  rts

p2:
  product(2)
p4:
  product(4)
p6:
  product(6)
p8:
  product(8)
p10:
  product(10)
p12:
  product(12)
p14:
  product(14)
p16:
  product(16)
.if ODD == 0
  chain_carry
.endif
  rts

;; NUM = (NUM * NUM - 2) modulo 2^P - 1. NUM is less than 2^P - 1, before and after.
square:
.if WIDTH == 16
  sep #0x40
  clc
  .db 0x42, 0xfb                  ; xfe: 65816 mode, A, X and Y have 16 bits
  rep #0x30
.endif
  clear(0)
  clear(1)
  clear(2)
  clear(3)
  clear(4)
  clear(5)
  clear(6)
  clear(7)
  clear(8)
  clear(9)
  clear(10)
  clear(11)
  clear(12)
  clear(13)
  clear(14)
  clear(15)
  clear(16)
  clear(17)
  clear(18)
  clear(19)
  clear(20)
  clear(21)
  clear(22)
  clear(23)
  clear(24)
  clear(25)
  clear(26)
  clear(27)
  clear(28)
  clear(29)
  clear(30)
  clear(31)
  clear(32)
  clear(33)

  ;; The products of two different words. Each one is there one time.
  load_x(0)
row:
  lda NUM,x
  sta MUL_A
.if WIDTH == 16
  lda NUM+2,x
  sta MUL_A+2
.endif
  clc
  jsr (chains,x)
  clc
  jsr (chains+2,x)
  inx
  inx
  inx
  inx
  compare_x(4*LAST)
  bne row

  ;; Two times that, and the square of each word.
  clc
  double(0)
  double(1)
  double(2)
  double(3)
  double(4)
  double(5)
  double(6)
  double(7)
  double(8)
  double(9)
  double(10)
  double(11)
  double(12)
  double(13)
  double(14)
  double(15)
  double(16)
  double(17)
  double(18)
  double(19)
  double(20)
  double(21)
  double(22)
  double(23)
  double(24)
  double(25)
  double(26)
  double(27)
  double(28)
  double(29)
  double(30)
  double(31)
  double(32)
  double(33)
  clc
  own_square(0)
  own_square(1)
  own_square(2)
  own_square(3)
  own_square(4)
  own_square(5)
  own_square(6)
  own_square(7)
  own_square(8)
  own_square(9)
  own_square(10)
  own_square(11)
  own_square(12)
  own_square(13)
  own_square(14)
  own_square(15)
  own_square(16)

  ;; Modulo 2^P - 1, 2^P is 1. So the bits from P on are added at bit 0. No division.
  lda SHIFT
  sta MUL_A
.if WIDTH == 16
  lda SHIFT+2
  sta MUL_A+2
.endif
  lda SQ+4*LAST
  sta MUL_B
  and MASK
  sta SQ+4*LAST
.if WIDTH == 16
  lda SQ+4*LAST+2
  sta MUL_B+2
  and MASK+2
  sta SQ+4*LAST+2
  lda MUL_P+6
  sta HIGH
.endif
  ldx MUL_P+4
  clc
  reduce(0)
  reduce(1)
  reduce(2)
  reduce(3)
  reduce(4)
  reduce(5)
  reduce(6)
  reduce(7)
  reduce(8)
  reduce(9)
  reduce(10)
  reduce(11)
  reduce(12)
  reduce(13)
  reduce(14)
  reduce(15)
  reduce(16)

  ;; Bit P can be 1 now. It counts 1 too, so then the 2 is a 1.
  lda TOP
  cmp TOP_WORD
  bcc minus_2
  sbc TOP_WORD
  sta TOP
  lda NUM
  sec
  subtract(1)
  bra minus_done
minus_2:
  lda NUM
  sec
  subtract(2)
minus_done:
  sta NUM
  bcs squared
  load_x(WIDTH/8)
borrow:
  lda NUM,x                       ; the carry is 0 here
  subtract(0)
  sta NUM,x
  bcs squared
  inx
  inx
.if WIDTH == 32
  inx
  inx
.endif
  compare_x(4*WORDS)
  bne borrow
  ;; It was 0 or 1, so it is less than 0 now. Add 2^P - 1.
  lda NUM+4*LAST
  and MASK
  sta NUM+4*LAST
.if WIDTH == 16
  lda NUM+4*LAST+2
  and MASK+2
  sta NUM+4*LAST+2
.endif
  lda NUM
  subtract(1)                     ; the carry is 1
  sta NUM
squared:
.if WIDTH == 16
  full_mode
.endif
  rts

;; ---------------------------------------------------------------- one test

.macro exponent(p)
  lda.l #(1<<(p%32))-1
  sta MASK
  inc
  sta TOP_BIT
  lda.l #1<<(32-p%32)
  sta SHIFT
  lda.l #p-2
  sta COUNT
.endm

;; Prints the number, does the test and prints the last remainder. PRIME is 0 if it is 0.
test:
  lda.l #0xffffffff
  ldx.l #4*LAST-4
ones:
  sta NUM,x
  dex
  dex
  dex
  dex
  bpl ones
  lda MASK
  sta NUM+4*LAST
  jsr decimal
  ldx.l #t_rule
  jsr puts

  ldx.l #4*LAST
zeros:
  stz NUM,x
  dex
  dex
  dex
  dex
  bne zeros
  lda.l #4
  sta NUM
  sep #0x20
  lda.b #LED_DIM
  sta LED_BLUE
  stz LED_GREEN
  stz LED_RED
  rep #0x20
  jsr fill
  stz TIME                        ; the buffer is full: the time starts
squarings:
  jsr square
square_end:
  jsr fill
  dec COUNT
  bne squarings

  ldx.l #4*LAST
  lda.l #0
check_zero:
  ora NUM,x
  dex
  dex
  dex
  dex
  bpl check_zero
  sta PRIME
  ldx.l #t_last
  jsr puts
  jsr decimal
  jmp newline

;; Fills the send buffer and counts the bytes in TIME.
fill:
  ldx TIME
  sep #0x20
fill_next:
  lda UART_CTL
  lsr
  bcs fill_full
  lda.b #CR
  sta UART_TX
  inx
  bra fill_next
fill_full:
  rep #0x20
  stx TIME
  rts

;; ---------------------------------------------------------------- output

;; TIME in seconds with 3 digits after the point. The product has the seconds in its high half
;; and the fraction in its low half. The fraction times 10 gives the next digit.
seconds:
  lda TIME
  sta MUL_A
  lda.l #SECOND
  sta MUL_B
  lda MUL_P
  clc
  adc.l #2147484                  ; 0.0005
  sta FRACTION
  lda MUL_P+4
  adc.l #0
  jsr put_digit
  lda.l #'.'
  jsr putc
  ldy.l #3
seconds_next:
  lda FRACTION
  sta MUL_A
  lda.l #10
  sta MUL_B
  lda MUL_P
  sta FRACTION
  lda MUL_P+4
  jsr put_digit
  dey
  bne seconds_next
  rts

put_digit:
  ora.l #'0'
;; The byte in A, when there is room for it. A can have 8 or 32 bits, X and Y have 32.
putc:
  php
  sep #0x20
  pha
putc_wait:
  lda UART_CTL
  lsr
  bcs putc_wait
  pla
  sta UART_TX
  plp
  rts

newline:
  ldx.l #t_newline
;; The text at X. A 0 is its end.
puts:
  sep #0x20
puts_next:
  lda 0,x
  beq puts_end
  jsr putc
  inx
  bra puts_next
puts_end:
  rep #0x20
  rts

;; NUM as a decimal number, in lines of LINE digits. NUM is 0 after it.
;; For each bit from the top: digits = 2 * digits + bit. A 32 bit ADC in decimal mode has 8 digits.
decimal:
  ldx.l #BCD-4
decimal_clear:
  stz SQ,x
  dex
  dex
  dex
  dex
  bpl decimal_clear
  ldy.l #32*WORDS
decimal_bit:
  clc
  ldx.l #0
decimal_shift:
  rol NUM,x
  inx
  inx
  inx
  inx
  txa
  eor.l #4*WORDS                  ; a compare that does not change the carry
  bne decimal_shift
  sed
  ldx.l #0
decimal_add:
  lda SQ,x
  adc SQ,x
  sta SQ,x
  inx
  inx
  inx
  inx
  txa
  eor.l #BCD
  bne decimal_add
  cld
  dey
  bne decimal_bit

  stz STARTED                     ; and Y is 0: the next digit begins a line
  ldx.l #BCD-1
  sep #0x20
decimal_next:
  lda SQ,x
  lsr
  lsr
  lsr
  lsr
  jsr decimal_digit
  lda SQ,x
  and.b #15
  jsr decimal_digit
  dex
  bpl decimal_next
  lda STARTED
  bne decimal_end
  lda.b #'0'                      ; the number is 0
  jsr decimal_digit
decimal_end:
  rep #0x20
  rts

;; With 8 bit A. No zeros before the first digit. Y: digits that have room in this line.
decimal_digit:
  ora STARTED
  beq decimal_skip
  ora.b #'0'
  pha
  tya
  bne decimal_room
  phx
  ldx.l #t_line
  jsr puts
  sep #0x20
  plx
  ldy.l #LINE
decimal_room:
  dey
  lda.b #'0'
  sta STARTED
  pla
  jmp putc
decimal_skip:
  rts

;; ---------------------------------------------------------------- the program

start:
  clc
  xce                             ; 65816 mode
  full_mode
  cld
again:
  ldx.l #t_title
  jsr puts

  exponent(P1)
  jsr test
  ldx.l #t_prime_1
  lda PRIME
  beq answer_1
  ldx.l #t_not_1
answer_1:
  jsr answer
  ldx.l #t_story
  jsr puts

  exponent(P2)
  jsr test
  ldx.l #t_prime_2
  lda PRIME
  beq answer_2
  ldx.l #t_not_2
answer_2:
  jsr answer
  ldx.l #t_end
  jsr puts

  ;; Wait until S2 is up and then down, or for a byte from the PC. The text stays.
  sep #0x20
  lda UART_RX                     ; a byte that came before does not count
wait_up:
  lda BUTTON
  lsr
  bcs wait_up
wait_down:
  lda UART_CTL
  and.b #2
  bne wait_end
  lda BUTTON
  lsr
  bcc wait_down
wait_end:
  rep #0x20
  jmp again

;; The text at X and the time. When the PC has all of it, the color LED: green if PRIME is 0, or else
;; yellow. Then nothing more for 1 second, so that a person sees the color together with its text.
answer:
  jsr puts
  jsr seconds
  ldx.l #t_seconds
  jsr puts
  sep #0x20
answer_sent:
  lda UART_CTL
  and.b #5                        ; 0: all bytes have left the serial port
  bne answer_sent
  lda.b #LED_DIM
  sta LED_GREEN
  ldy PRIME
  beq answer_led
  sta LED_RED
answer_led:
  stz LED_BLUE
  rep #0x20
  ldx.l #HOLD
answer_hold:
  dex
  bne answer_hold
  rts

t_title:
  .db CR, LF, "W65C832: a 6502 with 32 bit registers. It was never made as a chip.", CR, LF
  .db CR, LF, "Is 2^521 - 1 a prime number? It has 157 digits:", 0
t_story:
  .db "In 1952 the computer SWAC found this prime number.", CR, LF
  .db CR, LF, "Is 2^523 - 1 a prime number? It has 158 digits:", 0
t_rule:
  .db CR, LF, "Start with 4. Square it, subtract 2, divide by this number, keep the remainder.", CR, LF
  .db "Do this again and again. If the last remainder is 0, the number is prime.", CR, LF, 0
t_last:
  .db "The last remainder:", 0
t_line:
  .db CR, LF, "  ", 0
t_prime_1:
  .db "2^521 - 1 is PRIME. 519 steps in ", 0
t_not_1:
  .db "2^521 - 1 is NOT prime. 519 steps in ", 0
t_prime_2:
  .db "2^523 - 1 is PRIME. 521 steps in ", 0
t_not_2:
  .db "2^523 - 1 is NOT prime. 521 steps in ", 0
t_seconds:
  .db " s."
t_newline:
  .db CR, LF, 0
t_end:
  .db CR, LF, "The same program with 16 bit registers needs 0.345 s for 2^521 - 1.", CR, LF
  .db "Press S2, or a key on the PC, to start again.", CR, LF, 0
