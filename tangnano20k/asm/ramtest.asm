;; RAM block test for the CPU test build (tools/board.py ram).
;;
;; For every address T of bank 0: put a pointer to T in memory so that its high
;; byte is at T ^ mask, do another store to leave its inverse on the data bus,
;; and write to T through the pointer. The last read before the write is then at
;; T ^ mask, and that byte must not change. Some block RAMs of GW2A chips write
;; the old data to the old address bits there.
;;
;; The PC sets MASK, SEED and SKIP (first address of the 1 KB that holds this
;; program and its data, not tested) and reads COUNT and LOG.

.65816

.org ORIGIN
  jmp start
MASK:   .dw 1
SEED:   .dw 0
SKIP:   .dw ORIGIN
COUNT:  .dw 0          ; errors
LOGPTR: .dw 0
T:      .dw 0
OLD:    .dw 0          ; work byte
FIRST:  .dw 0          ; first address to test

start:
  clc
  xce
  rep #0x30
  lda.w #ORIGIN + 0x3f0
  tcs
  lda FIRST
  sta T
  lda.w #0
  sta COUNT
  sta LOGPTR
loop:
  lda T
  sec
  sbc SKIP
  cmp.w #0x0400
  bcc next             ; T is in this program
  lda T
  eor MASK
  tax                  ; X = T ^ mask, gets the high byte of the pointer
  sec
  sbc SKIP
  cmp.w #0x0402
  bcc next             ; the pointer is in this program
  dex
  lda T
  sta 0, x             ; the pointer (D is 0)
  txa
  tcd                  ; D = its address
  lda T
  eor SEED
  and.w #0x00ff
  sta OLD              ; the new value
  lda T
  eor.w #0xffff
  and.w #0xff00
  ora OLD              ; A = inverse of the high byte, new value
  sep #0x20
  xba
  sta OLD              ; the inverse stays on the data bus
  xba
  sta (0)              ; reads the pointer, then writes to T
  rep #0x20
  lda.w #0
  tcd
  inx
  sep #0x20
  lda 0, x             ; the byte at T ^ mask
  cmp T + 1
  beq good
  rep #0x20
  pha
  inc COUNT
  ldy LOGPTR
  cpy.w #64 * 4
  bcs full
  lda T
  sta LOG, y
  pla
  sta LOG + 2, y       ; low byte: what was read
  iny
  iny
  iny
  iny
  sty LOGPTR
  bra next
full:
  pla
  bra next
good:
  rep #0x20
next:
  inc T
  beq done
  jmp loop
done:
  jmp done

LOG:
