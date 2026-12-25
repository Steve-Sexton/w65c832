// buttons.v with a clock of 100000 in a second: 10 ms = 1000 clocks, 1 s = 100000 clocks.
`timescale 1ns/1ps
module tb_buttons;
reg clk = 0;
always #1 clk = ~clk;
reg s1 = 0, s2 = 0, mode_system = 0, key_irq = 0, key_nmi = 0, key_reset = 0, irq_taken = 0;
wire irq, nmi, reset, button_0, s1_down, s2_down, irq_waits;
buttons #(.CLOCK (100000)) dut(
  .clk(clk), .s1(s1), .s2(s2), .mode_system(mode_system), .key_irq(key_irq), .key_nmi(key_nmi),
  .key_reset(key_reset), .irq_taken(irq_taken), .irq(irq), .nmi(nmi), .reset(reset), .button_0(button_0),
  .s1_down(s1_down), .s2_down(s2_down), .irq_waits(irq_waits)
);

integer errors = 0, checks = 0, seed = 1;
// Edges seen, and the shortest reset.
integer irqs = 0, nmis = 0, resets = 0, reset_clocks = 0, reset_min = 1000000;
reg irq_last = 0, nmi_last = 0, reset_last = 0;
always @(posedge clk) begin
  irq_last <= irq; nmi_last <= nmi; reset_last <= reset;
  if (irq && !irq_last) irqs = irqs + 1;
  if (nmi && !nmi_last) nmis = nmis + 1;
  if (reset && !reset_last) resets = resets + 1;
  if (reset) reset_clocks = reset_clocks + 1;
  else begin
    if (reset_last && reset_clocks < reset_min) reset_min = reset_clocks;
    reset_clocks = 0;
  end
end

task check(input truth, input [60*8-1:0] text);
  begin
    checks = checks + 1;
    if (truth !== 1'b1) begin
      errors = errors + 1;
      $display("FAIL: %0s (irqs %0d, nmis %0d, resets %0d)", text, irqs, nmis, resets);
    end
  end
endtask
task clocks(input integer n); begin repeat (n) @(posedge clk); #0.1; end endtask
// A pin goes to a level after 40 short changes.
task change(input integer pin, input level);
  integer i;
  begin
    for (i = 0; i < 40; i = i + 1) begin
      if (pin == 1) s1 = i[0] ^ level; else s2 = i[0] ^ level;
      clocks(1 + ($random(seed) & 255));
    end
    if (pin == 1) s1 = level; else s2 = level;
  end
endtask
task take; begin irq_taken = 1; clocks(1); irq_taken = 0; clocks(1); end endtask
task clear; begin irqs = 0; nmis = 0; resets = 0; end endtask

integer k;
initial begin
  // Power-up.
  clocks(2);
  check(reset, "reset after power-up");
  clocks(200);
  check(!reset && !irq && !nmi && button_0 && !s1_down && !s2_down, "nothing after power-up");
  check(reset_min >= 100, "power-up reset is long");
  clear;

  // Bounce, one press = one IRQ, also when the button is down for a long time.
  for (k = 1; k <= 5; k = k + 1) begin
    change(1, 1);
    check(irqs == k - 1, "no IRQ while it bounces");
    clocks(980);
    check(irqs == k - 1 && !s1_down, "no IRQ before 10 ms");
    clocks(40);
    check(irqs == k && irq && irq_waits && s1_down, "IRQ after 10 ms");
    clocks(3000);
    check(irq, "the IRQ waits");
    take;
    check(!irq && !irq_waits, "the CPU took the IRQ");
    clocks(150000);
    check(irqs == k, "one press is one IRQ");
    change(1, 0);
    clocks(1100);
    check(irqs == k && !irq && !s1_down, "no IRQ from the release");
  end
  // A second press while the first request waits.
  change(1, 1); clocks(1100); change(1, 0); clocks(1100); change(1, 1); clocks(1100); change(1, 0); clocks(1100);
  check(irqs == 6 && irq, "two presses, the request waits");
  take;
  clocks(1100);
  check(irqs == 6 && !irq, "one IRQ for both");
  // A short noise pulse.
  s1 = 1; clocks(900); s1 = 0; clocks(3000);
  check(irqs == 6 && !s1_down, "a pulse of 9 ms is no press");
  check(nmis == 0 && resets == 0 && button_0, "S1 makes nothing else");
  clear;

  // NMI.
  for (k = 1; k <= 5; k = k + 1) begin
    change(2, 1);
    clocks(1100);
    check(nmis == k && !nmi && s2_down, "one NMI pulse");
    clocks(150000);
    change(2, 0);
    clocks(1100);
    check(nmis == k && !s2_down, "no NMI from the release");
  end
  check(irqs == 0 && resets == 0 && button_0, "S2 makes nothing else");
  clear;

  // Keys. A press in the clock in which the CPU takes the IRQ before it is a new IRQ.
  key_irq = 1; clocks(1); key_irq = 0; clocks(5);
  check(irq, "key IRQ");
  key_irq = 1; irq_taken = 1; clocks(1); key_irq = 0; irq_taken = 0; clocks(5);
  check(irq, "a new key IRQ while the CPU takes the old one");
  take;
  key_nmi = 1; clocks(1); key_nmi = 0; clocks(20);
  check(nmis == 1 && !irq, "key NMI");
  key_irq = 1; clocks(1); key_irq = 0; clocks(5);
  key_reset = 1; clocks(1); key_reset = 0; clocks(5);
  check(reset && !irq, "key reset drops the IRQ");
  clocks(200);
  check(!reset && !irq && resets == 1, "key reset ends");
  clear;

  // Both buttons.
  change(1, 1); clocks(20000); change(2, 1); clocks(1100);
  check(irqs == 1 && nmis == 1 && irq, "both buttons: one IRQ, one NMI");
  clocks(98000);
  check(resets == 0, "no reset before 1 s");
  clocks(2000);
  check(resets == 1 && !irq, "reset after 1 s, the IRQ is gone");
  clocks(300000);
  check(resets == 1 && !reset && irqs == 1 && nmis == 1, "only one reset");
  change(2, 0); clocks(1100); change(2, 1); clocks(90000);
  check(resets == 1, "the second starts again at 0");
  clocks(12000);
  check(resets == 2, "a second reset");
  change(1, 0); clocks(1100); change(2, 0); clocks(110000);
  check(resets == 2 && !irq, "nothing from the release");
  // Each alone for 1 s is above: resets == 0.
  check(reset_min >= 100, "each reset is long");
  clear;

  // As in the system design.
  mode_system = 1;
  clocks(10);
  check(button_0, "system mode: S2 up");
  change(2, 1); clocks(1100);
  check(!button_0 && nmis == 0, "system mode: S2 is button_0");
  change(1, 1); clocks(1100);
  check(reset && irqs == 0, "system mode: S1 is the reset");
  clocks(150000);
  check(reset && resets == 1, "system mode: reset while S1 is down");
  change(1, 0); clocks(1300);
  check(!reset && irqs == 0 && !irq, "system mode: the reset ends");
  key_irq = 1; key_nmi = 1; clocks(1); key_irq = 0; key_nmi = 0; clocks(10);
  check(irq && nmis == 1, "system mode: the keys work");
  take;
  // Back with S2 down: that was not a press.
  mode_system = 0;
  clocks(2000);
  check(button_0 && nmis == 1 && resets == 1, "back to the monitor with S2 down");
  change(2, 0); clocks(1100);
  check(nmis == 1 && irqs == 1, "no NMI from the release");

  if (errors == 0) $display("tb_buttons: ALL TESTS PASSED, %0d checks", checks);
  else $display("tb_buttons: FAILED (%0d)", errors);
  $finish;
end
endmodule
