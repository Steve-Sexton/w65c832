// memory_bus: the memory map of README.md, for all 2^24 addresses.
//   0x000000-0x003fff RAM, 0x004000-0x007fff ROM, 0x008000-0x00bfff I/O,
//   all from 0x00c000 up: SD card.
// RAM and ROM get the early signals. All others, and the choice of the read data, use
// address: the data belongs to it. A CPU waits only where bus_fast is 0.
// The four targets are models with any output (models.v). run.py turns the
// SEE lines (width, signal) into wires: ram_0.address is ram_0_address.
//SEE 1 ram_0.write_enable 1 peripherals_0.write_enable 1 peripherals_0.enable 1 sd_card_0.enable
//SEE 12 ram_0.address 12 rom_0.address 6 peripherals_0.address 24 sd_card_0.address
//SEE 8 ram_0.data_in 8 peripherals_0.data_in 8 ram_0.data_out 8 rom_0.data_out 8 peripherals_0.data_out
//SEE 8 sd_card_0.data_out 1 sd_card_0.busy 1 peripherals_0.reset 1 sd_card_0.reset 8 peripherals_0.load_count
//SEE 8 sd_card_0.load_count 4 sd_card_0.pins 1 sd_card_0.spi_di 13 peripherals_0.pins 4 peripherals_0.in
//SEE 1 rom_0.file_ok 1 peripherals_0.param_ok 1 sd_card_0.param_ok
`ifdef SD_SECTORS
wire f_read_card = !write_enable;             // a write to the card does nothing
`else
wire f_read_card = 1;
`endif
localparam RAM = 0, ROM = 1, IO = 2, SD = 3;
wire [1:0] f_to = address <= 24'h003fff ? RAM : address <= 24'h007fff ? ROM : address <= 24'h00bfff ? IO : SD;
wire f_wr = bus_enable && write_enable;

`ALWAYS(raw_clk) begin
  if (write_enable) `ASSUME(A_bus_write_only_in_access, bus_enable)
  // who gets the access
  `PROVE(P_map_ram_write, ram_0_write_enable == (early_write && early_address <= 24'h003fff))
  `PROVE(P_map_io_write, peripherals_0_write_enable == (f_wr && f_to == IO))
  `PROVE(P_map_io_enable, peripherals_0_enable == (bus_enable && f_to == IO))
  `PROVE(P_map_sd_enable, sd_card_0_enable == (bus_enable && f_to == SD && f_read_card))
  // what it gets
  `PROVE(P_map_addresses, ram_0_address == early_address % 4096 && rom_0_address == early_address % 4096 &&
         peripherals_0_address == address % 64 && sd_card_0_address == address)
  `PROVE(P_map_write_data, ram_0_data_in == early_data_in && peripherals_0_data_in == data_in)
  // what the CPU gets
  `PROVE(P_map_fast, bus_fast == (f_to == RAM || f_to == ROM))
  `PROVE(P_map_read_data, data_out == (f_to == RAM ? ram_0_data_out : f_to == ROM ? rom_0_data_out :
                                       f_to == IO ? peripherals_0_data_out : sd_card_0_data_out))
  `PROVE(P_map_halt_only_for_sd, bus_halt == (bus_enable && f_to == SD && f_read_card && sd_card_0_busy))
  // wires, pins and parameters
  `PROVE(P_map_reset, peripherals_0_reset == reset && sd_card_0_reset == reset)
  `PROVE(P_map_load_count, peripherals_0_load_count == sd_card_0_load_count)
  `PROVE(P_map_sd_pins, { sd_card_cs, sd_card_clk, sd_card_di } == sd_card_0_pins [2:0] && sd_card_0_spi_di == sd_card_do)
  `PROVE(P_map_io_pins, peripherals_0_pins == { spi_cs_1, speaker_p, speaker_m, ioport_0, ioport_1, ioport_2,
         ioport_3, ioport_4, spi_clk_0, spi_mosi_0, spi_clk_1, spi_mosi_1, uart_tx_0 } &&
         peripherals_0_in == { button_0, spi_miso_0, spi_miso_1, uart_rx_0 })
  `PROVE(P_map_parameters, rom_0_file_ok && peripherals_0_param_ok && sd_card_0_param_ok)
  `COVER(map_ram, f_wr && f_to == RAM)
  `COVER(map_ram_early, early_write && early_address <= 24'h003fff && f_to != RAM)
  `COVER(map_rom, f_wr && f_to == ROM)
  `COVER(map_io, f_wr && f_to == IO)
  `COVER(map_sd, f_wr && f_to == SD)
  `COVER(map_halt, bus_halt)
  `COVER(map_write_while_busy, f_wr && f_to == SD && sd_card_0_busy)
end
