// The two buttons of the board, and the same functions from the PC (key_*).
//
//   mode_system = 0   S1  IRQ. One press is one request. It waits until the CPU takes it
//                         (irq_taken). A second press in this time adds nothing
//                     S2  NMI, one pulse for each press
//                     S1 and S2 together for 1 second: reset, one time
//   mode_system = 1   as in the system design: S1 is the reset, S2 is button_0
//
// The reset also comes after power-up. It is 128 clocks long and drops a waiting IRQ. A
// waiting NMI is in the CPU, which drops it too.
module buttons
#(
  parameter CLOCK = 27000000      // clocks in a second
)
(
  input  clk,
  input  s1,                      // from the pins, 1 = pressed
  input  s2,
  input  mode_system,
  input  key_irq,                 // pulses from the PC
  input  key_nmi,
  input  key_reset,
  input  irq_taken,               // pulse: the CPU enters the IRQ handler
  output reg irq = 0,             // level
  output nmi,                     // pulse of 4 clocks
  output reset,
  output button_0,                // for the port of the CPU: 0 = pressed
  output s1_down,                 // without bounce, 1 = pressed
  output s2_down,
  output irq_waits
);

wire s1_press, s2_press;
button #(.CLOCK (CLOCK)) button_1(clk, s1, s1_down, s1_press);
button #(.CLOCK (CLOCK)) button_2(clk, s2, s2_down, s2_press);

// Both down for 1 second. The count stays at its end until one button is up.
reg [24:0] both_count = 0;
wire both = s1_down && s2_down && !mode_system;
wire both_end = both_count == CLOCK - 1;
always @(posedge clk)
  if (!both) both_count <= 0;
  else if (both_count != CLOCK) both_count <= both_count + 1;

reg [7:0] reset_count = 0;
assign reset = !reset_count[7];
always @(posedge clk)
  if (key_reset || both_end || (mode_system && s1_down)) reset_count <= 0;
  else if (reset) reset_count <= reset_count + 1;

always @(posedge clk)
  if (reset) irq <= 0;
  else if (key_irq || (s1_press && !mode_system)) irq <= 1;
  else if (irq_taken) irq <= 0;

reg [2:0] nmi_count = 0;
assign nmi = nmi_count != 0;
always @(posedge clk)
  if (reset) nmi_count <= 0;
  else if (key_nmi || (s2_press && !mode_system)) nmi_count <= 4;
  else if (nmi) nmi_count <= nmi_count - 1;

assign button_0 = !(mode_system && s2_down);
assign irq_waits = irq;

endmodule

// One button: two flip-flops, then a change counts after 10 ms without bounce.
module button
#(
  parameter CLOCK = 27000000
)
(
  input  clk,
  input  pin,
  output reg down = 0,
  output reg press = 0            // one clock, when down goes to 1
);

reg [1:0] sync = 0;
reg [18:0] count = 0;
always @(posedge clk) begin
  sync <= { sync[0], pin };
  press <= 0;
  if (sync[1] == down)
    count <= 0;
  else if (count == CLOCK / 100 - 1) begin
    count <= 0;
    down <= sync[1];
    press <= sync[1];
  end else
    count <= count + 1;
end

endmodule
