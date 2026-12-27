// The multiplier part of the test design dsptest. BLOCKS multiplier blocks (MULT36X36) get the
// same operands, one step after the other. A multiplier made of LUTs makes the right product. All
// products are compared. A step is 1, 2 or 3 clocks.
//
//   operands 1 -> reference: 32 stages, one bit of b in each -> expected[0] -> expected[1] -> ...
//   operands 2 -> operand registers of block 0 -> of block 1 -> ...
//                   | MULT36X36 |                | MULT36X36 |      this path has one step
//                 product register 0           product register 1
//
// nextpnr does not check the path through a MULT36X36. It checks all other paths here.

// The operands. The same list each time, in blocks of 128 pairs:
//   kind 0, 64 pairs  random
//   kind 1, 32 pairs  worst change: 0 to 0xFFFFFFFF and back, both operands, or only one of them
//   kind 2, 32 pairs  each operand is one of 0, 1, 0xFFFFFFFF, 0x80000000, 0x7FFFFFFF,
//                     0x55555555, 0xAAAAAAAA, or one bit
// tools/dsptest_board.py has the same list in Python.
module dsptest_operands
(
  input             clk,
  input             clear,
  input             step,
  input             run,
  input      [28:0] count,          // this many pairs, a power of 2
  output reg        valid = 0,
  output reg  [1:0] kind = 0,
  output reg        with_sign = 0,
  output reg [31:0] a = 0,
  output reg [31:0] b = 0
);

localparam SEED = 64'h9E3779B97F4A7C15;

reg [63:0] s = SEED;                // xorshift64
wire [63:0] s1 = s ^ (s << 13);
wire [63:0] s2 = s1 ^ (s1 >> 7);
wire [63:0] s3 = s2 ^ (s2 << 17);
reg [28:0] n = 0;
reg        stop = 0;

function [31:0] edge_value(input [2:0] which, input [4:0] bit_number);
  case (which)
    0: edge_value = 32'h00000000;
    1: edge_value = 32'h00000001;
    2: edge_value = 32'hFFFFFFFF;
    3: edge_value = 32'h80000000;
    4: edge_value = 32'h7FFFFFFF;
    5: edge_value = 32'h55555555;
    6: edge_value = 32'hAAAAAAAA;
    7: edge_value = 32'd1 << bit_number;
  endcase
endfunction

always @(posedge clk)
  if (clear) begin
    s <= SEED;
    n <= 0;
    stop <= 0;
    valid <= 0;
  end else if (step) begin
    valid <= run && !stop;
    if (run && !stop) begin
      s <= s3;
      n <= n + 1'd1;
      stop <= n == count - 1'd1;
    end
    case (n[6:5])
      2: begin
        kind <= 1;
        with_sign <= n[4];
        a <= {32{n[0] || n[3:2] == 3}};
        b <= {32{n[0] || n[3:2] == 2}};
      end
      3: begin
        kind <= 2;
        with_sign <= s[10];
        a <= edge_value(s[34:32], s[39:35]);
        b <= edge_value(s[2:0], s[7:3]);
      end
      default: begin
        kind <= 0;
        with_sign <= s[50] ^ s[20];
        a <= s[63:32];
        b <= s[31:0];
      end
    endcase
  end

endmodule

// The right product, made of LUTs: one stage for each bit of b. 32 steps from a, b to product.
module dsptest_reference
(
  input             clk,
  input       [3:0] step,           // 4 copies of the same signal
  input             valid,
  input       [1:0] kind,
  input             with_sign,
  input      [31:0] a, b,
  output            out_valid,
  output      [1:0] out_kind,
  output     [63:0] product
);

genvar i;
generate
  for (i = 0; i < 32; i = i + 1) begin : stage
    wire        v_in, g_in;
    wire  [1:0] k_in;
    wire [32:0] x_in;
    wire [31:0] y_in;               // the bits of b that are left, and above them the low product bits
    wire [33:0] z_in;               // the high part of the sum
    reg         v = 0, g = 0;
    reg   [1:0] k = 0;
    reg  [32:0] x = 0;
    reg  [31:0] y = 0;
    reg  [33:0] z = 0;
    if (i == 0) begin
      assign v_in = valid;
      assign g_in = with_sign;
      assign k_in = kind;
      assign x_in = { with_sign && a[31], a };
      assign y_in = b;
      assign z_in = 0;
    end else begin
      assign v_in = stage[i-1].v;
      assign g_in = stage[i-1].g;
      assign k_in = stage[i-1].k;
      assign x_in = stage[i-1].x;
      assign y_in = stage[i-1].y;
      assign z_in = stage[i-1].z;
    end
    wire [33:0] part = y_in[0] ? { x_in[32], x_in } : 34'd0;
    wire [33:0] sum;
    // Bit 31 of a number with sign counts as -2^31.
    if (i == 31) assign sum = g_in ? z_in - part : z_in + part;
    else         assign sum = z_in + part;
    always @(posedge clk) if (step[i / 8]) begin
      v <= v_in;
      g <= g_in;
      k <= k_in;
      x <= x_in;
      y <= { sum[0], y_in[31:1] };
      z <= { sum[33], sum[33:1] };
    end
  end
endgenerate

assign out_valid = stage[31].v;
assign out_kind = stage[31].k;
assign product = { stage[31].z[31:0], stage[31].y };

endmodule

module dsptest_multiply
#(
  parameter BLOCKS = 12,
  parameter PLANT = 10              // one planted difference in 2^PLANT pairs
)
(
  input                      clk,
  input                      clear,
  input                [1:0] clocks,    // clocks of one step: 1, 2 or 3
  input                      run,
  input                      plant,     // change one bit of one product, each bit of each block one time
  input               [28:0] count,
  output                     done,
  output reg          [28:0] pairs = 0,         // pairs that the last block compared
  output reg          [63:0] sum = 0,           // of all right products
  output reg          [63:0] wrong_bits = 0,    // 1: this bit was wrong in at least one product
  output reg          [95:0] wrong_kind = 0,    // wrong products of kind 2, 1 and 0
  output [BLOCKS * 32 - 1:0] wrong              // wrong products of each block
);

// ---- the step, in copies: no copy has too many flip-flops ----
reg [1:0] wait_clocks = 0;
(* keep *) reg [11:0] step = 0;
reg       step_last = 0;
always @(posedge clk) begin
  wait_clocks <= wait_clocks == 0 ? clocks - 1'd1 : wait_clocks - 1'd1;
  step <= {12{wait_clocks == 0}};
  step_last <= step[0];             // 1 in the first clock with new products
end

// ---- operands and right products ----
wire        r_valid, r_sign, m_sign, e_valid;
wire  [1:0] r_kind, e_kind;
wire [31:0] r_a, r_b, m_a, m_b;
wire [63:0] e_product;

dsptest_operands for_reference(.clk (clk), .clear (clear), .step (step[0]), .run (run), .count (count),
  .valid (r_valid), .kind (r_kind), .with_sign (r_sign), .a (r_a), .b (r_b));
dsptest_reference reference(.clk (clk), .step (step[4:1]), .valid (r_valid), .kind (r_kind), .with_sign (r_sign),
  .a (r_a), .b (r_b), .out_valid (e_valid), .out_kind (e_kind), .product (e_product));

// The same operands again, 30 steps later: their product reaches block 0 together with e_product.
reg [29:0] later = 0;
always @(posedge clk) if (clear) later <= 0; else if (step[5]) later <= { later[28:0], run };
dsptest_operands for_blocks(.clk (clk), .clear (clear), .step (step[5]), .run (later[29]), .count (count),
  .valid (), .kind (), .with_sign (m_sign), .a (m_a), .b (m_b));

// ---- planted differences: product 0, 2^PLANT, 2 * 2^PLANT, ... one bit in each ----
reg [28:0] seen = 0;
reg        plant_now = 0;
reg  [9:0] plant_place = 0;         // block, bit
always @(posedge clk)
  if (clear) begin
    seen <= 0;
    plant_now <= 0;
  end else if (step[5]) begin
    seen <= seen + e_valid;
    plant_now <= plant && e_valid && seen[PLANT-1:0] == 0;
    plant_place <= seen[PLANT +: 10];
  end

// ---- the blocks ----
wire [BLOCKS-1:0] bad_0, bad_1, bad_2;

genvar i;
generate
  for (i = 0; i < BLOCKS; i = i + 1) begin : block
    // The path of this test: a and b, wires, MULT36X36, wires, product. Nothing else is in it.
    wire [32:0] a_in, b_in;
    reg  [32:0] a = 0, b = 0;
    reg  [63:0] product = 0;
    wire [71:0] out;
    MULT36X36 #(
      .AREG (1'b0), .BREG (1'b0), .OUT0_REG (1'b0), .OUT1_REG (1'b0), .PIPE_REG (1'b0), .ASIGN_REG (1'b0), .BSIGN_REG (1'b0)
    ) multiplier (
      .A ({ {3{a[32]}}, a }), .B ({ {3{b[32]}}, b }), .ASIGN (1'b1), .BSIGN (1'b1),
      .CLK (1'b0), .CE (1'b0), .RESET (1'b0), .DOUT (out)
    );
    always @(posedge clk) if (step[6 + i / 4]) begin
      a <= a_in;
      b <= b_in;
      product <= out[63:0];
    end

    // The right product goes from block to block, as the operands do.
    wire        v_in;
    wire  [1:0] k_in;
    wire [63:0] p_in;
    reg         v = 0;
    reg   [1:0] k = 0;
    reg  [63:0] p = 0;
    if (i == 0) begin
      assign a_in = { m_sign && m_a[31], m_a };
      assign b_in = { m_sign && m_b[31], m_b };
      assign v_in = e_valid;
      assign k_in = e_kind;
      assign p_in = e_product;
    end else begin
      assign a_in = block[i-1].a;
      assign b_in = block[i-1].b;
      assign v_in = block[i-1].v;
      assign k_in = block[i-1].k;
      assign p_in = block[i-1].p;
    end
    always @(posedge clk) if (step[9 + i / 4]) begin
      v <= v_in;
      k <= k_in;
      p <= p_in;
    end

    // The comparison needs 3 clocks. A new one can start in each clock.
    reg [63:0] planted = 0, differs = 0, bits = 0;
    reg        check = 0;
    reg  [1:0] kind = 0;
    reg  [2:0] bad = 0;
    reg [31:0] count_wrong = 0;
    wire [63:0] bits_or;            // of this block and all blocks before it
    if (i == 0) assign bits_or = bits;
    else        assign bits_or = bits | block[i-1].bits_or;
    wire       any = check && differs != 0;
    always @(posedge clk) begin
      planted <= plant_now && plant_place[9:6] == i ? 64'd1 << plant_place[5:0] : 64'd0;
      differs <= product ^ p_in ^ planted;
      check <= step_last && v_in;
      kind <= k_in;
      bad <= { any && kind == 2, any && kind == 1, any && kind == 0 };
      count_wrong <= clear ? 32'd0 : count_wrong + (bad != 0);
      bits <= clear ? 64'd0 : bits | (check ? differs : 64'd0);
    end
    assign bad_0[i] = bad[0];
    assign bad_1[i] = bad[1];
    assign bad_2[i] = bad[2];
    assign wrong[i * 32 +: 32] = count_wrong;
  end
endgenerate

// ---- results of all blocks ----
function [3:0] ones(input [15:0] x);
  integer j;
  begin
    ones = 0;
    for (j = 0; j < 16; j = j + 1) ones = ones + x[j];
  end
endfunction

reg  [3:0] ones_0 = 0, ones_1 = 0, ones_2 = 0;
reg  [6:0] quiet = 0;               // steps since the last pair. The last block is ready after 45
assign done = quiet[6];
always @(posedge clk) begin
  wrong_bits <= block[BLOCKS-1].bits_or;
  ones_0 <= ones(bad_0);
  ones_1 <= ones(bad_1);
  ones_2 <= ones(bad_2);
  if (clear) begin
    wrong_kind <= 0;
    pairs <= 0;
    sum <= 0;
  end else begin
    wrong_kind <= { wrong_kind[95:64] + ones_2, wrong_kind[63:32] + ones_1, wrong_kind[31:0] + ones_0 };
    if (step_last && block[BLOCKS-1].v_in) pairs <= pairs + 1'd1;
    if (step_last && e_valid) sum <= sum + e_product;
  end
  if (clear || !run || r_valid) quiet <= 0;
  else if (step[0] && !done) quiet <= quiet + 1'd1;
end

endmodule
