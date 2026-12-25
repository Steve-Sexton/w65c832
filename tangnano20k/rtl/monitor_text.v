// The text area: the last 9 lines of 78 characters that the program sent.
//
//   CR (13)         back to the start of the line
//   LF (10)         next line. CR LF is one new line
//   backspace (8)   one character to the left
//   form feed (12)  clear all
//   other codes below 32, and 127: ignored
//
// A 79th character goes to the next line. A new line starts when its first character
// comes, so the bottom line always shows the last text.
//
// Read port: row 0 to 8 (8 = the newest line, for page 1 too), col 0 to 77. char is
// valid one clock later. A place with no character gives a space.
//
// One block RAM: 16 lines of 128 bytes, used as a ring. Nothing is erased: each line
// has a length, and places after it read as spaces. So a byte can come in each clock.
module monitor_text
(
  input            clk,
  input            reset,
  input            text_valid,
  input      [7:0] text_byte,
  input      [3:0] row,
  input      [6:0] col,
  output     [7:0] char
);

localparam COLUMNS = 78, LINES = 9;

reg [3:0]   line = 0;             // the line of the cursor
reg [6:0]   column = 0;           // 78: the line is full
reg         new_line = 0;         // LF came: start a line at the next character
reg [6:0]   length = 0;           // of the line of the cursor
reg [15:0]  used = 0;             // the line has a length
reg [6:0]   lengths [0:15];

wire printable = text_byte >= 8'h20 && text_byte != 8'h7f;
wire advance = text_valid &&
               ((printable && (new_line || column == COLUMNS)) || (text_byte == 8'h0a && new_line));
wire put = text_valid && printable && !reset;
wire [3:0] put_line = advance ? line + 4'd1 : line;
wire [6:0] put_column = advance ? 7'd0 : column;

wire [6:0] new_length = !printable ? 7'd0 :
                        advance || put_column >= length ? put_column + 7'd1 : length;
wire set_length = text_valid && (printable || advance) && !reset;

always @(posedge clk) begin
  if (set_length) lengths[put_line] <= new_length;
  if (reset || (text_valid && text_byte == 8'h0c)) begin
    line     <= 0;
    column   <= 0;
    new_line <= 0;
    length   <= 0;
    used     <= 0;
  end else if (text_valid) begin
    if (set_length) begin
      length         <= new_length;
      used[put_line] <= 1;
    end
    if (advance) begin
      line   <= put_line;
      column <= 0;
    end
    if (printable) begin
      column   <= put_column + 7'd1;
      new_line <= 0;
    end else if (text_byte == 8'h0a) begin
      new_line <= 1;
    end else if (text_byte == 8'h0d) begin
      if (!new_line) column <= 0;
    end else if (text_byte == 8'h08) begin
      if (!new_line && column != 0) column <= column - 7'd1;
    end
  end
end

// Row 8 is the line of the cursor.
wire [3:0] read_line = line + row - (LINES - 1);

reg [7:0] memory [0:2047];
reg [7:0] data = 0;
reg       blank = 1;

always @(posedge clk) begin
  if (put) memory[{ put_line, put_column }] <= text_byte;
  data  <= memory[{ read_line, col }];
  blank <= row >= LINES || !used[read_line] || col >= lengths[read_line];
end

assign char = blank ? 8'h20 : data;

endmodule
