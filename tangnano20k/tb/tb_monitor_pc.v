// The PC tools on the real monitor design without the video (rtl/monitor_system.v). The
// bench is the serial cable, the vertical blank and the text memory. A second has 250,000
// clocks here, and 4 pictures.
//
// Commands on stdin, numbers in decimal:
//   1 n data..   send n bytes
//   2 n          wait until n bytes came in, at most LIMIT clocks for each, and print a line
//                with their number and the bytes (hex)
//   3 n          wait n clocks
//   4            print how many bytes wait
//   5 n          bit 0: S1 is down, bit 1: S2 is down
//   0            end
`timescale 1ns/1ps
module tb_monitor_pc;
parameter ROM_FILE = "demo";
localparam BIT = 4, UART = 35, SECOND = 250000, LIMIT = 100000;
reg clk = 0;
always #18.518 clk = ~clk;

wire pc_tx, tx, text_write, text_page, page_shown;
wire [12:0] text_address, screen_address;
wire [7:0] text_data;
reg [7:0] screen_data = 0;
reg vblank = 0;
reg [1:0] buttons = 0;
integer line = 0;
monitor_system #(.ROM_FILE (ROM_FILE), .TABLE_FILE ("monitor_table"), .DISASM_FILE ("disasm_table.hex"),
                 .CLOCK (SECOND), .UART_CLKS_PER_BIT (UART), .LINK_CLKS_PER_BIT (BIT)) dut(
  .clk(clk), .s1(buttons[0]), .s2(buttons[1]), .vblank(vblank), .text_write(text_write), .text_page(text_page), .page_shown(page_shown), .text_address(text_address),
  .text_data(text_data), .screen_address(screen_address), .screen_data(screen_data), .lcd_miso(1'b1), .ioport(), .rgb(),
  .uart_tx(tx), .uart_rx(pc_tx), .sd_clk(), .sd_cmd(), .sd_dat0(1'b1), .sd_dat3()
);
// The reset of the CPU takes 0.45 ms, as on the board.
always @(negedge clk) if (dut.cpu.state == 1 && dut.cpu.delay_loop > 111) dut.cpu.delay_loop = 111;
always @(posedge clk) begin
  line <= line == SECOND / 4 - 1 ? 0 : line + 1;
  vblank <= line < 5000;
end

// The pages at the start, and what the painter writes.
reg [7:0] text [0:8191];
wire [12:0] address = text_write ? text_address : screen_address;
wire [11:0] place;
screen_place screen_place_0(.page(text_write ? text_page : page_shown), .row(address[11:7]), .column(address[6:0]),
  .place(place));
initial begin
  $readmemh("monitor_text_0.hex", text, 0, 2047);
  $readmemh("monitor_text_1.hex", text, 2048, 4095);
  $readmemh("monitor_attr_0.hex", text, 4096, 6143);
  $readmemh("monitor_attr_1.hex", text, 6144, 8191);
end
always @(posedge clk) if (text_write) text[{ address[12], place }] <= text_data; else screen_data <= text[{ address[12], place }];

// ---- The PC ----
wire [7:0] got;
wire got_valid, idle;
reg [7:0] data = 0;
reg send = 0;
serial #(.BIT_CLKS (BIT)) serial_pc(.clk(clk), .rx(tx), .rx_data(got), .rx_valid(got_valid),
                                    .tx(pc_tx), .tx_data(data), .tx_start(send), .tx_idle(idle));
reg [7:0] buffer [0:65535];
reg [15:0] in = 0, out = 0;
always @(posedge clk) if (got_valid) begin buffer[in] <= got; in <= in + 1; end

integer command, number, i, value, waited, ok;
reg [15:0] last, waiting;
initial begin
  repeat (20) @(negedge clk);
  command = 1;
  while (command != 0) begin
    ok = $fscanf(32'h8000_0000, "%d", command);
    if (ok != 1) command = 0;
    if (command != 0 && command != 4) ok = $fscanf(32'h8000_0000, "%d", number);
    case (command)
      1:
        for (i = 0; i < number; i = i + 1) begin
          ok = $fscanf(32'h8000_0000, "%d", value);
          data = value; send = 1;
          @(negedge clk) send = 0;
          @(negedge clk);
          while (!idle) @(negedge clk);
        end
      2:
        begin
          waited = 0; last = in; waiting = in - out;
          while (waiting < number && waited < LIMIT) begin
            @(negedge clk);
            waited = in == last ? waited + 1 : 0;
            last = in;
            waiting = in - out;
          end
          last = waiting < number ? waiting : number;
          $write("%0d", last);
          for (i = 0; i < last; i = i + 1) begin $write(" %02x", buffer[out]); out = out + 1; end
          $write("\n");
          $fflush;
        end
      3: repeat (number) @(negedge clk);
      5: buttons = number;
      4: begin waiting = in - out; $write("%0d\n", waiting); $fflush; end
    endcase
  end
  $finish;
end
endmodule
