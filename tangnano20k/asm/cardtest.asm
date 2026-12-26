;; Reads a real SD card, for the cardtest build (the system design with this program).
;; It writes nothing to the card. tools/card_board.py compares its lines with a copy of the
;; card on the PC. Each pass prints:
;;   jumps XXXXXXXX             sum of the first bytes of all sectors. The next read comes while
;;                              the sector before it still loads
;;   sector AAAAAAAA XXXXXXXX   address and checksum of all 512 bytes, SECTORS lines
;;   loads XX                   sectors loaded in this pass, modulo 256
;;   end NN!                    number of the pass

.65832

UART_TX   equ 0x800b
UART_CTL  equ 0x800d
LOADS     equ 0x8013
LED_BLUE  equ 0x8016

SECTORS   equ 64
FIRST     equ 0x00c000    ; the first sector, then one each STEP bytes from START on
START     equ 0x010000
STEP      equ 0x03fc00

SUM    equ 0x10
HEXT   equ 0x18
COUNT  equ 0x1c
PAGE   equ 0x20           ; address of the sector
PASS   equ 0x24
BEFORE equ 0x25

.org 0x4000
start:
  clc
  xce
  sec
  clv
  .db 0x42, 0xfb         ; xfe: 65832, 32 bit A
  sep #0x20
  rep #0x10              ; A 8 bits, X and Y 32 bits
  lda.b #0x10
  sta LED_BLUE
  lda.b #0
  sta PASS
pass:
  ldx.l #s_start - strings
  jsr puts
  jsr newline
  lda LOADS
  sta BEFORE

  ;; Jumps from sector to sector.
  rep #0x20
  lda.l #0
  sta SUM
  sep #0x20
  jsr first_sector
jump:
  ldx PAGE
  ldy.l #1
  jsr add_bytes
  jsr next_sector
  bne jump
  ldx.l #s_jumps - strings
  jsr puts
  ldx SUM
  jsr hexline

  ;; All bytes.
  jsr first_sector
sector:
  rep #0x20
  lda.l #0
  sta SUM
  sep #0x20
  ldx PAGE
  ldy.l #512
  jsr add_bytes
  ldx.l #s_sector - strings
  jsr puts
  ldx PAGE
  jsr hex32
  lda.b #' '
  jsr putc
  ldx SUM
  jsr hexline
  jsr next_sector
  bne sector

  ldx.l #s_loads - strings
  jsr puts
  lda LOADS
  sec
  sbc BEFORE
  jsr hex8
  jsr newline
  ldx.l #s_end - strings
  jsr puts
  lda PASS
  jsr hex8
  lda.b #'!'
  jsr putc
  jsr newline
  inc PASS
  jmp pass

first_sector:
  ldx.l #FIRST
  stx PAGE
  lda.b #SECTORS
  sta COUNT
  rts

;; Z = 1 after the last one.
next_sector:
  rep #0x20
  lda PAGE
  cmp.l #FIRST
  bne not_first
  lda.l #START - STEP
not_first:
  clc
  adc.l #STEP
  sta PAGE
  lda.l #0
  sep #0x20
  dec COUNT
  rts

;; Y bytes from X on: SUM = SUM rotated left by 1, + byte.
add_bytes:
  .db 0xbf, 0, 0, 0      ; lda long,x: the assembler makes dp,x, which stays in bank 0
  sta HEXT
  lda.b #0
  sta HEXT + 1
  sta HEXT + 2
  sta HEXT + 3
  rep #0x20
  lda SUM
  asl
  bcc no_carry
  inc
no_carry:
  clc
  adc HEXT
  sta SUM
  lda.l #0
  sep #0x20
  inx
  dey
  bne add_bytes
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
  and.b #1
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
s_start:   .asciiz "cardtest"
s_jumps:   .asciiz "jumps "
s_sector:  .asciiz "sector "
s_loads:   .asciiz "loads "
s_end:     .asciiz "end "
