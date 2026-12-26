;; Divide an unsigned 32 bit number by a fixed number with the multiplier of the FPGA (the define
;; MULTIPLIER): multiply by 2**k / d, then shift. tools/divide_constant.py gives the line to write
;; for a divisor, and says why the result is right for each number.
;;
;; A, X and Y must have 32 bits. The macros change MUL_A and MUL_B. An interrupt handler that uses
;; them must save these two (see README.md).

MUL_A      equ 0x8020
MUL_B      equ 0x8024
MUL_P      equ 0x8028

;; A = A / d, for a constant of 32 bits.
.macro divide_short(magic, shift)
  sta MUL_A
  lda.l #magic
  sta MUL_B
  lda MUL_P+4            ; bits 32 to 63 of the product
.if shift > 0
.repeat shift
  lsr
.endr
.endif
.endm

;; A = A / d, for a constant of 33 bits (bit 32 is not in magic). temp: 4 bytes of RAM. The number
;; is added to the high half, and ror takes the carry of this sum back in. This ror is one shift,
;; so the shift here is 1 less than for divide_short.
.macro divide_long(magic, shift, temp)
  sta temp
  sta MUL_A
  lda.l #magic
  sta MUL_B
  lda MUL_P+4
  clc
  adc temp
  ror
.if shift > 0
.repeat shift
  lsr
.endr
.endif
.endm

;; A = number - A * d, the remainder when A is the quotient. number: the 4 bytes of RAM that hold
;; the number that was divided.
.macro remainder(number, d)
  sta MUL_A
  lda.l #d
  sta MUL_B
  lda number
  sec
  sbc MUL_P
.endm
