// W65C832 FPGA Soft Processor
//  Author: Michael Kohn
//   Email: mike@mikekohn.net
//     Web: https://www.mikekohn.net/
//   Board: iceFUN iCE40 HX8K
// License: MIT
//
// Copyright 2024-2025 by Michael Kohn

module peripherals
#(
  parameter CLOCK = 12000000,       // raw_clk in Hz, 12 MHz or more
  parameter UART_CLKS_PER_BIT = 1250,
  parameter MATH_HALT_REGISTER = 0  // see HALT_REGISTER in math_unit.v
)
(
  input enable,
  input  [5:0] address,
  input  [7:0] data_in,
  output reg [7:0] data_out,
  input write_enable,
  input clk,
  input raw_clk,
  output speaker_p,
  output speaker_m,
  output ioport_0,
  output ioport_1,
  output ioport_2,
  output ioport_3,
  output ioport_4,
  input button_0,
  output spi_clk_0,
  output spi_mosi_0,
  input  spi_miso_0,
  output reg spi_cs_1,
  output spi_clk_1,
  output spi_mosi_1,
  input  spi_miso_1,
  output uart_tx_0,
  input  uart_rx_0,
  input [7:0] load_count,
`ifdef RGB_LED
  output [23:0] rgb,   // color LED: red 23:16, green 15:8, blue 7:0
`endif
`ifdef MATH_UNIT
  output math_halt,    // 1 = the CPU must wait: it uses the math unit, and the unit still works
  output math_irq,     // interrupt request of the math unit, a level
`endif
  input reset
);

reg [7:0] storage [3:0];

reg [15:0] speaker_value_high;
reg [15:0] speaker_value_curr;
reg [7:0]  buttons;

reg speaker_toggle;
reg speaker_value_p;
reg speaker_value_m;
assign speaker_p = speaker_value_p;
assign speaker_m = speaker_value_m;

reg [7:0] ioport_a = 0;
assign ioport_0 = ioport_a[0];
reg [7:0] ioport_b = 0;
assign ioport_1 = ioport_b[0];
assign ioport_2 = ioport_b[1];
assign ioport_3 = ioport_b[2];
assign ioport_4 = ioport_b[3];

`ifdef RGB_LED
// Color LED registers 0x8014 (red), 0x8015 (green) and 0x8016 (blue).
reg [23:0] rgb_value = 0;
assign rgb = rgb_value;
`endif

// SPI 0.
wire [7:0] spi_rx_buffer_0;
reg  [7:0] spi_tx_buffer_0;
wire spi_busy_0;
reg spi_start_0 = 0;
reg [2:0] spi_divisor_0 = 0;

// SPI 1.
wire [7:0] spi_rx_buffer_1;
reg  [7:0] spi_tx_buffer_1;
wire spi_busy_1;
reg spi_start_1 = 0;
reg [2:0] spi_divisor_1 = 0;

// UART 0.
wire tx_busy;
`ifdef UART_BUFFER
// Bytes to send wait in a buffer of UART_BUFFER bytes. A write to 0x800b can last more
// than one clock: only the first one puts the byte in.
wire tx_strobe;
wire [7:0] tx_data;
wire tx_full;
wire tx_empty;
wire tx_write = write_enable && address == 6'hb;
reg  tx_write_last = 0;
always @(posedge raw_clk) tx_write_last <= tx_write;

uart_buffer #(.SIZE (`UART_BUFFER)) uart_buffer_0
(
  .clk    (raw_clk),
  .write  (tx_write && !tx_write_last),
  .data   (data_in),
  .full   (tx_full),
  .empty  (tx_empty),
  .busy   (tx_busy),
  .strobe (tx_strobe),
  .out    (tx_data)
);
`else
reg  tx_strobe = 0;
reg  [7:0] tx_data;
`endif
wire [7:0] rx_data;
wire rx_ready;
// Reading 0x800c clears rx_ready on the raw_clk that puts the byte in data_out:
// the first of the two in a read. A byte that comes at that edge or later stays.
wire rx_read = enable && !write_enable && address == 6'hc;
reg  rx_read_last = 0;
wire rx_ready_clear = rx_read && !rx_read_last;
always @(posedge raw_clk) rx_read_last <= rx_read;

`ifdef MULTIPLIER
// Registers 0x8020 to 0x802f.
wire multiplier_select = address[5:4] == 2'd2;
wire [7:0] multiplier_data_out;

multiplier multiplier_0
(
  .clk      (raw_clk),
  .reset    (reset),
  .write    (write_enable && multiplier_select),
  .address  (address[3:0]),
  .data_in  (data_in),
  .data_out (multiplier_data_out)
);
`endif

`ifdef MATH_UNIT
// Registers 0x8030 to 0x803f. The unit gives its byte in the same clock, and data_out takes it at
// each clock of the access. So it has the right byte in the first clock without math_halt.
wire math_select = address[5:4] == 2'd3;
wire [7:0] math_data_out;

math_unit #(.HALT_REGISTER (MATH_HALT_REGISTER)) math_unit_0
(
  .clk          (raw_clk),
  .reset        (reset),
  .enable       (enable && math_select),
  .write_enable (write_enable),
  .address      (address[3:0]),
  .data_in      (data_in),
  .data_out     (math_data_out),
  .halt         (math_halt),
  .irq          (math_irq)
);
`endif

always @(button_0) begin
  buttons = { 7'b0, ~button_0 };
end

// The periods of the notes are for 12 MHz. On a faster raw_clk the tone counts
// only 12 of each CLOCK / 1 MHz clocks, spread evenly.
wire tone_step;
generate
  if (CLOCK <= 12000000) begin : tone_each_clock
    assign tone_step = 1;
  end else begin : tone_divider
    localparam KHZ = CLOCK / 1000;
    reg [$clog2(KHZ)-1:0] phase = 0;
    assign tone_step = phase < 12000;
    always @(posedge raw_clk)
      phase <= tone_step ? phase + (KHZ - 12000) : phase - 12000;
  end
endgenerate

always @(posedge raw_clk) begin
  if (speaker_value_high == 16'b0) begin
    speaker_value_curr <= 0;
    speaker_value_p <= 0;
    speaker_value_m <= 0;
  end else if (tone_step) begin
    speaker_value_curr <= speaker_value_curr + 1'b1;

    // speaker_value_high is a full period, and the pin changes twice in it.
    // The counter can be past the limit already after a change to a higher note.
    if (speaker_value_curr >= speaker_value_high[15:1]) begin
      speaker_value_curr <= 0;
      speaker_toggle <= ~speaker_toggle;

      speaker_value_p <= speaker_toggle;
      speaker_value_m <= ~speaker_toggle;
    end
  end
end

always @(posedge raw_clk) begin
  if (reset) speaker_value_high <= 0;

  if (write_enable) begin
    case (address[5:0])
      5'h1: spi_tx_buffer_0[7:0]  <= data_in;
      5'h3: if (data_in[1] == 1) spi_start_0 <= 1;
      5'h5: spi_divisor_0 <= data_in;
      8: ioport_a <= data_in;
      9:
        begin
          case (data_in)
            60: speaker_value_high <= 45866; // C4  261.63
            61: speaker_value_high <= 43293; // C#4 277.18
            62: speaker_value_high <= 40863; // D4 293.66
            63: speaker_value_high <= 38569; // D#4 311.13
            64: speaker_value_high <= 36404; // E4 329.63
            65: speaker_value_high <= 34361; // F4 349.23
            66: speaker_value_high <= 32433; // F#4 369.99
            67: speaker_value_high <= 30612; // G4 392.00
            68: speaker_value_high <= 28894; // G#4 415.30
            69: speaker_value_high <= 27272; // A4  440.00
            70: speaker_value_high <= 25742; // A#4 466.16
            71: speaker_value_high <= 24297; // B4 493.88
            72: speaker_value_high <= 22933; // C5 523.25
            73: speaker_value_high <= 21646; // C#5 554.37
            74: speaker_value_high <= 20431; // D5 587.33
            75: speaker_value_high <= 19284; // D#5 622.25
            76: speaker_value_high <= 18202; // E5 659.26
            77: speaker_value_high <= 17180; // F5 698.46
            78: speaker_value_high <= 16216; // F#5 739.99
            79: speaker_value_high <= 15306; // G5 783.99
            80: speaker_value_high <= 14447; // G#5 830.61
            81: speaker_value_high <= 13636; // A5 880.00
            82: speaker_value_high <= 12870; // A#5 932.33
            83: speaker_value_high <= 12148; // B5 987.77
            84: speaker_value_high <= 11466; // C6 1046.50
            85: speaker_value_high <= 10823; // C#6 1108.73
            86: speaker_value_high <= 10215; // D6 1174.66
            87: speaker_value_high <= 9642;  // D#6 1244.51
            88: speaker_value_high <= 9101;  // E6 1318.51
            89: speaker_value_high <= 8590;  // F6 1396.91
            90: speaker_value_high <= 8108;  // F#6 1479.98
            91: speaker_value_high <= 7653;  // G6 1567.98
            92: speaker_value_high <= 7223;  // G#6 1661.22
            93: speaker_value_high <= 6818;  // A6 1760.00
            94: speaker_value_high <= 6435;  // A#6 1864.66
            95: speaker_value_high <= 6074;  // B6 1975.53
            96: speaker_value_high <= 5733;  // C7 2093.00
            default: speaker_value_high <= 0;
          endcase
        end
      5'ha: ioport_b <= data_in;
`ifndef UART_BUFFER
      5'hb: begin tx_data <= data_in; tx_strobe <= 1; end
`endif
      5'he: spi_tx_buffer_1[7:0] <= data_in;
      5'h10: if (data_in[1] == 1) spi_start_1 <= 1;
      5'h11: spi_cs_1 <= data_in;
      5'h12: spi_divisor_1 <= data_in;
    endcase
  end else begin
    if (spi_start_0 && spi_busy_0) spi_start_0 <= 0;
    if (spi_start_1 && spi_busy_1) spi_start_1 <= 0;
`ifndef UART_BUFFER
    if (tx_strobe && tx_busy) tx_strobe <= 0;
`endif

    if (enable) begin
      case (address[5:0])
        6'h0: data_out <= buttons;
        6'h1: data_out <= spi_tx_buffer_0[7:0];
        6'h3: data_out <= { 1'b0, spi_busy_0 || spi_start_0 };
        6'h4: data_out <= spi_rx_buffer_0;
        6'h5: data_out <= spi_divisor_0;
        6'h8: data_out <= ioport_a;
        6'ha: data_out <= ioport_b;
        6'hc: data_out <= rx_data;
`ifdef UART_BUFFER
        6'hd: data_out <= { tx_busy || !tx_empty, rx_ready, tx_full };
`else
        6'hd: data_out <= { rx_ready, tx_busy };
`endif
        6'he: data_out <= spi_tx_buffer_1[7:0];
        6'hf: data_out <= spi_rx_buffer_1[7:0];
        6'h10: data_out <= { 1'b0, spi_busy_1 || spi_start_1 };
        6'h11: data_out <= spi_cs_1;
        6'h12: data_out <= spi_divisor_1;
        6'h13: data_out <= load_count;
`ifdef RGB_LED
        6'h14: data_out <= rgb_value[23:16];
        6'h15: data_out <= rgb_value[15:8];
        6'h16: data_out <= rgb_value[7:0];
`endif
      endcase
`ifdef MULTIPLIER
      if (multiplier_select) data_out <= multiplier_data_out;
`endif
`ifdef MATH_UNIT
      if (math_select) data_out <= math_data_out;
`endif
    end
  end
end

`ifdef RGB_LED
// Writes to the color LED registers. Reset wins over a write: the CPU can keep
// write_enable while it is in reset.
always @(posedge raw_clk)
  if (reset)
    rgb_value <= 0;
  else if (write_enable)
    case (address[5:0])
      6'h14: rgb_value[23:16] <= data_in;
      6'h15: rgb_value[15:8]  <= data_in;
      6'h16: rgb_value[7:0]   <= data_in;
    endcase
`endif

spi spi_0
(
  .raw_clk  (raw_clk),
  .divisor  (spi_divisor_0),
  .start    (spi_start_0),
  .data_tx  (spi_tx_buffer_0),
  .data_rx  (spi_rx_buffer_0),
  .busy     (spi_busy_0),
  .sclk     (spi_clk_0),
  .mosi     (spi_mosi_0),
  .miso     (spi_miso_0)
);

spi spi_1
(
  .raw_clk  (raw_clk),
  .divisor  (spi_divisor_1),
  .start    (spi_start_1),
  .data_tx  (spi_tx_buffer_1),
  .data_rx  (spi_rx_buffer_1),
  .busy     (spi_busy_1),
  .sclk     (spi_clk_1),
  .mosi     (spi_mosi_1),
  .miso     (spi_miso_1)
);

uart #(.CLKS_PER_BIT (UART_CLKS_PER_BIT)) uart_0
(
  .raw_clk        (raw_clk),
  .tx_data        (tx_data),
  .tx_strobe      (tx_strobe),
  .tx_busy        (tx_busy),
  .tx_pin         (uart_tx_0),
  .rx_data        (rx_data),
  .rx_ready       (rx_ready),
  .rx_ready_clear (rx_ready_clear),
  .rx_pin         (uart_rx_0)
);

endmodule

