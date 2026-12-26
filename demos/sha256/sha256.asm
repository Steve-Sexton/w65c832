;; SHA-256 of a typed line, for the monitor design. Key T of tools/monitor.py types the line.
;;
;; SHA-256 works with words of 32 bits, so each word fits in A.
;;
;;   Rotate by 8, 16, 24  A word is in memory two times, one after the other. A load that starts
;;                        1, 2 or 3 bytes later gets the word with this rotation.
;;   Sliding window       The 8 working words, the 16 words of the message schedule and the
;;                        temporary words are all in the direct page. After each round D goes down
;;                        by 4. So each word gets its new name with no copy.
;;   Line stored backward SHA-256 wants the first byte of a word at the top. The first letter of
;;                        the line has the highest address, so no byte must be swapped.
;;
;; The CPU gets a new hash after each key. The code of a block has no branch that depends on the text.
;;
;; S1 (IRQ): the next letter in the last place of the line. S2 (NMI): compare 8, 16 and 32 bit A.
;;
;; Memory:
;;   0x0010  variables. D is 0 outside of begin_block, rounds and end_block
;;   0x01ff  stack
;;   0x0200  counters of the handlers, results of 32 bytes
;;   0x0300  the sliding window, up to 0x046f
;;   0x0600  the line, 3 blocks of 64 bytes, from high to low
;;   0x0700  a copy of the last line, for S1
;;   0xc000  this program. 0xff00: addresses for check.py

.65832

SPI_TX_0  equ 0x8001
SPI_CTL_0 equ 0x8003
SPI_DIV_0 equ 0x8005
PORT1     equ 0x800a     ; color LCD: bit 0 reset (0 = reset), bit 1 D/C, bit 2 CS (0 = on)
UART_TX   equ 0x800b
UART_RX   equ 0x800c
UART_CTL  equ 0x800d
SPI_TX_1  equ 0x800e
SPI_CTL_1 equ 0x8010
SPI_CS_1  equ 0x8011
SPI_DIV_1 equ 0x8012

;; Variables, 32 bits each, direct page.
POS     equ 0x10         ; address of the next letter = TOP - length
DIRTY   equ 0x14         ; 1: the line changed, and its hash is not calculated yet
FRESH   equ 0x18         ; 1: no key since the last result
KEY     equ 0x1c         ; the last key
SEEN1   equ 0x20         ; presses of S1 that are done
SEEN2   equ 0x24
TABLE   equ 0x28         ; 1: the comparison is the last text. 2: there is no result yet
BLOCKS  equ 0x2c         ; of the line that has its hash in HASH
LENGTH  equ 0x30         ; of this line
CHANGED equ 0x34         ; bits
LAST    equ 0x38         ; POS of the last line that was not empty
BLOCK   equ 0x3c         ; lowest address of the present block
LOW     equ 0x40         ; lowest address of the last block
CLOCKS  equ 0x44         ; clocks for one block, measured
NUM     equ 0x48
BCD     equ 0x4c
WIDTH   equ 0x50         ; of a number. Places without a digit are spaces
DOT     equ 0x54         ; digits after the point
LCD     equ 0x58         ; 1: putc sends to the text LCD
BITS    equ 0x5c
ON      equ 0x60         ; color of a bit with 1, and the start bit of the SPI port
OFF     equ 0x64
LINE_Y  equ 0x68
COUNT   equ 0x6c
WORK    equ 0x70         ; turns of wait_end after a job
EMPTY   equ 0x74         ; and after an empty job
BAD     equ 0x78         ; not 0: somebody stopped the CPU. It does not find each stop: see The clock
STATE1  equ 0x7c         ; presses at the start of a measurement
STATE2  equ 0x80
LANES   equ 0x84         ; clocks of the 3 lanes, 12 bytes

;; The words of one round, for the comparison
R_H     equ 0xa0
R_S1    equ 0xa4
R_CH    equ 0xa8
R_K     equ 0xac
R_W     equ 0xb0
R_D     equ 0xb4
R_S0    equ 0xb8
R_MAJ   equ 0xbc
R_T1    equ 0xc0
R_E     equ 0xc4
R_A     equ 0xc8

PRESS1  equ 0x0200       ; only the handlers write these two
PRESS2  equ 0x0204
LIMIT   equ 0x0208       ; 4 x the number of the round where rounds stops
JOB     equ 0x020c       ; address of the work to measure
HASH    equ 0x0220       ; the result, 8 words
BEFORE  equ 0x0240       ; the hash of the picture before
PRINTED equ 0x0260       ; the last printed result
DIFF    equ 0x0280       ; 1 for each bit that changed

LINE    equ 0x0600
TOP     equ 0x06bf       ; the first letter
COPY    equ 0x0700
MAXIMUM equ 183          ; 3 blocks - 9 bytes

;; The sliding window: addresses in the direct page. START is D in round 0.
START   equ 0x0400
A_      equ 0            ; a new A comes at D - 4 and D goes down by 4
B_      equ 4
C_      equ 8
D_      equ 12           ; D + T1 stays here. It is E of the next round
E_      equ 16
F_      equ 20
G_      equ 24
H_      equ 28           ; not necessary after T1: T1 goes here
T       equ 32           ; a word two times, 8 bytes
AB      equ 40           ; A xor B. In the next round it is BC
BC      equ 44           ; B xor C
U       equ 40           ; the same place, before AB is written
W       equ 108          ; W of this round. W of the round before is 4 higher
FIRST_W equ 0x0430       ; W 15 in round 0. W 0 is 60 higher

CLOCK_TURN equ 23        ; clocks of one turn of the loop in wait_end

.macro XFE
  .db 0x42, 0xfb
.endm

.macro ROL1              ; rotate A left by 1. Carry is 0 after it
  asl
  adc.l #0
.endm

.macro ROR1              ; rotate A right by 1. Changes Y
  tay
  lsr                    ; carry = bit 0
  tya
  ror
.endm

.macro PRINT(text)       ; A and X have 32 bits
  ldx.l #text
  jsr print_text
.endm

.org 0xc000
  jmp begin

;; Tables and data are before the code that reads them (docs/naken-asm.md).
K:                       ; 64 constants of the standard
  .dc32 0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5
  .dc32 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174
  .dc32 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da
  .dc32 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967
  .dc32 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85
  .dc32 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070
  .dc32 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3
  .dc32 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
first_hash:              ; the start value of the standard
  .dc32 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
abc_hash:                ; the result for abc in the examples of the standard
  .dc32 0xba7816bf, 0x8f01cfea, 0x414140de, 0x5dae2223, 0xb00361a3, 0x96177a9c, 0xb410ff61, 0xf20015ad
round_words:             ; any 8 words for the comparison
  .dc32 0x5be0cd19, 0x3587272b, 0x1f85c98c, 0x428a2f98, 0x61626380, 0xa54ff53a, 0xce20b47e, 0x3a6fe667

colors:                  ; RRRGGGBB for each word, and the start bit of the SPI port in bits 23:16
  .dc32 0x000200e0, 0x000200f0, 0x000200fc, 0x0002001c, 0x0002001f, 0x0002004b, 0x0002008b, 0x000200eb
COLOR_OFF  equ 0x00020025
COLOR_GAP  equ 0x00020000
COLOR_NEW  equ 0x000200ff
COLOR_SAME equ 0x00020000

lcd_setup:               ; one byte for each pixel (remap 0x32)
  .db 0xae, 0xa0, 0x32, 0xa1, 0x00, 0xa2, 0x00, 0xa4, 0xa8, 0x3f, 0xad, 0x8e, 0xb0, 0x0b
  .db 0xb1, 0x31, 0xb3, 0xf0, 0x8a, 0x64, 0x8b, 0x78, 0x8c, 0x64, 0xbb, 0x3a, 0xbe, 0x3e
  .db 0x87, 0x06, 0x81, 0x91, 0x82, 0x50, 0x83, 0x7d, 0xaf
lcd_window:
  .db 0x15, 0, 95, 0x75, 0, 63
lcd_window_end:

intro_text:
  .db 13, 10, "SHA-256: a text gives 256 bits. Change one letter: about half of them change."
  .db 13, 10, "W65C832: a 6502 with 32 bit registers. Each word of SHA-256 fits in A.", 0
PROMPT_SIZE equ 21
new_line:
  .db 13, 10, 0
length_text:
  .db 13, 10, "Length ", 0
blocks_text:
  .db ", blocks of 64 bytes: ", 0
block_text:
  .db ". One block: ", 0
time_text:
  .db " clocks, ", 0
ms_text:
  .db " ms at 27 MHz", 13, 10, 0
changed_text:
  .db " of 256 bits are different from the result before", 0
abc_good_text:
  .db "The standard, FIPS 180-4, has the same result for abc", 0
abc_wrong_text:
  .db "WRONG: the standard, FIPS 180-4, has another result for abc", 0
prompt_text:
  .db 13, 10, "Type a line (key T): ", 0
table_text:
  .db 13, "The 7 additions of one round, with 3 sizes of A:", 0
text_8:
  .db 13, 10, " 8 bit A: ", 0
text_16:
  .db 13, 10, "16 bit A: ", 0
text_32:
  .db 13, 10, "32 bit A: ", 0
clocks_text:
  .db " clocks, speed ", 0
times_text:
  .db " x", 0
lcd_clear:
  .db "|-", 0
lcd_1:
  .db "SHA-256 of your lineLength ", 0
lcd_2:
  .db ", blocks ", 0
lcd_3:
  .db "Bits changed ", 0
lcd_4:
  .db "/256S1 letter S2 compare", 0
lcd_full:
  .db "/256Line is full. ENTER ", 0

abc_text:
  .db "abc", 0

lanes_table:
  .dw add_8, empty_8, add_16, empty_16, add_32, empty_32
lanes_texts:
  .dw text_8, text_16, text_32

;; ---- SHA-256 of one block. A, X and Y have 32 bits ----

;; Get the block at BLOCK and the hash until now into the window. X = 4 x number of the round.
begin_block:
  ldx BLOCK
  ldy.l #FIRST_W
  lda.l #63
  .db 0x54               ; mvn with 32 bit X and Y. No byte swap: see the first lines
  ldx.l #HASH
  ldy.l #START
  lda.l #31
  .db 0x54
  lda HASH+4             ; BC of round 0
  eor HASH+8
  sta START+BC
  lda.l #START
  tcd
  ldx.l #0
  rts

;; Rounds from X / 4 until LIMIT / 4.
rounds:
  cpx.l #64
  bcs schedule
  jmp round
schedule:
  ;; W = W16 + s0(W15) + W7 + s1(W2), with W16 = W of 16 rounds before.
  ;; s0 = rotate right by 7 and 18, shift right by 3
  lda W+60
  sta T
  sta T+4
  lda T+3                ; rotated right by 24
  ROL1
  ROL1
  ROL1
  ROL1
  ROL1
  eor T+1                ; by 8
  ROL1                   ; 24 - 6 = 18, 8 - 1 = 7
  sta U
  lda W+60
  lsr
  lsr
  lsr
  eor U
  clc
  adc W+64
  clc
  adc W+28
  sta W
  ;; s1 = rotate right by 17 and 19, shift right by 10
  lda W+8
  sta T
  sta T+4
  lda T+2                ; by 16
  ROR1
  ROR1
  eor T+2
  ROR1                   ; 16 + 3 = 19, 16 + 1 = 17
  sta U
  stz T+4
  lda T+1                ; shifted right by 8, because 0 is above it now
  lsr
  lsr
  eor U
  clc
  adc W
  sta W

round:
  ;; T1 = H + S1(E) + ch(E, F, G) + K + W. S1 = rotate right by 6, 11 and 25
  lda E_
  sta T
  sta T+4
  ROR1
  ROR1
  ROR1
  eor T+1                ; by 8
  ROR1
  ROR1
  eor T+3                ; by 24
  ROR1                   ; 0 + 6 = 6, 8 + 3 = 11, 24 + 1 = 25
  clc
  adc H_
  clc
  adc K,x
  clc
  adc W
  sta H_
  lda F_
  eor G_
  and E_
  eor G_
  clc
  adc H_
  sta H_
  ;; D = D + T1
  clc
  adc D_
  sta D_
  ;; A = T1 + S0(A) + maj(A, B, C). S0 = rotate right by 2, 13 and 22
  lda A_
  sta T
  sta T+4
  lda T+1                ; by 8
  ROL1
  ROL1
  ROL1
  eor T+2                ; by 16
  ROL1
  eor T+3                ; by 24
  ROL1
  ROL1                   ; 8 - 6 = 2, 16 - 3 = 13, 24 - 2 = 22
  adc H_
  sta H_
  lda A_
  eor B_
  sta AB
  and BC
  eor B_                 ; maj = ((A xor B) and (B xor C)) xor B
  clc
  adc H_
  tay
  ;; The window moves: A gets the name B, B gets the name C, and so on. So do all W.
  tdc
  sec
  sbc.l #4
  tcd
  sty A_
  inx
  inx
  inx
  inx
  cpx LIMIT
  beq rounds_end
  jmp rounds
rounds_end:
  jmp rounds_done        ; as long as "jmp rounds", so rounds in parts take the same clocks
rounds_done:
  rts

;; Add the working words to the hash.
end_block:
  lda.l #0
  tcd
  ldx.l #28
add_word:
  lda HASH,x
  clc
  adc START-256,x
  sta HASH,x
  dex
  dex
  dex
  dex
  bpl add_word
  rts

one_block:
  jsr begin_block
  jsr rounds
  jsr end_block
one_block_end:
  rts

;; HASH = SHA-256 of the line.
hash_line:
  lda.l #TOP
  sec
  sbc POS
  sta LENGTH
  clc
  adc.l #72              ; 1 byte 0x80, 8 bytes of length, and round up
  lsr
  lsr
  lsr
  lsr
  lsr
  lsr
  sta BLOCKS
  tax
  lda.l #TOP+1
find_low:
  sec
  sbc.l #64
  dex
  bne find_low
  sta LOW

  ldx POS
  sep #0x20
  lda.b #0x80            ; the end mark
  sta 0,x
clear_rest:
  dex
  stz 0,x
  cpx LOW
  bne clear_rest
  rep #0x20
  lda LENGTH
  asl
  asl
  asl
  sta 0,x                ; the length in bits, in the last word

  jsr start_hash
  lda.l #TOP-63
next_block:
  sta BLOCK
  jsr one_block
  lda BLOCK
  sec
  sbc.l #64
  cmp LOW
  bcs next_block
  rts

start_hash:
  lda.l #256
  sta LIMIT
  ldx.l #first_hash
  ldy.l #HASH
copy_32:                 ; 32 bytes from X to Y
  lda.l #31
  .db 0x54
  rts

;; DIFF = HASH xor the 32 bytes at X. A = number of bits that are different.
compare:
  stz COUNT
  ldy.l #0
compare_word:
  lda HASH,y
  eor 0,x
  sta DIFF,y
compare_bit:
  asl
  bcc no_bit
  inc COUNT
no_bit:
  cmp.l #0
  bne compare_bit
  inx
  inx
  inx
  inx
  iny
  iny
  iny
  iny
  cpy.l #32
  bne compare_word
  lda COUNT
  rts

;; ---- The clock ----
;; The design has no timer. But a transfer on SPI port 1 with the largest divider has a fixed end:
;; 19 x 256 clocks after the end of the transfer before. (Chip select is off, so the text LCD does
;; not see it.) time_job waits for an end, does the job, and counts the turns of a loop until the
;; next end. More work gives fewer turns. An empty job gives the turns for no work.
;;
;; One turn is 23 clocks. That is not exact enough. So each job is measured 23 times. All waits use
;; the same loop, and each time the end comes at another one of its 23 clocks. Then the turns after
;; 23 empty jobs minus the turns after 23 jobs are the clocks of the job. check.py compares them
;; with the counter of the monitor.
;;
;; Do not stop the CPU in a measurement. The end of the transfer still comes, and then turns are
;; missing. The program finds the stop only if fewer than 2 turns are left, and measures again.
;; After a shorter stop the clocks are wrong.

;; Wait for the end of a transfer, start the next one. X = turns. A has 8 bits.
wait_end:
  ldx.l #0
  ldy.l #0
wait_turn:
  inx
  lda.w SPI_CTL_1,y      ; the index makes a turn 1 clock longer: 23, a prime number
  bne wait_turn
  lda.b #2
  sta SPI_CTL_1
  rts

;; Do the job at JOB, A = its turns. X stays, so rounds can go on. D can have each value.
time_job:
  phx
  sep #0x20
  jsr wait_end
  rep #0x20
  plx
  pea time_back-1
  jmp (JOB)
time_back:
  phx
  sep #0x20
  jsr wait_end
  rep #0x20
  txa
  plx
  cmp.l #2               ; the end came before the loop: somebody stopped the CPU for a long time
  bcs nothing
  inc.w BAD
nothing:
  rts

measure_start:
  stz WORK
  stz EMPTY
  stz BAD
  lda PRESS1
  sta STATE1
  lda PRESS2
  sta STATE2
  lda.l #CLOCK_TURN
  sta COUNT
  sep #0x20
  lda.b #7
  sta SPI_DIV_1
  lda.b #2
  sta SPI_CTL_1
  rep #0x20
  rts

;; Z = 1: no button was pressed in the measurement, and BAD is 0.
measure_end:
  sep #0x20
measure_wait:
  lda SPI_CTL_1
  bne measure_wait
  stz SPI_DIV_1
  rep #0x20
  lda PRESS1
  eor STATE1
  sta NUM
  lda PRESS2
  eor STATE2
  ora NUM
  ora BAD
  rts

;; The jobs of one block. one_block also needs 3 JSR and RTS.
job_begin:
  jsr begin_block
  rts
job_end:
  jsr end_block
  rts
job_call:
  jsr nothing
  rts
JOBS    equ 35           ; these 3, and 2 rounds 32 times

.macro MEASURE(job)      ; D can have each value, so the variables have 16 bit addresses
  lda.l #job
  sta JOB
  jsr time_job
  clc
  adc.w WORK
  sta.w WORK
.endm

;; CLOCKS = clocks of one_block. Uses HASH and the first block of the line.
measure_block:
  jsr start_hash
  lda.l #TOP-63
  sta BLOCK
  jsr measure_start
measure_pass:
  MEASURE(job_begin)
  lda.l #8
measure_rounds:
  sta LIMIT
  MEASURE(rounds)
  lda LIMIT
  clc
  adc.l #8
  cmp.l #264
  bne measure_rounds
  MEASURE(job_end)
  MEASURE(job_call)
  dec COUNT
  beq passes_done
  jmp measure_pass
passes_done:
  lda.l #nothing
  sta JOB
  lda.l #CLOCK_TURN
  sta COUNT
measure_empty:
  jsr time_job
  clc
  adc EMPTY
  sta EMPTY
  dec COUNT
  bne measure_empty
  jsr measure_end
  beq measure_good
  jmp measure_block
measure_good:
  ldx.l #JOBS            ; CLOCKS = JOBS x EMPTY - WORK
  lda.l #0
add_empty:
  clc
  adc EMPTY
  dex
  bne add_empty
  sec
  sbc WORK
  sta CLOCKS
  rts

;; ---- Compare 8, 16 and 32 bit A: the 7 additions of one round ----
;; T1 = H + S1 + ch + K + W, E = D + T1, A = T1 + S0 + maj

;; The 8 and 16 bit code is as fast as we could make it, because slow code gives a false result.
;; It adds the low halves of all 5 words of T1 first, and then the high halves. So the sum stays in A.
;; Each carry out of the low half must go into the high half:
;;   The first 3 carries  The place in the code is the counter. There are 4 copies of the code for
;;                        the high half, for 0 to 3 carries. SEC before an ADC adds one of them.
;;   The last carry       It stays in the C flag until the first ADC of the high half.
;; CLC is only where C can be 1. X and Y keep parts of T1, because TXA is faster than a load.
;; The clocks depend a little on the words, because they decide the number of carries.

;; 8 bits: A has one byte of a half and B the other one. XBA changes their places.
;; One more word:
.macro MORE_8(p)
  xba
  adc p
  xba
  adc p+1
.endm

;; The last word and the store
.macro LAST_8(p, sum)
  xba
  adc p
  sta sum
  xba
  adc p+1
  sta sum+1
.endm

;; The last word of the low half of T1. X = its byte 0, Y = its byte 1
.macro LOW_END_8
  xba
  adc R_W
  sta R_T1
  tax
  xba
  adc R_W+1
  sta R_T1+1
  tay
.endm

;; The high half of T1: each of c1, c2, c3 is SEC for a carry or CLC for no carry
.macro HIGH_8(c1, c2, c3)
  lda R_H+2
  adc R_S1+2
  xba
  lda R_H+3
  adc R_S1+3
  c1
  MORE_8(R_CH+2)
  c2
  MORE_8(R_K+2)
  c3
  LAST_8(R_W+2, R_T1+2)
.endm

add_8:
  sep #0x20
  clc
  lda R_H
  adc R_S1
  xba
  lda R_H+1
  adc R_S1+1
  bcc h_1_0              ; h_n_c: n additions are done, c of them gave a carry
  clc
  MORE_8(R_CH)
  bcc h_2_1
  clc
  MORE_8(R_K)
  bcc h_3_2
  clc
  LOW_END_8
  HIGH_8(sec, sec, sec)
  jmp h_sum              ; too far for BRA
h_1_0:
  MORE_8(R_CH)
  bcc h_2_0
  clc
h_2_1:
  MORE_8(R_K)
  bcc h_3_1
  clc
h_3_2:
  LOW_END_8
  HIGH_8(sec, sec, clc)
  bra h_sum
h_3_0:
  LOW_END_8
  HIGH_8(clc, clc, clc)
  bra h_sum
h_2_0:
  MORE_8(R_K)
  bcc h_3_0
  clc
h_3_1:
  LOW_END_8
  HIGH_8(sec, clc, clc)
h_sum:                   ; E = D + T1. B has byte 2 of T1
  txa
  clc
  adc R_D
  sta R_E
  tya
  adc R_D+1
  sta R_E+1
  xba
  adc R_D+2
  sta R_E+2
  lda R_T1+3
  adc R_D+3
  sta R_E+3
  txa                    ; A = T1 + S0 + maj
  clc
  adc R_S0
  xba
  tya
  adc R_S0+1
  bcc h_a_0
  clc
  LAST_8(R_MAJ, R_A)
  lda R_T1+2
  adc R_S0+2
  xba
  lda R_T1+3
  adc R_S0+3
  sec
  LAST_8(R_MAJ+2, R_A+2)
  rep #0x20
  rts
h_a_0:
  LAST_8(R_MAJ, R_A)
  lda R_T1+2
  adc R_S0+2
  xba
  lda R_T1+3
  adc R_S0+3
  clc
  LAST_8(R_MAJ+2, R_A+2)
  rep #0x20
  rts

empty_8:
  sep #0x20
  rep #0x20
  rts

;; The low half of T1 ends in X, the high half in A.
.macro HIGH_16(c1, c2, c3)
  adc R_W
  sta R_T1
  tax
  lda R_H+2
  adc R_S1+2
  c1
  adc R_CH+2
  c2
  adc R_K+2
  c3
  adc R_W+2
  sta R_T1+2
.endm

add_16:
  clc
  clv
  XFE                    ; E8 = 0: A has 16 bits
  clc
  lda R_H
  adc R_S1
  bcc w_1_0
  clc
  adc R_CH
  bcc w_2_1
  clc
  adc R_K
  bcc w_3_2
  clc
  HIGH_16(sec, sec, sec)
  bra w_sum
w_1_0:
  adc R_CH
  bcc w_2_0
  clc
w_2_1:
  adc R_K
  bcc w_3_1
  clc
w_3_2:
  HIGH_16(sec, sec, clc)
  bra w_sum
w_3_0:
  HIGH_16(clc, clc, clc)
  bra w_sum
w_2_0:
  adc R_K
  bcc w_3_0
  clc
w_3_1:
  HIGH_16(sec, clc, clc)
w_sum:                   ; E = D + T1
  tay
  txa
  clc
  adc R_D
  sta R_E
  tya
  adc R_D+2
  sta R_E+2
  txa                    ; A = T1 + S0 + maj
  clc
  adc R_S0
  bcc w_a_0
  clc
  adc R_MAJ
  sta R_A
  tya
  adc R_S0+2
  sec
  adc R_MAJ+2
  sta R_A+2
  sec
  clv
  XFE
  rts
w_a_0:
  adc R_MAJ
  sta R_A
  tya
  adc R_S0+2
  clc
  adc R_MAJ+2
  sta R_A+2
  sec
  clv
  XFE
  rts

empty_16:
  clc
  clv
  XFE
  sec
  clv
  XFE
  rts

add_32:                  ; each sum stays in A
  lda R_H
  clc
  adc R_S1
  clc
  adc R_CH
  clc
  adc R_K
  clc
  adc R_W
  sta R_T1
  tay
  clc
  adc R_D
  sta R_E
  tya
  clc
  adc R_S0
  clc
  adc R_MAJ
  sta R_A
empty_32:
  rts

compare_lanes:
  ldx.l #round_words
  ldy.l #R_H
  jsr copy_32
  ldx.l #0
lane:
  jsr measure_start
lane_work:
  lda lanes_table,x
  and.l #0xffff
  sta JOB
  phx                    ; the jobs change X
  jsr time_job
  plx
  clc
  adc WORK
  sta WORK
  dec COUNT
  bne lane_work
  lda.l #CLOCK_TURN
  sta COUNT
lane_empty:
  lda lanes_table+2,x
  and.l #0xffff
  sta JOB
  jsr time_job
  clc
  adc EMPTY
  sta EMPTY
  dec COUNT
  bne lane_empty
  jsr measure_end
  bne lane
  lda EMPTY
  sec
  sbc WORK
  sta LANES,x
  inx
  inx
  inx
  inx
  cpx.l #12
  bne lane
  rts

;; Print the table. Its first line writes over the line "Type a line".
print_lanes:
  lda.l #1
  sta TABLE
  jsr compare_lanes
  PRINT(table_text)
  ldx.l #0
print_lane:
  phx
  txa
  lsr
  tax
  lda lanes_texts,x
  and.l #0xffff
  tax
  jsr print_text
  lda 1,s
  tax
  lda LANES,x
  ldx.l #4
  jsr print_number
  PRINT(clocks_text)
  ;; Speed x 100 = 100 x clocks of the first lane / clocks of this lane, rounded
  lda LANES              ; x 100
  asl
  asl
  sta NUM
  asl
  asl
  asl
  sta BCD
  asl
  clc
  adc BCD
  adc NUM
  sta NUM
  lda 1,s
  tax
  lda LANES,x
  jsr divide
  lda.l #2
  sta DOT
  tya
  ldx.l #3
  jsr print_number
  PRINT(times_text)
  plx
  inx
  inx
  inx
  inx
  cpx.l #12
  beq lanes_end
  jmp print_lane
lanes_end:
  jmp prompt

;; Y = NUM / A, rounded
divide:
  sta BCD
  lsr
  clc
  adc NUM
  ldy.l #-1
divide_step:
  iny
  sec
  sbc BCD
  bcs divide_step
  rts

;; ---- The line ----

;; A key. A has 8 bits, X and Y have 32.
key:
  ldx KEY
  sta KEY
  cmp.b #13
  beq key_enter
  cmp.b #10
  bne not_lf
  cpx.l #13              ; CR LF is one ENTER
  beq key_end
key_enter:
  rep #0x20
  jsr enter
  sep #0x20
key_end:
  rts
not_lf:
  cmp.b #8
  beq key_back
  cmp.b #127
  beq key_back
  bcs key_end
  cmp.b #32
  bcc key_end
add_letter:
  ldx POS
  cpx.l #TOP-MAXIMUM
  beq key_end            ; the line is full
  sta 0,x
  dex
  stx POS
  jsr putc
  ldx.l #1
  stx DIRTY
  rts

key_back:
  ldx POS
  cpx.l #TOP
  beq key_end
  inx
  stx POS
  ldy.l #1
  sty DIRTY
  ;; The screen has 78 letters in a line, and BACKSPACE does not go to the line above. At its start
  ;; write the line again.
  cpx.l #TOP-78+PROMPT_SIZE
  beq write_again
  cpx.l #TOP-156+PROMPT_SIZE
  beq write_again
  lda.b #8
  jsr putc
  lda.b #32
  jsr putc
  lda.b #8
  jmp putc
write_again:
  rep #0x20
  jsr prompt
  jsr write_line
  sep #0x20
  rts

;; Send the letters of the line. 32 bit A
write_line:
  ldx.l #TOP
write_letter:
  cpx POS
  beq write_end
  sep #0x20
  lda 0,x
  jsr putc
  rep #0x20
  dex
  bra write_letter
write_end:
  rts

;; ENTER: print the result. 32 bit A
enter:
  lda DIRTY
  ora FRESH
  beq have_hash
  jsr update
have_hash:
  PRINT(new_line)
  ldx.l #0
print_word:
  phx
  lda HASH,x
  jsr print_hex
  sep #0x20
  lda.b #32
  jsr putc
  rep #0x20
  plx
  inx
  inx
  inx
  inx
  cpx.l #32
  bne print_word
  PRINT(length_text)
  lda LENGTH
  ldx.l #1
  jsr print_number
  PRINT(blocks_text)
  lda BLOCKS
  ldx.l #1
  jsr print_number
  PRINT(block_text)
  lda CLOCKS
  ldx.l #1
  jsr print_number
  PRINT(time_text)
  lda CLOCKS             ; 270 clocks are 1/100 ms
  sta NUM
  lda.l #270
  jsr divide
  lda.l #2
  sta DOT
  tya
  ldx.l #1
  jsr print_number
  PRINT(ms_text)
  ldx.l #PRINTED
  jsr compare
  pha
  ldx.l #HASH
  ldy.l #PRINTED
  jsr copy_32
  pla
  ldx TABLE              ; 2: this is the first result
  cpx.l #2
  bne print_changed
  ldx.l #abc_hash
  jsr compare
  bne abc_wrong
  PRINT(abc_good_text)
  bra changed_end
abc_wrong:
  PRINT(abc_wrong_text)
  bra changed_end
print_changed:
  ldx.l #1
  jsr print_number
  PRINT(changed_text)
changed_end:
  stz TABLE
  lda POS
  cmp.l #TOP
  beq no_copy            ; S1 uses the last line that is not empty
  sta LAST
  ldx.l #LINE
  ldy.l #COPY
  lda.l #191
  .db 0x54
no_copy:
  lda.l #TOP
  sta POS
  lda.l #1
  sta FRESH
prompt:
  PRINT(prompt_text)
  rts

;; S1: the next letter in the last place. 32 bit A
next_letter:
  lda POS
  cmp.l #TOP
  bne change_open
  ldx.l #COPY            ; no line is open: do it with the last line, and print the result
  ldy.l #LINE
  lda.l #191
  .db 0x54
  lda LAST
  sta POS
  jsr change_letter
  jsr write_line
  jmp enter
change_open:
  jsr change_letter
  sep #0x20
  pha
  lda.b #8
  jsr putc
  pla
  jsr putc
  rep #0x20
  rts
change_letter:
  lda.l #1
  sta DIRTY
  ldx POS
  sep #0x20
  lda 1,x
  inc
  cmp.b #127
  bcc letter_good
  lda.b #32
letter_good:
  sta 1,x
  rep #0x20
  rts

;; ---- The two LCDs ----

;; The hash of the line as it is now, and both LCDs. 32 bit A
update:
  ldx.l #HASH
  ldy.l #BEFORE
  jsr copy_32
  jsr hash_line
  stz DIRTY
  stz FRESH
  ldx.l #BEFORE
  jsr compare
  sta CHANGED

  lda.l #1
  sta LCD
  sep #0x20
  stz SPI_CS_1
  rep #0x20
  PRINT(lcd_1)
  lda LENGTH
  ldx.l #3
  jsr print_number
  PRINT(lcd_2)
  lda BLOCKS
  ldx.l #1
  jsr print_number
  PRINT(lcd_3)
  lda CHANGED
  ldx.l #3
  jsr print_number
  ldx.l #lcd_4
  lda LENGTH
  cmp.l #MAXIMUM
  bne not_full
  ldx.l #lcd_full
not_full:
  jsr print_text
  stz LCD
  sep #0x20
  lda.b #1
  sta SPI_CS_1

  ;; The picture. Left: the hash, 16 x 16 bits. Right, top: the hash before. Below: the changes.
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
  stz LINE_Y
picture_line:
  ;; A 32 bit store writes the pixel to 0x8001 and the start bit to 0x8003.
  lda LINE_Y
  lsr
  lsr
  ldx.l #HASH
  jsr get_bits
  lda LINE_Y
  and.l #3
  cmp.l #3
  bne left_bits
  lda.l #COLOR_GAP       ; each 4th line is black
  sta ON
  sta OFF
left_bits:
  ldx.l #16
left_bit:
  asl BITS
  lda OFF
  bcc left_off
  lda ON
left_off:
  sta SPI_TX_0
  nop
  sta SPI_TX_0
  nop
  sta SPI_TX_0
  lda.l #COLOR_GAP
  sta SPI_TX_0
  dex
  bne left_bit
  lda LINE_Y
  cmp.l #32
  bcs picture_changes
  lsr
  ldx.l #BEFORE
  jsr get_bits
  bra right_bits
picture_changes:
  sbc.l #32
  lsr
  ldx.l #DIFF
  jsr get_bits
  lda.l #COLOR_NEW
  sta ON
  lda.l #COLOR_SAME
  sta OFF
right_bits:
  ldx.l #16
right_bit:
  asl BITS
  lda OFF
  bcc right_off
  lda ON
right_off:
  sta SPI_TX_0
  nop
  sta SPI_TX_0
  dex
  bne right_bit
  inc LINE_Y
  lda LINE_Y
  cmp.l #64
  beq picture_end
  jmp picture_line
picture_end:
  rts

;; The 16 bits of line A (0 to 15) of the 8 words at X, to the top half of BITS. Also the colors.
get_bits:
  stx NUM
  sta BITS
  lsr
  asl
  asl
  tax                    ; 4 x number of the word
  lda colors,x
  sta ON
  lda.l #COLOR_OFF
  sta OFF
  txa
  clc
  adc NUM
  tax
  lda BITS
  lsr
  lda 0,x
  bcc get_end
  dex                    ; the low half: a load that starts 2 bytes earlier moves it to the top
  dex
  lda 0,x
get_end:
  sta BITS
  rts

;; Send A (8 bits) as a command to the color LCD.
lcd_command:
  pha
wait_pixel:              ; the last pixel of the picture before
  lda SPI_CTL_0
  bne wait_pixel
  lda.b #1               ; D/C = 0
  sta PORT1
  pla
  sta SPI_TX_0
  lda.b #2
  sta SPI_CTL_0
wait_command:
  lda SPI_CTL_0
  bne wait_command
  rts

;; ---- Text ----

;; Send A (8 bits) to the serial port, or to the text LCD if LCD is 1. X and Y stay.
putc:
  pha
  lda LCD
  bne putc_lcd
putc_wait:
  lda UART_CTL
  and.b #1
  bne putc_wait
  pla
  sta UART_TX
  rts
putc_lcd:
  pla
  sta SPI_TX_1
  lda.b #2
  sta SPI_CTL_1
putc_busy:
  lda SPI_CTL_1
  bne putc_busy
  rts

;; Send the text at X until its 0. A keeps its size of 32 bits.
print_text:
  sep #0x20
print_next:
  lda 0,x
  beq print_end
  jsr putc
  inx
  bra print_next
print_end:
  rep #0x20
  rts

;; Send A as 8 hex digits.
print_hex:
  sta BCD
  ldx.l #8
hex_digit:
  sep #0x20
  lda BCD+3
  lsr
  lsr
  lsr
  lsr
  cmp.b #10
  bcc hex_small
  adc.b #0x26            ; carry is 1: + 0x27
hex_small:
  adc.b #0x30            ; carry is 0 in both cases
  jsr putc
  rep #0x20
  asl BCD
  asl BCD
  asl BCD
  asl BCD
  dex
  bne hex_digit
  rts

;; Send A as a decimal number with at least X places. DOT digits are after the point.
print_number:
  sta NUM
  stx WIDTH
  stz BCD
  ldx.l #32
  sed                    ; 8 decimal digits in one ADC
number_bit:
  asl NUM
  lda BCD
  adc BCD
  sta BCD
  dex
  bne number_bit
  cld
  ldx.l #8
  txy                    ; Y = 0 after the first digit
number_digit:
  sep #0x20
  cpx DOT
  bne no_dot
  cpx.l #0
  beq no_dot
  lda.b #0x2e            ; the point
  jsr putc
no_dot:
  lda BCD+3
  lsr
  lsr
  lsr
  lsr
  bne show_digit
  cpy.l #0
  beq show_digit
  dex
  cpx DOT                ; the digit before the point, and all after it, are always there
  beq show_zero
  bcc show_zero
  inx
  cpx WIDTH
  beq show_space
  bcs next_digit
show_space:
  lda.b #32
  jsr putc
  bra next_digit
show_zero:
  inx
  lda.b #0
show_digit:
  ora.b #0x30
  jsr putc
  ldy.l #0
next_digit:
  rep #0x20
  asl BCD
  asl BCD
  asl BCD
  asl BCD
  dex
  bne number_digit
  stz DOT
  rts

;; ---- Start and main loop ----

begin:                   ; 6502 emulation, A, X and Y have 8 bits
  sei
  clc
  xce
  sec
  clv
  XFE                    ; 65832 mode with E8 = 1
  rep #0x30              ; A, X and Y have 32 bits
  ldx.l #0x01ff
  txs
  stz 0x00               ; clear the RAM: MVN copies the 0 to the next byte, again and again
  lda.l #0xfb
  ldx.l #0
  ldy.l #4
  .db 0x54
  stz 0x0200
  lda.l #0x05fb
  ldx.l #0x0200
  ldy.l #0x0204
  .db 0x54
  cli

  sep #0x20
  stz SPI_DIV_0          ; the fastest SPI clock
  stz SPI_DIV_1
  lda.b #1
  sta SPI_CS_1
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
  cpx.l #lcd_window-lcd_setup
  bne send_setup
  stz SPI_CS_1
  ldx.l #1
  stx LCD
  rep #0x20
  PRINT(lcd_clear)
  stz LCD
  sep #0x20
  lda.b #1
  sta SPI_CS_1
  rep #0x20

  lda.l #TOP
  sta POS
  PRINT(intro_text)
  jsr measure_block      ; less than 0.4 seconds
  jsr hash_line          ; the empty line: the first picture shows it as the hash before
  lda.l #2
  sta TABLE
  jsr prompt
  sep #0x20
  ldx.l #abc_text
type_abc:
  lda 0,x
  beq abc_end
  phx
  jsr add_letter
  plx
  inx
  bra type_abc
abc_end:
  rep #0x20
  jsr enter

main:
  sep #0x20
main_loop:
  lda UART_CTL
  and.b #2
  beq no_key
  lda UART_RX
  jsr key
  bra main_loop
no_key:
  lda DIRTY
  beq no_change
  ldx.l #120             ; keys can come fast (paste). Then draw only after the last one
more_keys:
  lda UART_CTL
  and.b #2
  bne main_loop
  dex
  bne more_keys
  rep #0x20
  jsr update
main_updated:
  bra main
no_change:
  lda PRESS1             ; the handler adds 1 to 8 or 32 bits. The low byte is always right
  cmp SEEN1
  beq no_s1
  inc SEEN1
  rep #0x20
  jsr next_letter
  bra main
no_s1:
  lda PRESS2
  cmp SEEN2
  beq main_loop
  rep #0x20
  ldx POS                ; S2 waits until the line is complete
  cpx.l #TOP
  bne main
  sep #0x20
  sta SEEN2
  rep #0x20
  lda TABLE              ; the table is there already
  bne main
  jsr print_lanes
  bra main

;; The handlers change no register. INC has the size of A of the program, and all sizes are right.
;; D can have each value, so the address must have 16 bits.
irq_handler:
  inc.w PRESS1
  rti
nmi_handler:
  inc.w PRESS2
none:
  rti

.org 0xff00              ; for check.py
  .dw one_block, one_block_end, main_loop, main_updated, compare_lanes, print_lane
  .dw add_8, empty_8, add_16, empty_16, add_32, empty_32

.org 0xffd4              ; 65832
  .dw none, none, none, nmi_handler, none, irq_handler
.org 0xffe4              ; 65816
  .dw none, none, none, nmi_handler, none, irq_handler
.org 0xfff4              ; 6502 emulation
  .dw none, none, none, nmi_handler, begin, irq_handler
