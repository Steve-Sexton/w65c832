// ram: any address, any data, any order of reads and writes.
`ANYCONST(12, f_a)                          // any address: the proof holds for all 4096
reg f_has = 0, f_read = 0, f_pw = 0;
reg [7:0] f_v, f_pout;
wire s_has = f_has, s_read = f_read;        // for fv_bus_ram.vh
always @(posedge clk) begin
  if (write_enable && address == f_a) begin f_v <= data_in; f_has <= 1; end
  f_read <= !write_enable && address == f_a && f_has;
  f_pw <= write_enable; f_pout <= data_out;
end
`ALWAYS(clk) begin
  // f_v is the last value written to f_a, whatever was written elsewhere.
  if (f_read) `PROVE(P_ram_read_gives_last_write, data_out == f_v)
  if (f_pw) `PROVE(P_ram_output_holds_in_write, data_out === f_pout)
  if (f_has) `LINK(L_ram_cell, memory[f_a] == f_v)
  `COVER(ram_read_back, f_read)
end
