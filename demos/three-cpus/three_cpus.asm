;; Three CPUs, one chip. A small task switcher for the design "monitor" of the Tang Nano 20K.
;;
;; Task 0 runs as a 6502 (emulation mode), task 1 as a 65816, task 2 as a 65832. Each one adds the
;; same 32 bit Fibonacci numbers with the width of its own registers: 4, 2 or 1 ADC. One kernel
;; serves all three. COP calls it, and S1 (IRQ) stops a task in the middle of its work.
;;
;; The point: 42 FB (XFE) puts the old E8 into C and the old E16 into V. So the kernel can save
;; the mode of a task with PHP, as it saves the registers, and PLP with XFE brings it back.
;;
;; RAM   0x0000  direct page of the 6502 task (its zero page), its stack is below 0x0200
;;       0x0200  direct page of the kernel, 0x0280 the 80 characters of the text LCD
;;       0x0300  direct page of the 65816 task, its stack is below 0x0400
;;       0x0400  direct page of the 65832 task, its stack is below 0x0500
;; The kernel works on the stack of the task that called it.

.65832

SPI_TX_0  equ 0x8001
SPI_CTL_0 equ 0x8003
SPI_IO    equ 0x800a
UART_TX   equ 0x800b
UART_CTL  equ 0x800d
SPI_TX_1  equ 0x800e
SPI_CTL_1 equ 0x8010
SPI_CS_1  equ 0x8011
LED_RED   equ 0x8014
SPI_START equ 2
LCD_RES   equ 1
LCD_DC    equ 2
LCD_CS    equ 4

LAST      equ 47         ; F(47) is the last Fibonacci number with 32 bits
;; The time between two numbers, about 44 ms at 27 MHz in each mode. check.py makes it shorter.
WAIT_6502_Z  equ 2       ; 6502: 3 loops with 8 bits
WAIT_6502_Y  equ 252
WAIT_6502_X  equ 0       ; 0 = 256 times
WAIT_65816_Y equ 2       ; 65816: 2 loops with 16 bits
WAIT_65816_X equ 64464
WAIT_65832_X equ 130000  ; 65832: 1 loop with 32 bits
PAUSE        equ 50      ; so many waits before the next round

;; Calls of the kernel: the byte after COP.
NEW       equ 0          ; a new run starts. The first one of a round clears the screen
SHOW      equ 1          ; show my number and go on
NEXT      equ 2          ; the next task, please
DONE      equ 3          ; my run is complete

;; Direct page of each task. The three tasks use the same places.
OLD       equ 0x10       ; F(n - 1), 32 bits
NUMBER    equ 0x14       ; F(n), 32 bits
N         equ 0x18
LOOPS     equ 0x1c

;; Direct page of the kernel. The first ones have a value for each task: X = 0, 4 or 8.
KERNEL    equ 0x0200
K_SP      equ 0x00       ; S of the task that waits
K_DONE    equ 0x0c       ; 1 = it has all numbers of this round
K_NUMBER  equ 0x18       ; the last number that it showed, and its n
K_N       equ 0x24
K_NOW     equ 0x30       ; the task that runs: 0, 4 or 8
K_OPEN    equ 0x34       ; 1 = a round is on the screen
K_ERRORS  equ 0x38       ; wrong registers that the kernel found
K_PRESSED equ 0x3c       ; how many times S1 came, decimal
K_LINES   equ 0x40       ; lines about S1 in this round
VALUE     equ 0x44       ; for digits
DEC_LOW   equ 0x48
DEC_HIGH  equ 0x4c
LEFT      equ 0x54       ; a rectangle on the color LCD, in this order for its commands
RIGHT     equ 0x55
TOP       equ 0x56
BOTTOM    equ 0x57
COLOR     equ 0x58
COUNT     equ 0x5c
BITS      equ 0x60
TWICE     equ 0x64
HEX       equ 0x68       ; 8 digits and a 0
SCREEN    equ 0x0280     ; the text LCD, 4 x 20 characters

.macro XFE
  .db 0x42, 0xfb
.endm

.macro KERNEL_CALL(what)
  .db 0x02, what         ; cop
.endm

;; One part of the 32 bit addition: NUMBER = NUMBER + OLD, OLD = NUMBER from before. These five
;; instructions have the same opcodes in all three tasks. Only the width of the registers is not
;; the same: 8, 16 or 32 bits. So the 6502 needs them 4 times, the 65816 2 times, the 65832 once.
.macro ADD(place)
  ldy NUMBER + place
  lda OLD + place
  adc NUMBER + place
  sta NUMBER + place
  sty OLD + place
.endm

.org 0x4000
  jmp start

;; ---- Tables. They are before their use, see docs/naken-asm.md ----

;; What the kernel pulls when a task starts. The values of A, X, Y, D and DBR are patterns.
;; The byte "mode" is P after XFE: C is E8 and V is E16.
frame_6502:
  .db 0x65                                       ; DBR
  .dw 0x0000                                     ; D
  .dc32 0x000000a7, 0x0000005c, 0x65023c96       ; Y, X, A
  .db 0x75                                       ; mode: E16 = 1, E8 = 1, M = 1, X = 1
  .db 0x30                                       ; P, I = 0
  .dw task_6502                                  ; PC. The 6502 has no program bank
frame_65816:
  .db 0x81
  .dw 0x0300
  .dc32 0x00008165, 0x00005a3c, 0x6581c3a5
  .db 0x44                                       ; mode: E16 = 1, E8 = 0, M = 0, X = 0
  .db 0x00
  .dw task_65816
  .db 0x00                                       ; program bank
frame_65832:
  .db 0x83
  .dw 0x0400
  .dc32 0x65832bad, 0x83265cab, 0xc3965aa5
  .db 0x05                                       ; mode: E16 = 0, E8 = 1, M = 0, X = 0
  .db 0x00
  .dw task_65832
  .db 0x00
SIZE_6502  equ 19
SIZE_65816 equ 20

;; What must be on the stack at each entry of the kernel: DBR and D, then the upper half of A
;; (the 65832 task uses it) and the mode.
guard_1:
  .dc32 0x00000065, 0x00030081, 0x00040083
guard_2:
  .dc32 0x00716502, 0x00406581, 0x00010000
guard_2_mask:
  .dc32 0x0071ffff, 0x0071ffff, 0x00710000

task_page:
  .dc32 0x0000, 0x0300, 0x0400
services:
  .dw call_new, call_show, call_next, call_done

;; The three names, 7 lines of 30 dots. One line is one 32 bit word: ASL gives the next dot.
name_6502:
  .dc32 0x33e71c00, 0x4208a200, 0x83c98200, 0xf02a8400, 0x882c8800, 0x8a289000, 0x71c73e00
name_65816:
  .dc32 0x33e70830, 0x42089840, 0x83c88880, 0xf02708f0, 0x88288888, 0x8a288888, 0x71c71c70
name_65832:
  .dc32 0x33e73e70, 0x42088488, 0x83c88808, 0xf0270410, 0x88288220, 0x8a28a240, 0x71c71cf8
names:
  .dc32 name_6502, name_65816, name_65832

;; Lines and colors (RRRGGGBB) of the color LCD, for each task.
name_top:
  .dc32 2, 23, 44
bar_top:
  .dc32 18, 39, 60
bright:
  .dc32 0xf0, 0x1c, 0x1f                         ; orange, green, cyan
dim:
  .dc32 0x44, 0x08, 0x09
blocks:                                          ; one block for 8 bits of A
  .dc32 1, 2, 4
led_colors:                                      ; red, green, blue, 0
  .db 0x10, 0x04, 0x00, 0, 0x00, 0x10, 0x00, 0, 0x00, 0x08, 0x10, 0

;; The start of the color LCD. Remap 0x32: one byte for each dot.
lcd_commands:
  .db 0xae, 0xa0, 0x32, 0xa1, 0x00, 0xa2, 0x00, 0xa4, 0xa8, 0x3f, 0xad, 0x8e, 0xb0, 0x0b
  .db 0xb1, 0x31, 0xb3, 0xf0, 0x8a, 0x64, 0x8b, 0x78, 0x8c, 0x64, 0xbb, 0x3a, 0xbe, 0x3e
  .db 0x87, 0x06, 0x81, 0x91, 0x82, 0x50, 0x83, 0x7d, 0xaf
lcd_commands_end:

;; The text LCD. The numbers go to the places below.
screen_text:
  .db " CPU  ADC   S1: 0000"
  .db " 6502  4            "
  .db " 65816 2            "
  .db " 65832 1            "
marker_place:
  .dc32 SCREEN + 20, SCREEN + 40, SCREEN + 60
number_place:
  .dc32 SCREEN + 30, SCREEN + 50, SCREEN + 70
PRESSED_PLACE equ SCREEN + 16

;; The text of page 2, 78 characters in a line at most.
line_title:
  .db 12, "One chip, three CPUs: the W65C832 is a 6502, a 65816 and a 65832.", 13, 10
  .db "One kernel serves all three. S1 stops a task, the next one goes on.", 13, 10, 0
line_6502:
  .db "6502   E16=1 E8=1  A =  8 bits  4 x ADC  F(47) = ", 0
line_65816:
  .db "65816  E16=1 E8=0  A = 16 bits  2 x ADC  F(47) = ", 0
line_65832:
  .db "65832  E16=0 E8=1  A = 32 bits  1 x ADC  F(47) = ", 0
lines_done:
  .dc32 line_6502, line_65816, line_65832
line_hex:
  .db " = 0x", 0
line_end:
  .db 13, 10, 0
line_equal:
  .db "3 CPUs, the same number. S1 came ", 0
line_equal_end:
  .db " times, and nothing is lost.", 13, 10, 0
line_bad:
  .db "ERROR: a number or a register is not right.", 13, 10, 0
irq_6502:
  .db "S1: IRQ in 6502 mode. ", 0
irq_65816:
  .db "S1: IRQ in 65816 mode. ", 0
irq_65832:
  .db "S1: IRQ in 65832 mode. ", 0
lines_irq:
  .dc32 irq_6502, irq_65816, irq_65832
line_waits:
  .db "This task waits, the next CPU goes on.", 13, 10, 0
line_alone:
  .db "The other two are done, so this task goes on.", 13, 10, 0

;; ---- Task 0: a 6502. Only instructions of the 6502, and COP ----
task_6502:
  lda.b #PAUSE           ; time to read the result of the last round
  sta N
pause:
  jsr wait_6502
  dec N
  bne pause
  KERNEL_CALL(NEW)
  ldx.b #3
  lda.b #0
clear_6502:
  sta OLD,x              ; F(0) = 0
  sta NUMBER,x
  dex
  bpl clear_6502
  inc NUMBER             ; F(1) = 1
  lda.b #1
  sta N
step_6502:
  KERNEL_CALL(SHOW)
  jsr wait_6502
  lda N
  cmp.b #LAST
  beq done_6502
  and.b #7
  bne add_6502
  KERNEL_CALL(NEXT)      ; after each 8th number the next task
add_6502:
  clc
  ADD(0)
  ADD(1)
  ADD(2)
  ADD(3)
  inc N
  jmp step_6502
done_6502:
  KERNEL_CALL(DONE)
  jmp task_6502

wait_6502:
  lda.b #WAIT_6502_Z
  sta LOOPS
  ldy.b #WAIT_6502_Y
  ldx.b #WAIT_6502_X
loop_6502:
  dex
  bne loop_6502
  dey
  bne loop_6502
  dec LOOPS
  bne loop_6502
  rts

;; ---- Task 1: a 65816 with 16 bit registers ----
task_65816:
  KERNEL_CALL(NEW)
  stz OLD
  stz OLD + 2
  stz NUMBER + 2
  lda.w #1
  sta NUMBER
  sta N
step_65816:
  KERNEL_CALL(SHOW)
  jsr wait_65816
  lda N
  cmp.w #LAST
  beq done_65816
  and.w #7
  bne add_65816
  KERNEL_CALL(NEXT)
add_65816:
  clc
  ADD(0)
  ADD(2)
  inc N
  bra step_65816
done_65816:
  KERNEL_CALL(DONE)
  bra task_65816

wait_65816:
  ldy.w #WAIT_65816_Y
  ldx.w #WAIT_65816_X
loop_65816:
  dex
  bne loop_65816
  dey
  bne loop_65816
  rts

;; ---- Task 2: a 65832 with 32 bit registers ----
task_65832:
  KERNEL_CALL(NEW)
  stz OLD
  lda.l #1
  sta NUMBER
  sta N
step_65832:
  KERNEL_CALL(SHOW)
  jsr wait_65832
  lda N
  cmp.l #LAST
  beq done_65832
  and.l #7
  bne add_65832
  KERNEL_CALL(NEXT)
add_65832:
  clc
  ADD(0)
  inc N
  bra step_65832
done_65832:
  KERNEL_CALL(DONE)
  bra task_65832

wait_65832:
  ldx.l #WAIT_65832_X
loop_65832:
  dex
  bne loop_65832
  rts
tasks_end:

;; ---- The kernel ----
;; All three modes come here: COP and IRQ have a vector for each mode, but one handler.
;;
;; In the first line the mode of the task is only in E16 and E8, and no push saves them. XFE
;; changes them with V and C, so PHP can save them. C and V of the task are safe: the interrupt
;; pushed P. A, X and Y do not change, and the upper half of X and Y is 0 if the task had
;; a shorter X and Y.
.macro SAVE_MODE
  sec
  clv
  XFE                    ; now 65832 mode, C = old E8, V = old E16
  php                    ; the mode, with M and X
  rep #0x30
  pha                    ; all 32 bits
.endm

irq_entry:
  SAVE_MODE
  lda.l #1
  bra save
cop_entry:
  SAVE_MODE
  lda.l #0
save:
  phx
  phy
  phd
  phb
  tay                    ; 1 = IRQ, 0 = COP
  phk                    ; now the registers of the kernel
  plb
  lda.l #KERNEL
  tcd
  ldx K_NOW
  tsc
  sta K_SP,x

  ;; Are the registers of this task what they must be? On the stack from S + 1: DBR, D (2),
  ;; Y (4), X (4), A (4), mode, P, PC (2).
  lda 1,s
  and.l #0x00ffffff
  cmp guard_1,x          ; DBR and D
  bne guard_bad
  lda 14,s
  and guard_2_mask,x
  cmp guard_2,x          ; the upper half of A, and the mode
  beq guard_good
guard_bad:
  inc K_ERRORS
guard_good:
  tya
  bne pressed

  lda 18,s               ; COP: PC is after its second byte
  and.l #0x0000ffff
  dec
  tax
  lda.w 0,x
  and.l #3
  asl
  tax
  jmp (services,x)

;; S1: count it, say it, and give the CPU to the next task. In the pause between two rounds only
;; count it: the results stay on the screen, and the 6502 task goes on with the pause.
pressed:
  sed
  clc
  lda K_PRESSED
  adc.l #1
  sta K_PRESSED
  cld
  jsr show_pressed
  lda K_OPEN
  beq same_task
  lda K_LINES
  cmp.l #3               ; more lines do not fit on page 2
  bcs call_next
  inc K_LINES
  ldx K_NOW
  lda lines_irq,x
  tax
  jsr puts
  jsr find_next
  cpx K_NOW
  beq alone
  ldx.l #line_waits
  bra say_who
alone:
  ldx.l #line_alone
say_who:
  jsr puts

call_next:
  jsr find_next
switch_to:               ; X = the task
  lda K_NOW
  stx K_NOW
  cmp K_NOW
  beq same_task
  jsr draw_name          ; the task that ran: dark
  lda K_NOW
  jsr draw_name          ; the task that runs now: bright
  jsr show_led
  jsr show_marker
same_task:
  jsr send_screen

;; Back to the task K_NOW, in its mode. RTI does not know the mode: it must run in the mode of
;; the interrupt. PLP brings C and V, and XFE makes the mode of them.
leave:
  ldx K_NOW
  lda K_SP,x
  tcs
  plb
  pld
  ply
  plx
  pla
  plp
  XFE
  rti

;; X = the next task that is not at the end of its run. It is K_NOW if the other two are done.
find_next:
  ldx K_NOW
find:
  inx
  inx
  inx
  inx
  cpx.l #12
  bne in_table
  ldx.l #0
in_table:
  lda K_DONE,x
  bne find
  rts

;; A task starts a new run. The first one of a round clears the screen.
call_new:
  lda K_OPEN
  bne leave
  inc K_OPEN
  stz K_LINES
  ldx.l #line_title
  jsr puts
  jsr clear_screen
  jsr clear_bars
  jsr send_screen
  bra leave

call_show:
  ldx K_NOW
  ldy task_page,x        ; D of the task
  lda.w NUMBER,y
  sta K_NUMBER,x
  lda.w N,y
  sta K_N,x
  jsr show_number
  jsr draw_bar
  jsr send_screen
  bra leave

call_done:
  ldx K_NOW
  lda.l #1
  sta K_DONE,x
  lda lines_done,x
  tax
  jsr puts
  ldx K_NOW
  lda number_place,x
  tax
  ldy.l #10
  jsr put_part
  ldx.l #line_hex
  jsr puts
  ldx K_NOW
  lda K_NUMBER,x
  sta VALUE
  ldx.l #KERNEL + HEX
  ldy.l #8
  jsr digits
  stz HEX + 8
  ldx.l #KERNEL + HEX
  jsr puts
  ldx.l #line_end
  jsr puts
  lda K_DONE
  and K_DONE + 4
  and K_DONE + 8
  bne round_end
  jmp call_next

round_end:
  lda K_NUMBER
  cmp K_NUMBER + 4
  bne round_bad
  cmp K_NUMBER + 8
  bne round_bad
  lda K_ERRORS
  bne round_bad
  ldx.l #line_equal
  jsr puts
  ldx.l #PRESSED_PLACE
  ldy.l #4
  jsr put_part
  ldx.l #line_equal_end
  bra round_line
round_bad:
  ldx.l #line_bad
round_line:
  jsr puts
  stz K_DONE
  stz K_DONE + 4
  stz K_DONE + 8
  stz K_OPEN
  ldx.l #0
  jmp switch_to

;; ---- Numbers ----

;; Y digits of VALUE, the top one first, to the address X.
digits:
  lda.l #0
  asl VALUE
  rol
  asl VALUE
  rol
  asl VALUE
  rol
  asl VALUE
  rol
  cmp.l #10
  bcc digit
  adc.l #6               ; C = 1: "A" is 7 after "9" + 1
digit:
  adc.l #0x30
  sep #0x20
  sta.w 0,x
  rep #0x20
  inx
  dey
  bne digits
  rts

;; The number of the task K_NOW in decimal, on the text LCD. A 32 bit ADC in decimal mode adds
;; 8 digits, so the sum with each bit is short.
show_number:
  ldx K_NOW
  lda K_NUMBER,x
  sta VALUE
  stz DEC_LOW
  stz DEC_HIGH
  ldy.l #32
  sed
decimal:
  asl VALUE              ; the next bit goes to C
  lda DEC_LOW
  adc DEC_LOW
  sta DEC_LOW
  lda DEC_HIGH
  adc DEC_HIGH
  sta DEC_HIGH
  dey
  bne decimal
  cld
  lda number_place,x
  tax
  phx
  stz VALUE              ; 2 digits of DEC_HIGH, 8 of DEC_LOW
  sep #0x20
  lda DEC_HIGH
  sta VALUE + 3
  rep #0x20
  ldy.l #2
  jsr digits
  lda DEC_LOW
  sta VALUE
  ldy.l #8
  jsr digits
  plx
  sep #0x20
  ldy.l #9
blank:                   ; no zeros on the left
  lda.w 0,x
  cmp.b #0x30
  bne blank_end
  lda.b #0x20
  sta.w 0,x
  inx
  dey
  bne blank
blank_end:
  rep #0x20
  rts

show_pressed:
  lda K_PRESSED
  sta VALUE + 2          ; the 4 low digits to the top of VALUE
  lda VALUE
  and.l #0xffff0000
  sta VALUE
  ldx.l #PRESSED_PLACE
  ldy.l #4
  jmp digits

;; ---- Text ----

puts:                    ; X = text with a 0 at its end
  sep #0x20
puts_next:
  lda.w 0,x
  beq puts_end
  jsr putc
  inx
  bra puts_next
puts_end:
  rep #0x20
  rts

put_part:                ; Y characters from X
  sep #0x20
put_part_next:
  lda.w 0,x
  jsr putc
  inx
  dey
  bne put_part_next
  rep #0x20
  rts

putc:                    ; 8 bit A
  pha
putc_wait:
  lda UART_CTL
  lsr
  bcs putc_wait
  pla
  sta UART_TX
  rts

;; The text LCD has no cursor commands. After 80 characters it is at its start again. So the
;; kernel sends all 80, and the picture never blinks.
send_screen:
  sep #0x20
  stz SPI_CS_1
  ldx.l #0
send_next:
  lda.w SCREEN,x
  jsr spi1
  inx
  cpx.l #80
  bne send_next
  lda.b #1
  sta SPI_CS_1
  rep #0x20
  rts

spi1:                    ; 8 bit A
  sta SPI_TX_1
  lda.b #SPI_START
  sta SPI_CTL_1
spi1_wait:
  lda SPI_CTL_1
  lsr
  bcs spi1_wait
  rts

clear_screen:            ; the empty text, the count of S1 and the marker
  lda.l #79
  ldx.l #screen_text
  ldy.l #SCREEN
  .db 0x54               ; mvn with 32 bit X and Y: 1 byte
  jsr show_pressed
show_marker:
  ldx.l #8
  sep #0x20
marker_next:
  ldy marker_place,x
  lda.b #0x20
  cpx K_NOW
  bne marker_put
  lda.b #0x3e
marker_put:
  sta.w 0,y
  dex
  dex
  dex
  dex
  bpl marker_next
  rep #0x20
  rts

;; ---- Colors ----

show_led:
  ldx K_NOW
  sep #0x20
  lda led_colors,x
  sta LED_RED
  lda led_colors + 1,x
  sta LED_RED + 1
  lda led_colors + 2,x
  sta LED_RED + 2
  rep #0x20
  rts

spi0:                    ; 8 bit A
  sta SPI_TX_0
spi0_again:              ; the same byte one more time
  lda.b #SPI_START
  sta SPI_CTL_0
spi0_wait:
  lda SPI_CTL_0
  lsr
  bcs spi0_wait
  rts

window:                  ; the next dots go to this rectangle. 8 bit A
  lda.b #LCD_RES
  sta SPI_IO
  lda.b #0x15
  jsr spi0
  lda LEFT
  jsr spi0
  lda RIGHT
  jsr spi0
  lda.b #0x75
  jsr spi0
  lda TOP
  jsr spi0
  lda BOTTOM
  jsr spi0
  lda.b #LCD_RES | LCD_DC
  sta SPI_IO
  rts

fill:                    ; the rectangle in one color. 8 bit A
  jsr window
  lda BOTTOM
  sec
  sbc TOP
  inc
  sta COUNT
fill_line:
  lda RIGHT
  sec
  sbc LEFT
  inc
  sta COUNT + 1
fill_dot:
  lda COLOR
  jsr spi0
  dec COUNT + 1
  bne fill_dot
  dec COUNT
  bne fill_line
  rts

;; Name and blocks of the task A: bright if it is the task that runs.
draw_name:
  tax
  lda dim,x
  cpx K_NOW
  bne draw_dim
  lda bright,x
draw_dim:
  sta COLOR
  sep #0x20
  lda.b #1
  sta LEFT
  lda.b #60
  sta RIGHT
  lda name_top,x
  sta TOP
  clc
  adc.b #13
  sta BOTTOM
  jsr window
  rep #0x20
  phx
  ldy names,x
  ldx.l #7
name_row:
  lda.l #2               ; each dot of the font is 2 x 2 dots
  sta TWICE
name_line:
  lda.w 0,y
  sta BITS
  lda.l #30
  sta COUNT
name_dot:
  lda.l #0
  asl BITS               ; 32 bits
  bcc name_dark
  lda COLOR
name_dark:
  sep #0x20
  jsr spi0
  jsr spi0_again
  rep #0x20
  dec COUNT
  bne name_dot
  dec TWICE
  bne name_line
  iny
  iny
  iny
  iny
  dex
  bne name_row
  plx
  lda blocks,x
  sta TWICE
  sep #0x20
  lda.b #64
  sta LEFT
draw_block:
  lda LEFT
  clc
  adc.b #6
  sta RIGHT
  jsr fill
  lda RIGHT
  inc
  inc
  sta LEFT
  dec TWICE
  bne draw_block
  rep #0x20
  rts

draw_bar:                ; 2 x 3 dots for each number of the task
  ldx K_NOW
  sep #0x20
  lda K_N,x
  asl
  sta RIGHT
  dec
  sta LEFT
  lda bar_top,x
  sta TOP
  inc
  inc
  sta BOTTOM
  lda bright,x
  sta COLOR
  jsr fill
  rep #0x20
  rts

clear_bars:
  ldx.l #8
clear_bar:
  sep #0x20
  lda.b #1
  sta LEFT
  lda.b #94
  sta RIGHT
  lda bar_top,x
  sta TOP
  inc
  inc
  sta BOTTOM
  lda.b #0x24            ; dark gray
  sta COLOR
  jsr fill
  rep #0x20
  dex
  dex
  dex
  dex
  bpl clear_bar
  rts

;; ---- Start: after a reset the CPU is a 6502 ----
start:
  sec
  clv
  XFE                    ; 65832 mode
  rep #0x30
  ldx.l #0x02ff          ; a stack for the start
  txs
  lda.l #KERNEL
  tcd
  ldx.l #0x07fc
clear_ram:               ; the pages of the kernel and of the tasks, not this stack
  cpx.l #0x02e0
  bcc clear_it
  cpx.l #0x0300
  bcc clear_next
clear_it:
  stz.w 0,x
clear_next:
  dex
  dex
  dex
  dex
  bpl clear_ram

  ;; The first frame of each task, as if the kernel had saved it. 32 bit MVN: 1 byte.
  lda.l #SIZE_6502 - 1
  ldx.l #frame_6502
  ldy.l #0x0200 - SIZE_6502
  .db 0x54
  lda.l #SIZE_65816 - 1
  ldx.l #frame_65816
  ldy.l #0x0400 - SIZE_65816
  .db 0x54
  lda.l #SIZE_65816 - 1
  ldx.l #frame_65832
  ldy.l #0x0500 - SIZE_65816
  .db 0x54
  lda.l #0x01ff - SIZE_6502
  sta K_SP
  lda.l #0x03ff - SIZE_65816
  sta K_SP + 4
  lda.l #0x04ff - SIZE_65816
  sta K_SP + 8

  sep #0x20
  lda.b #LCD_CS          ; reset of the color LCD
  sta SPI_IO
  ldx.l #300
reset_wait:
  dex
  bne reset_wait
  lda.b #LCD_RES         ; commands
  sta SPI_IO
  ldx.l #0
lcd_next:
  lda lcd_commands,x
  jsr spi0
  inx
  cpx.l #lcd_commands_end - lcd_commands
  bne lcd_next
  stz LEFT               ; all black
  stz TOP
  stz COLOR
  lda.b #95
  sta RIGHT
  lda.b #63
  sta BOTTOM
  jsr fill
  stz SPI_CS_1           ; the text LCD: a bar and "-" clear it
  lda.b #0x7c
  jsr spi1
  lda.b #0x2d
  jsr spi1
  lda.b #1
  sta SPI_CS_1
  rep #0x20

  lda.l #0
  jsr draw_name
  lda.l #4
  jsr draw_name
  lda.l #8
  jsr draw_name
  jsr clear_bars
  jsr show_led
  jsr clear_screen
  jsr send_screen
  jmp leave              ; the first task

nothing:                 ; S2 (NMI) and BRK. RTI runs in the mode of the interrupt
  rti

;; COP, BRK, 0, NMI, 0, IRQ for each mode
.org 0xffd4              ; 65832
  .dw cop_entry, nothing, 0, nothing, 0, irq_entry
.org 0xffe4              ; 65816
  .dw cop_entry, nothing, 0, nothing, 0, irq_entry
.org 0xfff4              ; 6502 emulation: IRQ and BRK have one vector
  .dw cop_entry, 0, 0, nothing, 0, irq_entry
