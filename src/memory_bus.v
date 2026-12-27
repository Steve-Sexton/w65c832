// W65C832 FPGA Soft Processor
//  Author: Michael Kohn
//   Email: mike@mikekohn.net
//     Web: https://www.mikekohn.net/
//   Board: iceFUN iCE40 HX8K
// License: MIT
//
// Copyright 2024-2025 by Michael Kohn

// The purpose of this module is to route reads and writes to the 4
// different memory banks. Originally the idea was to have ROM and RAM
// be SPI EEPROM (this may be changed in the future) so there would also
// need a "ready" signal that would pause the CPU until the data can be
// clocked in and out of of the SPI chips.
//
// RAM and ROM take the address one clock early: early_address is the value that
// address will have after this clock edge. So their data is there in the first
// clock of an access, and bus_fast = 1 tells the CPU not to wait. early_write is
// 1 for one clock only, on the edge that starts a write. The peripherals and the
// SD card use address, data_in, bus_enable and write_enable, which come from
// registers. All that selects data_out, and bus_fast, must use address too: it
// belongs to the data. The early signals here would make a logic loop.

module memory_bus
#(
  parameter ROM_FILE = "rom.txt",
  // raw_clk in Hz, for the SD card and the notes of the speaker. The define
  // RAW_CLK_HZ sets it. Without it the times are those for 12 MHz.
`ifdef RAW_CLK_HZ
  parameter CLOCK = `RAW_CLK_HZ,
`else
  parameter CLOCK = 12000000,
`endif
  // raw_clk / baud rate: 1250 is 9600 baud at 12 MHz.
  parameter UART_CLKS_PER_BIT = 1250
)
(
  input [23:0] address,
  input  [7:0] data_in,
  output reg [7:0] data_out,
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
  //output windbond_reset,
  //output windbond_wp,
  //output windbond_di,
  //input  windbond_do,
  //output windbond_clk,
  //output windbond_cs,
  output sd_card_di,
  input  sd_card_do,
  output sd_card_clk,
  output sd_card_cs,
  //output [15:0] debug,
`ifdef RGB_LED
  output [23:0] rgb,
`endif
`ifdef MATH_UNIT
  output math_irq,
`endif
  input  reset
);

wire [7:0] rom_data_out;
wire [7:0] ram_data_out;
wire [7:0] peripherals_data_out;
//wire [7:0] block_ram_data_out;
wire [7:0] flash_rom_data_out;

wire [7:0] load_count;

//reg [7:0] ram_data_in;
//reg [7:0] peripherals_data_in;

wire [1:0] bank;
wire [7:0] upper_page;
assign bank = address[15:14];
assign upper_page = address[23:16];

wire ram_write_enable;
wire peripherals_write_enable;
//wire block_ram_write_enable;
wire flash_rom_enable;

assign ram_write_enable         = early_address[23:14] == 0 && early_write;
assign peripherals_write_enable = (bank == 2 && upper_page == 0) && write_enable;
//assign block_ram_write_enable   = (bank == 3) && write_enable;

// RAM (bank 0) and ROM (bank 1).
assign bus_fast = upper_page == 0 && bank[1] == 0;

// FIXME: bus_enable really should be true here.
assign flash_rom_enable = (bank == 3 || upper_page != 0) && bus_enable;
//assign flash_rom_enable = (bank == 3 || upper_page != 0);

// FIXME: The RAM probably need an enable also.
wire peripherals_enable;
assign peripherals_enable = (bank == 2 && upper_page == 0) && bus_enable;

wire flash_rom_busy;
`ifdef MATH_UNIT
wire math_halt;
`endif
`ifdef SD_SECTORS
// The card is read only. With sd_cache.v a write to it does not load a sector.
assign bus_halt = flash_rom_enable && !write_enable && flash_rom_busy
`else
assign bus_halt = flash_rom_enable && flash_rom_busy
`endif
`ifdef MATH_UNIT
  || math_halt      // the CPU uses the math unit, and the unit still works
`endif
  ;

// Based on the selected bank of memory (address[14:13]) select if
// memory should read from ram.v, rom.v, peripherals.v.
//assign data_out = address[15] == 0 ?
//  (address[14] == 0 ? ram_data_out         : rom_data_out) :
//  (address[14] == 0 ? peripherals_data_out : flash_rom_data_out);

always @ * begin
  if (bank == 3 || upper_page != 0) begin
    data_out <= flash_rom_data_out;
  end else if (bank == 0) begin
    data_out <= ram_data_out;
  end else if (bank == 1) begin
    data_out <= rom_data_out;
  end else if (bank == 2) begin
    data_out <= peripherals_data_out;
  end else begin
    data_out <= 0;
  end
end

ram ram_0(
  .address      (early_address[11:0]),
  .data_in      (early_data_in),
  .data_out     (ram_data_out),
  .write_enable (ram_write_enable),
  .clk          (raw_clk)
);

rom #(.ROM_FILE (ROM_FILE)) rom_0(
  .address   (early_address[11:0]),
  .data_out  (rom_data_out),
  .clk   (raw_clk)
);

peripherals #(
  .CLOCK             (CLOCK),
`ifdef MATH_UNIT
  .MATH_HALT_REGISTER (1),
`endif
  .UART_CLKS_PER_BIT (UART_CLKS_PER_BIT)
) peripherals_0(
  .enable       (peripherals_enable),
  .address      (address[5:0]),
  .data_in      (data_in),
  .data_out     (peripherals_data_out),
  .write_enable (peripherals_write_enable),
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
`ifdef RGB_LED
  .rgb          (rgb),
`endif
`ifdef MATH_UNIT
  .math_halt    (math_halt),
  .math_irq     (math_irq),
`endif
  .load_count   (load_count),
  .reset        (reset)
);

/*
ram ram_1(
  .address      (address[11:0]),
  .data_in      (data_in),
  .data_out     (block_ram_data_out),
  .write_enable (block_ram_write_enable),
  .clk          (raw_clk)
);
*/

// The define SD_SECTORS sets the number of sectors in the buffer of the card
// reader: 2, 4, 8 ... Without it the reader holds one sector.
`ifdef SD_SECTORS
sd_cache #(.CLOCK (CLOCK), .SECTORS (`SD_SECTORS)) sd_card_0(
  .enable      (flash_rom_enable && !write_enable),
`else
sd_card #(.CLOCK (CLOCK)) sd_card_0(
  .enable      (flash_rom_enable),
`endif
  .address     (address[23:0]),
  .data_out    (flash_rom_data_out),
  .busy        (flash_rom_busy),
  .spi_cs      (sd_card_cs),
  .spi_clk     (sd_card_clk),
  .spi_do      (sd_card_di),
  .spi_di      (sd_card_do),
  //.debug       (debug),
  .load_count  (load_count),
  .clk         (raw_clk),
  .reset       (reset)
);

/*
flash_rom flash_rom_0(
  .address     (address[23:0]),
  .data_out    (flash_rom_data_out),
  .busy        (flash_rom_busy),
  .spi_cs      (windbond_cs),
  .spi_clk     (windbond_clk),
  .spi_do      (windbond_di),
  .spi_di      (windbond_do),
  .enable      (flash_rom_enable),
  .flash_reset (windbond_reset),
  .flash_wp    (windbond_wp),
  .clk         (raw_clk),
  .reset       (reset)
);
*/

endmodule

