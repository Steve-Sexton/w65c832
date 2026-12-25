// monitor_text.v. ops.hex: {operation, value}, made by run_lcd_tb.py.
`timescale 1ns/1ps
module tb_monitor_text;

reg clk = 0;
always #18.5 clk = ~clk;

reg       reset = 1, text_valid = 0;
reg [7:0] text_byte = 0;
reg [3:0] row = 0;
reg [6:0] col = 0;
wire [7:0] char;
monitor_text dut(
  .clk(clk), .reset(reset), .text_valid(text_valid), .text_byte(text_byte),
  .row(row), .col(col), .char(char));

integer out, n, i;
reg [15:0] ops [0:262143];
reg [15:0] op;

initial begin
  $readmemh("ops.hex", ops);
  out = $fopen("out.txt", "w");
  repeat (4) @(negedge clk);
  reset = 0;
  i = 0;
  op = ops[0];
  while (op[15:8] != 8'h0f) begin
    case (op[15:8])
      8'h00: begin                             // a byte, then some clocks without one
        @(negedge clk) begin text_valid = 1; text_byte = op[7:0]; end
        @(negedge clk) text_valid = 0;
        repeat (3) @(negedge clk);
      end
      8'h01: @(negedge clk) begin text_valid = 1; text_byte = op[7:0]; end   // full rate
      8'h02: begin
        @(negedge clk) begin reset = 1; text_valid = 0; end
        @(negedge clk) reset = 0;
      end
      8'h05: begin
        @(negedge clk) text_valid = 0;
        // One place in each clock: the character comes 1 clock later.
        for (n = 0; n < 2048 + 1; n = n + 1) begin
          @(negedge clk);
          if (n >= 1) $fdisplay(out, "%02x", char);
          { row, col } = n < 2048 ? n[10:0] : 11'd0;
        end
      end
      default: begin $display("FAIL bad operation %h", op); $finish; end
    endcase
    i = i + 1;
    op = ops[i];
  end
  $fclose(out);
  $display("done: %0d operations", i);
  $finish;
end

endmodule
