// memory_bus with the real ram.v, driven like the CPU does it: a read of any
// RAM or ROM address gives the right byte in the clock in which the CPU takes it.
// That is the first one (bus_fast). Only writes to 0x000000-0x003fff change RAM. RAM and ROM repeat every 4096 bytes.
//SEE 12 ram_0.f_a 1 ram_0.s_has 8 ram_0.f_v 1 ram_0.s_read 12 rom_0.f_a 8 rom_0.f_byte
wire f_step, f_first;
`ANYRARE(10, f_restart, raw_clk)
bus_rules f_rules (.clk(raw_clk), .restart(f_restart), .reset(reset), .enable(bus_enable), .write_enable(write_enable), .halt(bus_halt), .fast(bus_fast),
                   .address(address), .data(data_in), .step(f_step), .first(f_first), .stopped(), .init());
early_rules f_early (.clk(raw_clk), .enable(bus_enable), .write_enable(write_enable), .early_write(early_write), .address(address),
                     .early_address(early_address), .data(data_in), .early_data(early_data_in));
wire [11:0] f_a = ram_0_f_a;     // any address, chosen in fv_ram.vh
reg f_has = 0;
reg [7:0] f_v;
reg f_ram_wrote = 0;
wire f_at = address[11:0] == f_a;
wire f_ram_write = f_first && write_enable && address <= 24'h003fff;   // as the CPU sees it: once for each access
always @(posedge raw_clk) begin
  if (f_ram_write && f_at) begin f_v <= data_in; f_has <= 1; end
  f_ram_wrote <= ram_write_enable;
end
wire f_end = bus_enable && !write_enable && f_step;              // the CPU takes the data now
// A write is in the RAM from the first clock of the access on; f_v has it at the end of this clock.
wire f_open = f_ram_write && f_at;
`ALWAYS(raw_clk) begin
  if (f_end && f_at && f_has && address <= 24'h003fff) `PROVE(P_bus_ram_read, data_out == f_v)
  if (f_end && address >= 24'h004000 && address <= 24'h007fff && address[11:0] == rom_0_f_a)
    `PROVE(P_bus_rom_read, data_out == rom_0_f_byte)
  // Each write access writes the RAM on one edge, the one that starts it. Nothing else writes it.
  `PROVE(P_bus_ram_write_once, f_ram_wrote == f_ram_write)
  if (f_end && address <= 24'h00bfff) `PROVE(P_bus_no_halt_below_sd, !bus_halt)
  if (f_open) `LINK(L_busram_open, ram_0_s_has && ram_0_f_v == data_in)
  else if (f_has) `LINK(L_busram_cell, ram_0_s_has && ram_0_f_v == f_v)
  if (f_has) `LINK(L_busram_has, ram_0_s_has)
  if (f_end && f_at && f_has) `LINK(L_busram_read, ram_0_s_read)
  `COVER(bus_ram_read_back, f_end && f_at && f_has && address <= 24'h003fff)
  `COVER(bus_ram_read_in_first_clock, f_end && f_first && f_at && f_has && address <= 24'h003fff)
  `COVER(bus_rom_read, f_end && address >= 24'h004000 && address <= 24'h007fff && address[11:0] == rom_0_f_a)
end
