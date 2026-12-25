// The second part of the painter: the line NEXT and the 8 lines of HISTORY. One
// disassembler (monitor_disasm.v) does the 9 lines one after the other, and its characters
// go directly to the text memory. This takes less than 600 clocks.
// Only the characters: their color is always the same, and it is already in the memory, as
// for the labels.
module monitor_lines
#(
  parameter NEXT_ROW = 12,         // as in tools/layout.py
  parameter HISTORY_ROW = 16
)
(
  input             clk,
  input             start,
  output reg        painting = 0,
  output reg        ready = 0,     // one clock, after the last line
  input      [23:0] address,       // NEXT: PBR and PC
  input      [9:0]  flags,
  output     [2:0]  index,         // to and from monitor_history.v
  input      [36:0] entry,
  output reg        request = 0,   // to and from monitor_disasm.v
  output     [1:0]  kind,
  output     [23:0] line_address,
  output     [9:0]  line_flags,
  input             done,
  input      [2:0]  length,
  input      [39:0] bytes,
  input      [4:0]  no_data,
  input             char_write,
  input      [4:0]  char_column,
  input      [7:0]  char,
  output reg        text_write = 0,
  output reg [12:0] text_address = 0,
  output reg [7:0]  text_data = 0
);

reg [3:0] line = 0;                // 0 = NEXT, 1 to 8 = HISTORY
reg [1:0] part = 0;                // 0 the address, 1 the instruction, 2 the bytes of NEXT
reg [3:0] place = 0;
wire is_next = line == 0;
assign index = line - 1;
assign { kind, line_flags, line_address } = is_next ? { 2'd1, flags, address } : entry[35:0];

// "00:4012" or "9D 00 00 00 00": which digit, separator or space.
wire [2:0]  byte_index = place < 3 ? 0 : place < 6 ? 1 : place < 9 ? 2 : place < 12 ? 3 : 4;
wire        gap = place == 2 || place == 5 || place == 8 || place == 11;
wire        second = place == 1 || place == 4 || place == 7 || place == 10 || place == 13;
wire [7:0]  a_byte = bytes[8 * byte_index +: 8];
wire [3:0]  byte_digit = second ? a_byte[3:0] : a_byte[7:4];
wire [2:0]  address_digit = place < 2 ? 5 - place : 6 - place;
wire [3:0]  digit = part == 0 ? line_address[4 * address_digit +: 4] : byte_digit;
wire [7:0]  digit_char = (digit < 10 ? 8'h30 : 8'h37) + digit;
wire [4:0]  row = is_next ? NEXT_ROW : HISTORY_ROW - 1 + line;

always @(posedge clk) begin
  request <= 0;
  ready <= 0;
  text_write <= 0;
  if (!painting) begin
    painting <= start;
    line <= 0;
    part <= 0;
    place <= 0;
  end else if (part == 1) begin
    text_write <= char_write;
    text_address <= { 1'b0, row, 7'd0 } + (is_next ? 34 : 10) + char_column;
    text_data <= char;
    if (done && is_next) part <= 2;
    else if (done) begin
      line <= line + 1;
      part <= 0;
      if (line == 8) begin
        painting <= 0;
        ready <= 1;
      end
    end
  end else begin
    text_write <= 1;
    text_address <= { 1'b0, row, 7'd0 } + (part == 2 ? 17 : is_next ? 7 : 1) + place;
    text_data <= part == 0 ? (kind != 1 ? 8'h20 : place == 2 ? 8'h3a : digit_char) :
                 gap || byte_index >= length ? 8'h20 : no_data[byte_index] ? 8'h2d : digit_char;
    place <= place + 1;
    if (place == (part == 0 ? 6 : 13)) begin
      place <= 0;
      part <= part + 1;
      if (part == 0) request <= 1;
      else begin
        line <= 1;
        part <= 0;
      end
    end
  end
end

endmodule
