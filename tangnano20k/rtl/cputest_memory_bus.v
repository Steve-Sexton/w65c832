// Takes the place of ../src/memory_bus.v in the CPU test build (same module
// name and ports). 64 KB of RAM with the timing of ram.v, plus a serial link
// to the PC (1 Mbaud, 8N1). The RAM takes the address one clock early, as in
// memory_bus.v, so the CPU never waits (bus_fast = 1). Address bits 23:16 are ignored for the data, but
// accesses outside bank 0 are counted.
//
// Commands (numbers are low byte first; a length of 0 means 65536):
//   'W' addr16 len16 data..   write RAM, answers 'K'      (only when stopped)
//   'R' addr16 len16          read RAM, answers the bytes (only when stopped)
//   'G' addr16                start the CPU at addr16, answers 'K'
//   'S'                       stop the CPU (hold it in reset), answers 'K'
//   'I'                       answers 10 bytes: run, lowest and highest
//                             address used since the last 'I' (16 bits each),
//                             accesses outside bank 0 (stops at 255), clocks
//   'P' mode                  1: CPU writes to 0xBFFC also set the interrupt
//                             lines (bit 0 IRQ, bit 1 NMI, 1 = request), as
//                             the interrupt test of Klaus Dormann needs. A
//                             write to 0xBFFD does the same, but after the
//                             number of clocks in 0xBFFE (low) and 0xBFFF.
//                             0: off. Answers 'K'
//   '?'                       answers 'V'
//   'L' red green blue        set the color LED, answers 'K'. Also while the
//                             CPU runs.
//
// The core starts at 0x4000 after reset. The first three reads there return
// JMP addr16 in place of the RAM. CPU writes are blocked until the first of
// those reads.
module memory_bus
#(
  parameter ROM_FILE = "",          // not used
  parameter UART_CLKS_PER_BIT = 27   // 1 Mbaud at 27 MHz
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
  output reg [23:0] rgb = 0,   // color LED: red, green, blue
  input  reset
);


assign bus_halt = 0;
assign bus_fast = 1;
assign { speaker_p, speaker_m, ioport_4 } = 0;
assign { spi_clk_0, spi_mosi_0, spi_cs_1, spi_clk_1, spi_mosi_1 } = 0;
assign { sd_card_di, sd_card_clk, sd_card_cs } = 0;

reg run = 0;
assign ioport_0 = run;

reg       feedback = 0;
reg [1:0] interrupts = 0;
reg       enable_before = 0;
wire      access = bus_enable && !enable_before; // one pulse for each access
assign ioport_2 = interrupts[0];
assign ioport_3 = interrupts[1];

wire [7:0] rx_data;
wire       rx_valid;
reg        tx_start = 0;
reg  [7:0] tx_data = 0;
wire       tx_idle;

serial #(.BIT_CLKS (UART_CLKS_PER_BIT)) serial_0(
  .clk(raw_clk), .rx(uart_rx_0), .rx_data(rx_data), .rx_valid(rx_valid),
  .tx(uart_tx_0), .tx_data(tx_data), .tx_start(tx_start), .tx_idle(tx_idle)
);

// Commands.
localparam C_IDLE = 0, C_ARGS = 1, C_WRITE = 2, C_READ_0 = 3, C_READ_1 = 4,
           C_READ_2 = 5, C_INFO = 6, C_GO = 7;
reg [2:0]  cstate = C_IDLE;
reg [7:0]  cmd = 0;
reg [2:0]  arg = 0;
reg [15:0] haddr = 0;
reg [15:0] hlen = 0;
reg [15:0] start = 0;
reg        hwrite = 0;
reg [7:0]  hdata = 0;
reg [79:0] info = 0;
reg [3:0]  info_count = 0;
reg        info_clear = 0;
assign ioport_1 = cstate != C_IDLE;

reg [15:0] low = 16'hffff;
reg [15:0] high = 0;
reg [7:0]  outside = 0;
reg [31:0] clocks = 0;
wire [7:0] ram_out;

always @(posedge raw_clk) begin
  tx_start   <= 0;
  hwrite     <= 0;
  info_clear <= 0;
  if (hwrite) haddr <= haddr + 1;

  case (cstate)
    C_IDLE:
      if (rx_valid) begin
        cmd <= rx_data;
        arg <= 0;
        case (rx_data)
          "W", "R", "G", "P", "L": cstate <= C_ARGS;
          "S": begin run <= 0; tx_data <= "K"; tx_start <= 1; end
          "?": begin tx_data <= "V"; tx_start <= 1; end
          "I":
            begin
              info       <= { clocks, outside, high, low, 7'b0, run };
              info_count <= 10;
              info_clear <= 1;
              cstate     <= C_INFO;
            end
        endcase
      end
    C_ARGS:
      if (rx_valid) begin
        arg <= arg + 1;
        if (cmd == "L") begin
          rgb <= { rgb[15:0], rx_data };
          if (arg == 2) begin
            tx_data  <= "K";
            tx_start <= 1;
            cstate   <= C_IDLE;
          end
        end else
          case (arg)
            0: haddr[7:0]  <= rx_data;
            1: haddr[15:8] <= rx_data;
            2: hlen[7:0]   <= rx_data;
            3: hlen[15:8]  <= rx_data;
          endcase
        if (cmd == "G" && arg == 1) cstate <= C_GO;
        if (cmd == "P") begin
          feedback <= rx_data[0];
          tx_data  <= "K";
          tx_start <= 1;
          cstate   <= C_IDLE;
        end
        if (arg == 3) cstate <= cmd == "W" ? C_WRITE : C_READ_0;
      end
    C_GO:
      begin
        start    <= haddr;
        run      <= 1;
        tx_data  <= "K";
        tx_start <= 1;
        cstate   <= C_IDLE;
      end
    C_WRITE:
      if (rx_valid) begin
        hdata  <= rx_data;
        hwrite <= 1;
        hlen   <= hlen - 1;
        if (hlen == 1) begin
          tx_data  <= "K";
          tx_start <= 1;
          cstate   <= C_IDLE;
        end
      end
    C_READ_0: cstate <= C_READ_1;       // the RAM reads haddr
    C_READ_1: if (tx_idle) cstate <= C_READ_2;
    C_READ_2:
      begin
        tx_data  <= ram_out;
        tx_start <= 1;
        haddr    <= haddr + 1;
        hlen     <= hlen - 1;
        cstate   <= hlen == 1 ? C_IDLE : C_READ_0;
      end
    C_INFO:
      if (tx_idle && !tx_start) begin
        tx_data    <= info[7:0];
        tx_start   <= 1;
        info       <= info >> 8;
        info_count <= info_count - 1;
        if (info_count == 1) cstate <= C_IDLE;
      end
  endcase
end

// Start address: JMP start in place of the first three bytes at 0x4000. The
// bytes come in the same clock as those of the RAM, so they use the early
// address too. The overlay ends in the clock in which the CPU takes the third
// byte: a program that starts at 0x4000 gets its own bytes after that.
reg       armed = 0;     // the CPU has started to fetch
reg       overlay = 1;
reg       overlay_out = 0;
reg [7:0] overlay_data = 0;
wire      in_overlay = overlay && early_address[23:2] == 22'h001000 && early_address[1:0] != 3;

always @(posedge raw_clk) begin
  if (!run) begin
    armed   <= 0;
    overlay <= 1;
  end else begin
    if (bus_enable && !write_enable && address == 24'h004000) armed <= 1;
    if (armed && bus_enable && address != 24'h004000 &&
        address != 24'h004001) overlay <= 0;
  end

  overlay_out <= in_overlay;
  case (early_address[1:0])
    0: overlay_data <= 8'h4c;
    1: overlay_data <= start[7:0];
    default: overlay_data <= start[15:8];
  endcase
end

// Activity seen by the PC.
always @(posedge raw_clk) begin
  if (!run || info_clear) begin
    low  <= 16'hffff;
    high <= 0;
  end else if (armed && bus_enable) begin
    if (address[15:0] < low)  low  <= address[15:0];
    if (address[15:0] > high) high <= address[15:0];
  end

  if (cstate == C_GO) begin
    outside <= 0;
    clocks  <= 0;
  end else if (run && armed) begin
    clocks <= clocks + 1;
    if (bus_enable && address[23:16] != 0 && outside != 8'hff) outside <= outside + 1;
  end
end

reg [15:0] delay = 0;
reg [15:0] delay_left = 0;
reg [1:0]  delayed = 0;
reg        waiting = 0;
wire       io_write = access && write_enable && armed && address[23:2] == 22'h002fff;

always @(posedge raw_clk) begin
  enable_before <= bus_enable;
  if (waiting) delay_left <= delay_left - 1;
  if (!run || !feedback) begin
    interrupts <= 0;
    waiting    <= 0;
  end else if (io_write)
    case (address[1:0])
      0: interrupts <= data_in[1:0];
      1: begin delayed <= data_in[1:0]; delay_left <= delay; waiting <= 1; end
      2: delay[7:0]  <= data_in;
      3: delay[15:8] <= data_in;
    endcase
  else if (waiting && delay_left == 0) begin
    interrupts <= interrupts | delayed;
    waiting    <= 0;
  end
end

// 64 KB RAM, one port. The PC has it while the CPU is stopped.
wire [15:0] ram_address = run ? early_address[15:0] : haddr;
wire [7:0]  ram_in      = run ? early_data_in : hdata;
wire        ram_write   = run ? (early_write && armed) : hwrite;

cputest_ram ram_0(
  .address      (ram_address),
  .data_in      (ram_in),
  .data_out     (ram_out),
  .write_enable (ram_write),
  .clk          (raw_clk)
);

assign data_out = overlay_out ? overlay_data : ram_out;

endmodule

// 64 KB as 32 blocks of 2 KB, each one byte wide. A plain 64K x 8 memory
// becomes 1 bit wide block RAMs, and those are not reliable on the Tang Nano
// 20K with these tools: some writes also change the byte at the address of the
// access before, when the two addresses differ only in bit 0 or 1
// (tools/board.py ram finds it).
module cputest_ram
(
  input  [15:0] address,
  input  [7:0] data_in,
  output [7:0] data_out,
  input write_enable,
  input clk
);

wire [7:0] block_out [31:0];
reg  [4:0] block = 0;
assign data_out = block_out[block];

always @(posedge clk)
  if (!write_enable) block <= address[15:11];

genvar i;
generate
  for (i = 0; i < 32; i = i + 1) begin : blocks
    cputest_ram_2k ram_2k(
      .address      (address[10:0]),
      .data_in      (data_in),
      .data_out     (block_out[i]),
      .write_enable (write_enable && address[15:11] == i),
      .clk          (clk)
    );
  end
endgenerate

endmodule

module cputest_ram_2k
(
  input  [10:0] address,
  input  [7:0] data_in,
  output reg [7:0] data_out,
  input write_enable,
  input clk
);

reg [7:0] memory [2047:0];

always @(posedge clk) begin
  if (write_enable)
    memory[address] <= data_in;
  else
    data_out <= memory[address];
end

endmodule
