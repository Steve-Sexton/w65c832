// RAM for the Klaus test: src/ram.v with 16 KB in place of 4 KB, and with the program inside.
// The clocks are the same. run.py gives it 14 address bits in a copy of memory_bus.v.
module ram
(
  input  [13:0] address,
  input  [7:0] data_in,
  output reg [7:0] data_out,
  input write_enable,
  input clk
);

reg [7:0] memory [16383:0];
initial $readmemh("ram.txt", memory);

always @(posedge clk) begin
  if (write_enable) begin
    memory[address] <= data_in;
  end else
    data_out <= memory[address];
end

endmodule
