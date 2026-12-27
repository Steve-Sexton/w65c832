// Takes the place of ../src/memory_bus.v in the monitor design (same module name and
// ports, plus a second port for the monitor).
//
//   0x000000 to 0x003FFF  RAM, 8 KB, repeated 2 times
//   0x004000 to 0x007FFF  program, 16 KB. The CPU cannot write it
//   0x008000 to 0x00BFFF  peripherals, as in the system design
//   0x00C000 to 0x00FFFF  program and vectors, 16 KB. The CPU cannot write it
//   0x010000 to 0xFFFFFF  SD card, as in the system design
//
// The block RAM takes the address of the CPU one clock early, as in memory_bus.v, so the
// CPU does not wait for it (bus_fast).
//
// The second port (dbg_*) reaches only the block RAM. It has no wire to the
// peripherals or the SD card, so it cannot change them. It can also write the program.
// dbg_data_out comes one clock after the address. It is not valid when early_write was 1
// in the clock of the address: the CPU wrote memory on the same edge.
//
// The memory is 20 blocks of 2 KB, each one byte wide (see the README about 1 bit wide
// blocks). The files are <ROM_FILE>_<block>.txt, block 08 to 15 and 24 to 31.
module memory_bus
#(
  parameter ROM_FILE = "build/monitor_demo",
  parameter UART_CLKS_PER_BIT = 234
)
(
  input [23:0] address,
  input  [7:0] data_in,
  output [7:0] data_out,
  input  bus_enable,
  input  write_enable,
  output bus_halt,
  input [23:0] early_address,
  input  [7:0] early_data_in,
  input  early_write,
  output bus_fast,
  input  clk,
  input  raw_clk,
  output speaker_p,
  output speaker_m,
  output ioport_0,
  output ioport_1,
  output ioport_2,
  output ioport_3,
  output ioport_4,
  input  button_0,
  output spi_clk_0,
  output spi_mosi_0,
  input  spi_miso_0,
  output spi_cs_1,
  output spi_clk_1,
  output spi_mosi_1,
  input  spi_miso_1,
  output uart_tx_0,
  input  uart_rx_0,
  output sd_card_di,
  input  sd_card_do,
  output sd_card_clk,
  output sd_card_cs,
  output [23:0] rgb,
`ifdef MATH_UNIT
  output math_irq,
`endif
  input  [23:0] dbg_address,
  input  [7:0]  dbg_data_in,
  input         dbg_write,
  output [7:0]  dbg_data_out,
  input  reset
);

wire bank_0 = address[23:16] == 0;
wire early_bank_0 = early_address[23:16] == 0;
wire is_io  = bank_0 && address[15:14] == 2;
wire is_sd  = !bank_0;
assign bus_fast = bank_0 && !is_io;

// Block number of an address: RAM ignores bit 13.
wire [4:0] block_a = { early_address[15:14], early_address[13] && early_address[15:14] != 0, early_address[12:11] };
wire [4:0] block_b = { dbg_address[15:14], dbg_address[13] && dbg_address[15:14] != 0, dbg_address[12:11] };
wire write_b = dbg_write && dbg_address[23:16] == 0;

wire [7:0] out_a [0:31];
wire [7:0] out_b [0:31];
reg [4:0] select_a = 0;
reg [4:0] select_b = 0;
always @(posedge raw_clk) begin
  select_a <= block_a;
  select_b <= block_b;
end

wire [7:0] io_data_out;
wire [7:0] sd_data_out;
wire [7:0] load_count;
wire sd_busy;
`ifdef MATH_UNIT
wire math_halt;
`endif
assign bus_halt = is_sd && bus_enable && sd_busy
`ifdef MATH_UNIT
  || math_halt      // the CPU uses the math unit, and the unit still works
`endif
  ;
assign data_out = is_sd ? sd_data_out : is_io ? io_data_out : out_a[select_a];
assign dbg_data_out = out_b[select_b];

genvar i;
generate
  for (i = 0; i < 32; i = i + 1) begin : blocks
    if (i < 4)
      monitor_ram ram_0(
        .clk       (raw_clk),
        .address_a (early_address[10:0]),
        .data_a    (early_data_in),
        .write_a   (early_write && early_bank_0 && block_a == i),
        .out_a     (out_a[i]),
        .address_b (dbg_address[10:0]),
        .data_b    (dbg_data_in),
        .write_b   (write_b && block_b == i),
        .out_b     (out_b[i])
      );
    else if ((i >= 8 && i < 16) || i >= 24)
      monitor_ram #(.FILE ({ ROM_FILE, "_", 8'd48 + i[7:0] / 8'd10, 8'd48 + i[7:0] % 8'd10, ".txt" })) ram_0(
        .clk       (raw_clk),
        .address_a (early_address[10:0]),
        .data_a    (8'd0),
        .write_a   (1'b0),
        .out_a     (out_a[i]),
        .address_b (dbg_address[10:0]),
        .data_b    (dbg_data_in),
        .write_b   (write_b && block_b == i),
        .out_b     (out_b[i])
      );
    else begin
      assign out_a[i] = 0;
      assign out_b[i] = 0;
    end
  end
endgenerate

peripherals #(.UART_CLKS_PER_BIT (UART_CLKS_PER_BIT)) peripherals_0(
  .enable       (is_io && bus_enable),
  .address      (address[5:0]),
  .data_in      (data_in),
  .data_out     (io_data_out),
  .write_enable (is_io && write_enable),
  .clk          (clk),
  .raw_clk      (raw_clk),
  .speaker_p    (speaker_p),
  .speaker_m    (speaker_m),
  .ioport_0     (ioport_0),
  .ioport_1     (ioport_1),
  .ioport_2     (ioport_2),
  .ioport_3     (ioport_3),
  .ioport_4     (ioport_4),
  .button_0     (button_0),
  .spi_clk_0    (spi_clk_0),
  .spi_mosi_0   (spi_mosi_0),
  .spi_miso_0   (spi_miso_0),
  .spi_cs_1     (spi_cs_1),
  .spi_clk_1    (spi_clk_1),
  .spi_mosi_1   (spi_mosi_1),
  .spi_miso_1   (spi_miso_1),
  .uart_tx_0    (uart_tx_0),
  .uart_rx_0    (uart_rx_0),
  .rgb          (rgb),
`ifdef MATH_UNIT
  .math_halt    (math_halt),
  .math_irq     (math_irq),
`endif
  .load_count   (load_count),
  .reset        (reset)
);

sd_card sd_card_0(
  .address    (address),
  .data_out   (sd_data_out),
  .busy       (sd_busy),
  .spi_cs     (sd_card_cs),
  .spi_clk    (sd_card_clk),
  .spi_do     (sd_card_di),
  .spi_di     (sd_card_do),
  .load_count (load_count),
  .enable     (is_sd && bus_enable),
  .clk        (raw_clk),
  .reset      (reset)
);

endmodule

// One block RAM, 2 KB, with two ports. Without no_rw_check yosys builds a memory with
// two write ports from flip-flops. The attribute means: when one port writes, the other
// port must not use the byte that it reads in the same clock.
module monitor_ram
#(
  parameter FILE = ""
)
(
  input             clk,
  input      [10:0] address_a,
  input       [7:0] data_a,
  input             write_a,
  output reg  [7:0] out_a,
  input      [10:0] address_b,
  input       [7:0] data_b,
  input             write_b,
  output reg  [7:0] out_b
);

(* no_rw_check *) reg [7:0] memory [0:2047];

integer n;
initial
  if (FILE != "") $readmemh(FILE, memory);
  else for (n = 0; n < 2048; n = n + 1) memory[n] = 0;

always @(posedge clk)
  if (write_a) memory[address_a] <= data_a;
  else out_a <= memory[address_a];

always @(posedge clk)
  if (write_b) memory[address_b] <= data_b;
  else out_b <= memory[address_b];

endmodule
