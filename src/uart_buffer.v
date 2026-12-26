// W65C832 FPGA Soft Processor
// License: MIT
//
// Bytes that wait for the serial port (uart.v). peripherals.v uses it when the define
// UART_BUFFER is set. Its value is SIZE.
//
//   write   one clock for each byte. A byte that comes while full is 1 is lost
//   full    there is no room for a byte
//   empty   no byte waits here. The last one can still be on the line
//   strobe  out has the oldest byte. uart.v takes it in a clock with busy = 0. Then busy
//           must be 1 in the next clock
//
// With the usual sizes this is one block RAM: one port writes and one port reads. The two
// addresses are equal only while no byte waits, and then nobody uses the byte that was read.
module uart_buffer
#(
  parameter SIZE = 2048         // bytes: a power of 2, 2 or more
)
(
  input            clk,
  input            write,
  input      [7:0] data,
  output           full,
  output           empty,
  input            busy,
  output           strobe,
  output reg [7:0] out
);

localparam BITS = $clog2(SIZE);

// Bytes that came and bytes that went. One bit more than an address needs, so a full
// buffer is not equal to an empty one.
reg [BITS:0] count_in  = 0;
reg [BITS:0] count_out = 0;
reg [BITS:0] count_ready = 0;   // the memory can give these bytes: one clock behind count_in

(* no_rw_check *) reg [7:0] memory [0:SIZE-1];

assign full   = count_in == { ~count_out[BITS], count_out[BITS-1:0] };
assign empty  = count_in == count_out;
assign strobe = count_ready != count_out;

always @(posedge clk) begin
  if (write && !full) memory[count_in[BITS-1:0]] <= data;
  out <= memory[count_out[BITS-1:0]];
end

always @(posedge clk) begin
  if (write && !full) count_in <= count_in + 1'b1;
  count_ready <= count_in;
  if (strobe && !busy) count_out <= count_out + 1'b1;
end

endmodule
