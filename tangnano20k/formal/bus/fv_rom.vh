// rom: for any content, the byte at the address is there one clock later, and
// no input changes the content. The runner compares all 4096 bytes with the
// file in simulation: rom has no other state, so that is the full proof of the
// file part.
`ANYCONST(12, f_a)
reg f_read = 0, f_started = 0;
reg [7:0] f_first;                          // content of f_a at the start
always @(posedge clk) begin
  f_read <= address == f_a;
  f_started <= 1;
  if (!f_started) f_first <= memory[f_a];
end
`ALWAYS(clk) begin
  if (f_read) `PROVE(P_rom_read, data_out == f_first)
  if (f_started) `LINK(L_rom_cell, memory[f_a] == f_first)
  `COVER(rom_read, f_read)
end
