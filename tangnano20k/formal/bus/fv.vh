// Macros for the property files. run.py puts each property file into a copy of
// its module, before "endmodule". The same text is used by the solver and, with
// FV_SIM, by the simulator.
//   PROVE   a property: what README.md or the interface rules ask for
//   LINK    a relation of a checker register to a register of the design. The
//           induction needs it. It is proven too, not assumed.
//   ASSUME  a rule for the inputs
//   COVER   a situation that the simulation must reach
//   ANYRARE a free input bit. In the simulation it goes to 1 once in 2**n clocks
//           (about), for some clocks.
`ifdef FV_SIM
  `define ALWAYS(clk) always @(posedge clk)
  `define PROVE(name, expr) begin if ((expr) !== 1'b1) $display("FAIL %s", `"name`"); end
  `define LINK(name, expr) begin if ((expr) !== 1'b1) $display("LINK %s", `"name`"); end
  `define ASSUME(name, expr) begin if ((expr) !== 1'b1) $display("ASSUME %s", `"name`"); end
  `define COVER(name, expr) begin if ((expr) === 1'b1) $display("HIT %s", `"name`"); end
  `define ANYCONST(w, name) reg [w-1:0] name = {$random, $random};
  `define ANYRARE(n, name, clk) reg name = 0; always @(posedge clk) name <= name ? {$random} >> 13 : (({$random} >> 7) & ((1 << n) - 1)) == 0;
  `define ANYSEQ(w, name, clk) reg [w-1:0] name = 0; always @(posedge clk) name <= {$random, $random} ^ ({$random, $random} >> 9);
`else
  `define ALWAYS(clk) always @*
  `define PROVE(name, expr) name: assert(expr);
  `define LINK(name, expr) name: assert(expr);
  `define ASSUME(name, expr) name: assume(expr);
  `define COVER(name, expr)
  `define ANYCONST(w, name) (* anyconst *) wire [w-1:0] name;
  `define ANYRARE(n, name, clk) (* anyseq *) wire name;
  `define ANYSEQ(w, name, clk) (* anyseq *) wire [w-1:0] name;
`endif
