;; A busy CPU for a look at the HDMI picture: a short loop with RAM and registers, no I/O. At
;; full speed most of the logic of the CPU works. The picture must stay clean: no dots that
;; move, and never black. See "A busy CPU" in ../../docs/hdmi-monitor.md. It uses no interrupts.

.65832

.org 0x4000
start:
  clc
  xce
  sep #0x30              ; 8 bit A, X and Y
loop:
  inc 0x10
  lda 0x10
  eor.b #0xff
  sta 0x11
  tax
  bra loop
