// The clock of the system design: 27 MHz from the crystal, to CLOCK with a PLL, and a reset
// until the PLL is ready.
//
// rPLL: CLKOUT = 27 * (FBDIV_SEL + 1) / (IDIV_SEL + 1), here in steps of 13.5 MHz
//       VCO    = CLOCK * ODIV_SEL, 500 to 1250 MHz on this chip: 1080 MHz at 67.5 MHz
// ../tang20k.sdc tells the clock to nextpnr. It does not find it itself.
module cpu_clock
#(
  parameter CLOCK = 67500000
)
(
  input  clk_27,
  output clk,
  output reset          // 1 until the PLL is locked. It ends at an edge of clk
);

wire locked;
reg [1:0] unlocked = 2'b11;
assign reset = unlocked[1];

always @(posedge clk or negedge locked)
  if (!locked) unlocked <= 2'b11;
  else unlocked <= { unlocked[0], 1'b0 };

rPLL #(
  .FCLKIN           ("27"),
  .DYN_IDIV_SEL     ("false"),
  .IDIV_SEL         (1),
  .DYN_FBDIV_SEL    ("false"),
  .FBDIV_SEL        (CLOCK / 13500000 - 1),
  .DYN_ODIV_SEL     ("false"),
  .ODIV_SEL         (16),
  .PSDA_SEL         ("0000"),
  .DYN_DA_EN        ("true"),
  .DUTYDA_SEL       ("1000"),
  .CLKOUT_FT_DIR    (1'b1),
  .CLKOUTP_FT_DIR   (1'b1),
  .CLKOUT_DLY_STEP  (0),
  .CLKOUTP_DLY_STEP (0),
  .CLKFB_SEL        ("internal"),
  .CLKOUT_BYPASS    ("false"),
  .CLKOUTP_BYPASS   ("false"),
  .CLKOUTD_BYPASS   ("false"),
  .DYN_SDIV_SEL     (2),
  .CLKOUTD_SRC      ("CLKOUT"),
  .CLKOUTD3_SRC     ("CLKOUT"),
  .DEVICE           ("GW2AR-18C")
) pll (
  .CLKOUT   (clk),
  .LOCK     (locked),
  .CLKOUTP  (),
  .CLKOUTD  (),
  .CLKOUTD3 (),
  .RESET    (1'b0),
  .RESET_P  (1'b0),
  .CLKIN    (clk_27),
  .CLKFB    (1'b0),
  .FBDSEL   (6'b0),
  .IDSEL    (6'b0),
  .ODSEL    (6'b0),
  .PSDA     (4'b0),
  .DUTYDA   (4'b0),
  .FDLY     (4'b0)
);

endmodule
