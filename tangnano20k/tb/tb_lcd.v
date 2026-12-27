// The two LCD models on the pins of the real peripherals.v (with spi.v). The bench writes
// the registers as a program does. ops.hex: {operation, value}, made by run_lcd_tb.py.
`timescale 1ns/1ps
module tb_lcd;

reg clk = 0, pix_clk = 0;
always #18.5 clk = ~clk;
always #4.2 pix_clk = ~pix_clk;

reg       reset = 1;
reg       enable = 0, write_enable = 0;
reg [5:0] address = 0;
reg [7:0] data_in = 0;
wire [7:0] data_out;
wire ready16, ready8;
reg vblank = 0;                   // the bench makes it: operation 10
wire reset_n, dc, cs, spi_clk_0, spi_mosi_0, spi_cs_1, spi_clk_1, spi_mosi_1;

peripherals bus(
  .enable(enable), .address(address), .data_in(data_in), .data_out(data_out),
  .write_enable(write_enable), .clk(clk), .raw_clk(clk), .speaker_p(), .speaker_m(),
  .ioport_0(), .ioport_1(reset_n), .ioport_2(dc), .ioport_3(cs), .ioport_4(), .button_0(1'b1),
  .spi_clk_0(spi_clk_0), .spi_mosi_0(spi_mosi_0), .spi_miso_0(ready16), .spi_cs_1(spi_cs_1),
  .spi_clk_1(spi_clk_1), .spi_mosi_1(spi_mosi_1), .spi_miso_1(1'b1),
  .uart_tx_0(), .uart_rx_0(1'b1), .load_count(8'd0), .reset(reset));

reg [6:0] x = 0;
reg [5:0] y = 0;
wire [15:0] color16, color8;
lcd_ssd1331 ssd16(
  .clk(clk), .reset(reset), .spi_clk(spi_clk_0), .spi_mosi(spi_mosi_0), .dc(dc), .cs(cs),
  .reset_n(reset_n), .ready(ready16), .pix_clk(pix_clk), .vblank(vblank), .x(x), .y(y), .color(color16));
lcd_ssd1331 #(.COLOR_BITS (8)) ssd8(
  .clk(clk), .reset(reset), .spi_clk(spi_clk_0), .spi_mosi(spi_mosi_0), .dc(dc), .cs(cs),
  .reset_n(reset_n), .ready(ready8), .pix_clk(pix_clk), .vblank(vblank), .x(x), .y(y), .color(color8));

reg [1:0] row = 0;
reg [4:0] col = 0;
wire [7:0] char;
lcd_text text(
  .clk(clk), .reset(reset), .spi_clk(spi_clk_1), .spi_mosi(spi_mosi_1), .spi_cs(spi_cs_1),
  .row(row), .col(col), .char(char));

task put(input [5:0] a, input [7:0] d);
  begin
    @(negedge clk);
    address = a; data_in = d; enable = 1; write_enable = 1;
    @(negedge clk);
    enable = 0; write_enable = 0;
  end
endtask

// Wait until the busy bit of register a is 0.
task wait_spi(input [5:0] a);
  begin
    @(negedge clk);
    address = a; enable = 1;
    @(negedge clk);
    @(negedge clk);
    while (data_out[0]) @(negedge clk);
    enable = 0;
  end
endtask

integer divisor = 0;
function integer step_clocks(input integer d);
  step_clocks = d == 0 ? 1 : 2 << d;
endfunction

// PORT1 bits: 0 reset, 1 D/C, 2 CS.
reg pin_reset = 1, pin_dc = 0, pin_cs = 1;
task pins; put(6'h0a, { 5'd0, pin_cs, pin_dc, pin_reset }); endtask

task send0(input [7:0] d);
  begin
    put(6'h01, d);
    put(6'h03, 8'h02);
    wait_spi(6'h03);
  end
endtask

task send1(input [7:0] d);
  begin
    put(6'h0e, d);
    put(6'h10, 8'h02);
    wait_spi(6'h10);
  end
endtask

integer out, n, pix, shown;
reg [15:0] ops [0:262143];
reg [15:0] op;

task checkpoint;
  begin
    repeat (4) @(negedge clk);
    // One address in each pixel clock: the color comes 3 clocks later.
    for (n = 0; n < 8192 + 3; n = n + 1) begin
      @(negedge pix_clk);
      if (n >= 3) $fdisplay(out, "%04x %04x", color16, color8);
      { y, x } = n < 8192 ? n[12:0] : 13'd0;
    end
    for (n = 0; n < 128; n = n + 1) begin
      @(negedge clk);
      { row, col } = n[6:0];
      @(negedge clk);
      $fdisplay(out, "%02x", char);
    end
  end
endtask

// The color of the place 0, 0, and the two ready signals.
task peek;
  begin
    repeat (4) @(negedge clk);
    { y, x } = 0;
    repeat (4) @(negedge pix_clk);
    $fdisplay(out, "%04x %04x %b %b", color16, color8, ready16, ready8);
  end
endtask

// The start of a vertical blank, and its end. look = 1: ready must change at the start.
task blank(input look);
  begin
    @(negedge pix_clk) vblank = 1;
    repeat (6) @(negedge clk);
    if (look) $fdisplay(out, "%b", ready16);
    @(negedge pix_clk) vblank = 0;
    repeat (6) @(negedge clk);
  end
endtask

integer i;
initial begin
  bus.spi_0.div_count = 0;
  bus.spi_1.div_count = 0;
  $readmemh("ops.hex", ops);
  out = $fopen("out.txt", "w");
  repeat (4) @(negedge clk);
  reset = 0;
  put(6'h05, 0);
  put(6'h12, 0);
  put(6'h11, 1);
  pins;
  repeat (600) @(negedge clk);
  i = 0;
  op = ops[0];
  while (op[15:8] != 8'h0f) begin
    case (op[15:8])
      8'h00, 8'h01: begin                      // command, data: CS low around the byte
        pin_dc = op[8]; pin_cs = 0; pins;
        send0(op[7:0]);
        pin_cs = 1; pins;
      end
      8'h02: begin pin_cs = 1; pins; send0(op[7:0]); end
      8'h03: begin
        pin_reset = 0; pins;
        repeat (4) @(negedge clk);
        pin_reset = 1; pins;
      end
      8'h04: begin
        divisor = op[2:0];
        put(6'h05, op[2:0]);
        put(6'h12, op[2:0]);
        repeat (600) @(negedge clk);
      end
      8'h05: checkpoint;
      8'h06: begin pin_dc = 1; pin_cs = 0; pins; send0(op[7:0]); end
      8'h07: begin                             // CS goes high in the middle of a byte
        pin_dc = 1; pin_cs = 0; pins;
        put(6'h01, op[7:0]);
        put(6'h03, 8'h02);
        repeat (6 * step_clocks(divisor)) @(negedge clk);
        pin_cs = 1; pins;
        wait_spi(6'h03);
      end
      8'h08: begin put(6'h11, 0); send1(op[7:0]); put(6'h11, 1); end
      8'h09: begin put(6'h11, 1); send1(op[7:0]); end
      8'h0a: begin
        put(6'h11, 0);
        put(6'h0e, op[7:0]);
        put(6'h10, 8'h02);
        repeat (6 * step_clocks(divisor)) @(negedge clk);
        put(6'h11, 1);
        wait_spi(6'h10);
      end
      8'h0b: begin
        @(negedge clk) reset = 1;
        @(negedge clk) reset = 0;
      end
      8'h0c: begin pin_dc = 0; pin_cs = 0; pins; send0(op[7:0]); end
      8'h0d: begin                             // CS high for a moment in a byte
        pin_dc = 1; pin_cs = 0; pins;
        put(6'h01, op[7:0]);
        put(6'h03, 8'h02);
        repeat (6 * step_clocks(divisor)) @(negedge clk);
        pin_cs = 1; pins;
        pin_cs = 0; pins;
        wait_spi(6'h03);
        pin_cs = 1; pins;
      end
      8'h0e: begin
        put(6'h11, 0);
        put(6'h0e, op[7:0]);
        put(6'h10, 8'h02);
        repeat (6 * step_clocks(divisor)) @(negedge clk);
        put(6'h11, 1);
        put(6'h11, 0);
        wait_spi(6'h10);
        put(6'h11, 1);
      end
      8'h10: blank(1);
      8'h11: begin                             // CS high: what does the program receive?
        pin_cs = 1; pins;
        send0(op[7:0]);
        put(6'h04, 0);                         // a write to this address does nothing
        @(negedge clk) enable = 1;
        address = 6'h04;
        @(negedge clk);
        @(negedge clk);
        $fdisplay(out, "%02x", data_out);
        enable = 0;
      end
      8'h12: begin                             // the next byte is data, and the vertical blank
        pin_dc = 1; pin_cs = 0; pins;          // starts op[7:0] clocks after its start
        i = i + 1;
        fork
          send0(ops[i][7:0]);
          begin
            repeat (op[7:0]) @(negedge clk);
            blank(0);
          end
        join
        pin_cs = 1; pins;
      end
      8'h13: peek;
      8'h14: begin                             // only the color of the place 0, 0
        repeat (4) @(negedge clk);
        { y, x } = 0;
        repeat (4) @(negedge pix_clk);
        $fdisplay(out, "%04x", color16);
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
