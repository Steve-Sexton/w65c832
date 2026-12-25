;; IRQ and NMI at every clock, for the CPU test build (tools/board.py irq).
;;
;; BODY is a mix of instructions (math, stack, JSR, read-modify-write, a block
;; move, decimal). It runs once without an interrupt, then once for each delay
;; from 0 to LAST clocks after the start, with an interrupt at that clock. Each
;; run must take exactly one interrupt, through the vector of the CPU mode, and
;; must give the same results and stack pointer as the first run.
;;
;; The PC sets MODE   0 6502, 1 65816, 2 65832 with E8 = 1, 3 65832 with E8 = 0
;;            KIND   0 IRQ, 1 NMI while I = 1, 2 IRQ while I = 1 (must wait),
;;                   3 IRQ with I = 0 also during the mode changes (42 FB)
;;            LAST   last delay
;; and reads ERRORS, FIRST (first delay with an error, and its code), INBODY
;; (interrupts taken in the mode under test), WAIERR, and XBEFORE and XAFTER
;; (interrupts directly before and directly after a 42 FB).
;; The control code runs in 6502 mode.

.65832

.org 0x0400
  jmp start
MODE:   .db 0
KIND:   .db 0
LAST:   .dw 0x0e00
ERRORS: .dw 0
FIRST:  .dw 0
CODE:   .db 0
INBODY: .dw 0
WAIERR: .db 0
DELAY:  .dw 0
XBEFORE: .dw 0
XAFTER: .dw 0
COUNT:  .db 0          ; interrupts taken in this run
WHO:    .db 0          ; handler: MODE + 1, 1 outside of BODY, 0xff wrong vector
SPSAVE: .db 0
SEENX:  .db 0, 0, 0, 0 ; X in the handler
ZERO:   .db 0, 0, 0, 0
PSAVE:  .db 0
SEENPC: .dw 0          ; return address in the handler
VEC:    .db 0          ; vector of the handler: 1 6502, 2 65816, 3 65832
VECTORS: .db 1, 2, 3, 3    ; for each MODE
XFE_AT: .dw xfe_e8_0, xfe_e8_1, xfe_leave
XFE_VEC: .db 2, 3, 2, 3, 0, 1      ; right vector before and after each of them
PHASE:  .db 0, 0, 0, 0 ; not 0 while BODY runs in the mode under test
K1:     .db 0x99, 0x27, 0x81, 0x46
K2:     .db 0x72, 0x95, 0x34, 0x58
K4:     .db 0xff, 0xff, 0x01, 0x00
FROM:   .db 0x10, 0x0e, 0x00, 0x00
DEST:   .db 0x40, 0x0e, 0x00, 0x00
SIZE:   .db 0x07, 0x00, 0x00, 0x00
MOVEV:  .dw move_3
RES     equ 0x0d00     ; results, 48 bytes
REF     equ 0x0d80     ; results of the run without an interrupt

start:
  sei
  cld
  ldx.b #0xff
  txs
  ldx.b #0             ; source bytes of the move
fill:
  txa
  eor.b #0x5a
  sta 0x0e10, x
  sta 0x10, x
  inx
  cpx.b #8
  bne fill
  lda.b #move_3 & 255
  sta MOVEV
  lda.b #move_3 >> 8
  sta MOVEV + 1
  lda MODE
  cmp.b #2
  bcc set_first
  lda.b #move_1 & 255  ; 32 bit index registers: MVN without operands
  sta MOVEV
  lda.b #move_1 >> 8
  sta MOVEV + 1
set_first:
  ldx MODE
  lda VECTORS, x
  sta XFE_VEC + 4
  lda.b #0x58          ; CLI
  ldy.b #0x58
  ldx KIND
  cpx.b #3
  beq set_mask
  ldy.b #0x78          ; SEI
  cpx.b #0
  beq set_mask
  lda.b #0x78
set_mask:
  sta body
  sty run_first
  sty body_last
  ;; Reference run.
  jsr clear
  jsr run_mode
  ldx.b #47
copy:
  lda RES, x
  sta REF, x
  dex
  bpl copy

delay_loop:
  jsr clear
  lda DELAY
  sta 0xbffe
  lda DELAY + 1
  sta 0xbfff
  lda.b #1
  ldx KIND
  cpx.b #1
  bne source
  lda.b #2
source:
  sta 0xbffd           ; the clocks start here
  jsr run_mode
  ldy.b #1
  lda KIND             ; IRQ with I = 1: nothing may have happened yet
  cmp.b #2
  bne in_mode
  lda COUNT
  beq wait
  jmp error
in_mode:
  lda COUNT
  beq wait
  inc INBODY
  bne wait
  inc INBODY + 1
wait:                  ; a late interrupt comes here, in 6502 mode
  ldx.b #0
wait_loop:
  cli
  nop
  sei
  lda COUNT
  bne taken
  inx
  bne wait_loop
  ldy.b #2             ; never taken
  jmp error
taken:
  ldy.b #3
  cmp.b #1
  bne error            ; more than one
  ldy.b #4
  lda WHO
  cmp.b #1
  beq who_ok           ; the 6502 handler, after the body
  sec
  sbc.b #1
  cmp MODE
  bne error            ; wrong vector
who_ok:
  jsr xfe_check
  ldy.b #6
  bcs error
  ldy.b #5
  ldx.b #47
compare:
  lda RES, x
  cmp REF, x
  bne error
  dex
  bpl compare
next:
  lda DELAY
  cmp LAST
  bne more
  lda DELAY + 1
  cmp LAST + 1
  beq wai_tests
more:
  inc DELAY
  bne again
  inc DELAY + 1
again:
  jmp delay_loop

error:
  lda ERRORS
  ora ERRORS + 1
  bne counted
  sty CODE
  lda DELAY
  sta FIRST
  lda DELAY + 1
  sta FIRST + 1
counted:
  inc ERRORS
  bne next
  inc ERRORS + 1
  jmp next

;; WAI: with I = 0 the interrupt is taken, with I = 1 the program goes on and
;; no interrupt is taken. Each with a request 500 clocks later.
wai_tests:
  lda.b #500 & 255
  sta 0xbffe
  lda.b #500 >> 8
  sta 0xbfff
  jsr clear
  lda.b #1
  sta 0xbffd
  jsr enter
  cli
  wai
  sei
  jsr leave
  ldy.b #1
  lda COUNT
  cmp.b #1
  bne wai_error
  ldy.b #2
  lda WHO
  sec
  sbc.b #1
  cmp MODE
  bne wai_error
  jsr clear
  lda.b #1
  sta 0xbffd
  jsr enter
  sei
  wai
  jsr leave
  ldy.b #3
  lda COUNT
  bne wai_error
  lda.b #0
  sta 0xbffc
  jsr clear
  lda.b #2             ; NMI ends WAI with I = 1 and is taken
  sta 0xbffd
  jsr enter
  sei
  wai
  jsr leave
  ldy.b #4
  lda COUNT
  cmp.b #1
  bne wai_error
  jmp mask_tests
wai_error:
  sty WAIERR
end:
  jmp end

;; An IRQ is waiting while I = 1. After CLI, PLP and REP the next instruction
;; still runs before the interrupt (X = 1 in the handler), after RTI it does
;; not (X = 0), as on the 6502 and the 65816.
mask_tests:
  jsr mask_begin
  ldx ZERO
  cli
  inx
  inx
  sei
  jsr leave
  ldy.b #5
  lda.b #1
  jsr mask_check
  jsr mask_begin
  ldx ZERO
  php
  sep #0x20
  pla
  and.b #0xfb
  pha
  plp
  inx
  inx
  sei
  jsr leave
  ldy.b #6
  lda.b #1
  jsr mask_check
  jsr mask_begin
  ldx ZERO
  rep #0x04
  inx
  inx
  sei
  jsr leave
  ldy.b #7
  lda.b #1
  jsr mask_check
  jsr mask_begin
  ldx ZERO
  php
  sep #0x20
  pla
  and.b #0xfb
  sta PSAVE
  lda MODE
  beq rti_frame        ; 6502 mode has no program bank in the frame
  phk
rti_frame:
  pea after_rti
  lda PSAVE
  pha
  rti
after_rti:
  inx
  inx
  sei
  jsr leave
  ldy.b #8
  lda.b #0
  jsr mask_check
  ldy.b #0
  jmp wai_error

mask_begin:
  jsr clear
  lda.b #0xee
  sta SEENX
  lda.b #1
  sta 0xbffc
  jmp enter

;; One interrupt, with X = A in the handler, else error Y.
mask_check:
  cmp SEENX
  bne mask_bad
  lda COUNT
  cmp.b #1
  bne mask_bad
  rts
mask_bad:
  pla
  pla
  jmp wai_error

;; An interrupt directly before 42 FB uses the vector of the old mode, directly
;; after it the vector of the new mode, and never comes between its two bytes.
;; C = 1: error.
xfe_check:
  ldx.b #4
xfe_site:
  lda SEENPC
  sec
  sbc XFE_AT, x
  tay
  lda SEENPC + 1
  sbc XFE_AT + 1, x
  bne xfe_other
  cpy.b #1
  beq xfe_bad
  bcc xfe_before
  cpy.b #2
  beq xfe_after
xfe_other:
  dex
  dex
  bpl xfe_site
  clc
  rts
xfe_before:
  inc XBEFORE
  bne xfe_before_vec
  inc XBEFORE + 1
xfe_before_vec:
  lda XFE_VEC, x
  bra xfe_vec
xfe_after:
  inc XAFTER
  bne xfe_after_vec
  inc XAFTER + 1
xfe_after_vec:
  lda XFE_VEC + 1, x
xfe_vec:
  cmp VEC
  bne xfe_bad
  clc
  rts
xfe_bad:
  sec
  rts

;; Zero the results, the counter and the interrupt lines, and B: a block move
;; leaves 0xffff in A, and its count is 16 bits in 6502 mode too.
clear:
  lda.b #0
  xba
  lda.b #0
  sta 0xbffc
  sta COUNT
  sta WHO
  ldx.b #47
clear_loop:
  sta RES, x
  dex
  bpl clear_loop
  ldx.b #7
clear_dest:
  sta 0x0e40, x
  sta 0x40, x
  dex
  bpl clear_dest
  rts

run_mode:
  tsx
  stx SPSAVE
run_first:
  sei                  ; or CLI
  jsr enter
  inc PHASE
  jsr body
  dec PHASE
  jsr leave
  sei
  ldx.b #7             ; the moved bytes are results too
moved:
  lda 0x0e40, x
  ora 0x40, x
  sta RES + 40, x
  dex
  bpl moved
  tsx                  ; 0 if the stack pointer came back
  txa
  sec
  sbc SPSAVE
  sta RES + 39
  rts

;; From 6502 mode to MODE with 16 or 32 bit registers.
enter:
  lda MODE
  beq enter_done
  cmp.b #2
  bcc enter_816
  beq enter_832_e8
  clc
  xce
  clc
  clv
xfe_e8_0:
  .db 0x42, 0xfb         ; xfe: E16 = 0, E8 = 0
  rep #0x30
  rts
enter_832_e8:
  clc
  xce
  sec
  clv
xfe_e8_1:
  .db 0x42, 0xfb         ; xfe: E16 = 0, E8 = 1
  rep #0x30
  rts
enter_816:
  clc
  xce
  rep #0x30
enter_done:
  rts

;; Back to 6502 mode from any mode.
leave:
  sep #0x41            ; V and C become E16 and E8
xfe_leave:
  .db 0x42, 0xfb         ; xfe
  cld
  rts

body:
  cli                  ; or SEI
  cld
  lda K1
  clc
  adc K2
  sta RES
  sbc K4
  sta RES + 4
  ldx K4
  inx
  phx
  ply
  sty RES + 8
  pha
  jsr sub
  pla
  eor RES
  sta RES + 12
  inc RES + 16
  asl RES + 16
  ror RES
  sed
  lda K1
  sec
  adc K2
  cld
  sta RES + 20
  lda SIZE
  ldx FROM
  ldy DEST
  jsr move
  sta RES + 24
  stx RES + 28
  sty RES + 32
body_last:
  sei                  ; or CLI
  rts

sub:
  lda K2
  and K1
  tax
  lda K1, y
  rts

move:
  jmp (MOVEV)
move_3:
  .db 0x54, 0x00, 0x00 ; mvn 0, 0
  rts
move_1:
  .db 0x54             ; mvn, 32 bit form
  rts

;; Handlers. Each saves what it uses at the full width of its mode.
irq_emu:
  pha
  lda 3, s
  sta SEENPC
  lda 4, s
  sta SEENPC + 1
  lda.b #1
  sta VEC
  stx SEENX
  lda.b #0
  sta 0xbffc
  lda MODE
  beq irq_emu_ok
  lda PHASE            ; the 6502 vector is wrong inside BODY
  beq irq_emu_ok
  lda.b #0xfe
irq_emu_ok:
  clc
  adc.b #1
  sta WHO
  inc COUNT
  pla
  rti

irq_816:
  rep #0x20
  pha
  stx SEENX
  sep #0x20
  lda 4, s
  sta SEENPC
  lda 5, s
  sta SEENPC + 1
  lda.b #2
  sta VEC
  lda.b #0
  sta 0xbffc
  lda MODE
  cmp.b #1
  beq irq_816_ok
  lda PHASE            ; 65832 modes pass through 65816 mode before BODY
  beq irq_816_ok
  lda.b #0xfe
irq_816_ok:
  clc
  adc.b #1
  sta WHO
  inc COUNT
  rep #0x20
  pla
  rti

irq_832:
  rep #0x20
  pha
  stx SEENX
  sep #0x20
  lda MODE             ; A has 2 bytes with E8 = 0, and 4 with E8 = 1
  cmp.b #2
  beq irq_832_long
  lda 4, s
  sta SEENPC
  lda 5, s
  bra irq_832_pc
irq_832_long:
  lda 6, s
  sta SEENPC
  lda 7, s
irq_832_pc:
  sta SEENPC + 1
  lda.b #3
  sta VEC
  lda.b #0
  sta 0xbffc
  lda MODE             ; 2 and 3 use the same vectors
  clc
  adc.b #1
  sta WHO
  inc COUNT
  rep #0x20
  pla
  rti

wrong:
  sep #0x20
  lda.b #0xff
  sta WHO
  sta COUNT
wrong_loop:
  jmp wrong_loop

.org 0xffd0
  .dw wrong, wrong, wrong, wrong, wrong, irq_832, wrong, irq_832    ; 65832
  .dw wrong, wrong, wrong, wrong, wrong, irq_816, wrong, irq_816    ; 65816
  .dw wrong, wrong, wrong, wrong, wrong, irq_emu, wrong, irq_emu    ; 6502
