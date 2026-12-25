;; Demo for the monitor design. It shows all CPU modes in an endless loop, with a few
;; instructions for each thing to see. One pass has about 120 instructions: about 24
;; seconds at 5 instructions each second.
;;
;; The memory window of the screen starts at D, here 0x0200:
;;   0x0200  IRQ, 0x0204 NMI, 0x0208 BRK, 0x020C COP: how many since the FPGA was loaded
;;   0x0210  results of the math
;;   0x0220  target of the block moves
;;   0x0230  passes of the loop
;;
;; The serial port gets one character for each pass, 115200 baud.

.65832

PORT1     equ 0x800a
UART_TX   equ 0x800b
UART_CTL  equ 0x800d
LED_RED   equ 0x8014
LED_GREEN equ 0x8015
LED_BLUE  equ 0x8016

;; Direct page addresses, D = 0x0200.
RESULT equ 0x10
PASS   equ 0x30

.org 0x4000
start:                   ; after reset: 6502 emulation, A, X and Y have 8 bits
  bra begin

;; These are before their use. If not, naken_asm counts lda.l with a label 1 byte short.
text:
  .db "W65C832 "
colors:                  ; red, green, blue, and the start of the next color
  .db 0x10, 0x00, 0x00, 0x10, 0x00, 0x00

begin:
  ldx.b #0xff
  txs
  pea 0x0200
  pld
  cli

main:
  ;; ---- 6502 emulation: count, overflow, carry, decimal ----
  ldx.b #3
  ldy.b #0xfe
count:
  iny                    ; FF, 00 (Z = 1), 01
  dex
  bne count
  lda.b #0x7f
  clc
  adc.b #0x01            ; 80: N = 1, V = 1
  sta RESULT
  adc.b #0x80            ; 00: C = 1, V = 1, Z = 1
  sed
  lda.b #0x19
  clc
  adc.b #0x28            ; decimal 47
  sta RESULT + 1
  cld

  ;; ---- 65816: 16 bit registers, stack, D and DBR, block move ----
  clc
  xce                    ; E8 = 0
  rep #0x30              ; M = 0, X = 0
  lda.w #0x1234
  pha
  lda.w #0x0000
  pla
  xba                    ; 3412
  sta RESULT + 4
  pea 0x0102             ; DBR = 2, then 1
  plb
  plb
  pea 0x4000             ; the memory window shows the program
  pld
  pea 0x0200             ; and the RAM again
  pld
  lda.w #3               ; 4 bytes
  ldx.w #text
  ldy.w #0x0220
  .db 0x54, 0x00, 0x00   ; mvn: DBR = 0

  ;; ---- 65832 with E8 = 1: 32 bit A, X and Y ----
  sec
  clv
  .db 0x42, 0xfb         ; xfe: E8 = 1, E16 = 0
  rep #0x30
  lda.l #0x0000ffff
  inc                    ; 00010000: a carry from bit 15 to bit 16
  sta RESULT + 8
  asl RESULT + 8         ; 00020000
  ldx.l #0x12345678
  phx
  ply
  sep #0x10              ; X and Y have 8 bits: the upper digits are 0
  rep #0x10
  lda.l #3
  ldx.l #text + 4
  ldy.l #0x0224
  .db 0x54               ; mvn, 1 byte

  ;; ---- 65832 with E8 = 0: 16 bit A, 32 bit X and Y ----
  clc
  xce                    ; E8 = 0
  lda.w #0x8001
  asl                    ; 0002, C = 1
  txa
  dex
  jsr sub_near
  jsl sub_far
  .db 0x00, 0x00         ; brk
  .db 0x02, 0x00         ; cop

  ;; ---- An IRQ waits in this part: I = 1 ----
  sei
  ldx.l #4
masked:
  dex
  bne masked
  cli
  nop

  ;; ---- LEDs and serial port ----
  sep #0x30              ; 8 bit A, X and Y: tax must not move the upper digits of A
  inc PASS
  lda PASS
  sta PORT1              ; LEDs 1 to 4
  and.b #0x03
  tax
  lda.l colors, x
  sta LED_RED
  lda.l colors + 1, x
  sta LED_GREEN
  lda.l colors + 2, x
  sta LED_BLUE
  lda PASS
  and.b #0x07
  ora.b #0x30            ; "0" to "7"
  jsr putc

  ;; ---- Back to 6502 emulation ----
  sep #0x41              ; V = 1, C = 1
  .db 0x42, 0xfb         ; xfe: E8 = 1, E16 = 1
  jmp main

sub_near:
  inx
  rts

sub_far:
  iny
  rtl

putc:                    ; 8 bit A
  pha
putc_wait:
  lda UART_CTL
  and.b #0x01            ; busy
  bne putc_wait
  pla
  sta UART_TX
  rts

;; The handlers can run in any mode. D can have any value, and DBR too.
irq_handler:
  phb
  phk
  plb
  inc 0x0200
  plb
  rti
nmi_handler:
  phb
  phk
  plb
  inc 0x0204
  plb
  rti
brk_handler:
  inc 0x0208
  rti
cop_handler:
  inc 0x020c
  rti
emulation_handler:       ; IRQ and BRK have one vector in 6502 emulation
  phb
  phk
  plb
  inc 0x0200
  plb
  rti

.org 0xffd4              ; 65832
  .dw cop_handler, brk_handler, 0, nmi_handler, 0, irq_handler
.org 0xffe4              ; 65816
  .dw cop_handler, brk_handler, 0, nmi_handler, 0, irq_handler
.org 0xfff4              ; 6502 emulation
  .dw cop_handler, 0, 0, nmi_handler, 0, irq_handler
