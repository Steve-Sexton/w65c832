;; Writes and reads on the SD card, for run_monitor_tb.py. The bench puts the first access in
;; place of the word FIRST. Without a card the CPU waits there for ever. With a card each new
;; page makes it wait for some time, and the wait ends while the painter works.

.65832
.org 0x4000
  clc
  xce                    ; 65816
  rep #0x30
  ldx.w #0x01ff
  txs
  lda.w #0x1234
  sta 0x0010
  FIRST 0x010000
again:
  sta.l 0x010200
  inc 0x0010
  lda.l 0x010400
  sta 0x0014
  sta.l 0x010401
  lda.l 0x010000
  pha
  pla
  inx
  jmp again
