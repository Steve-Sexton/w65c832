// The last part of the painter: copies the text of the program and of the text LCD to the
// screen, one character in each clock. Only the characters: their color is always the same,
// and it is already in the memory. After each line it writes nothing for one clock: the PC
// reads the screen between the writes (monitor_top.v) and needs a gap in 270 clocks.
//
//   page 1  the newest line of the program: row 28, from column 8, 71 characters
//   page 2  the 9 lines of the program: rows 3 to 11, from column 1, 78 characters
//           the 4 lines of the text LCD: rows 14 to 17, from column 2, 20 characters
//
// tools/layout.py has the same places.
module monitor_copy
(
  input             clk,
  input             start,
  input             page,         // 0 = page 1
  output reg        painting = 0,
  output reg [3:0]  line = 0,     // to monitor_text.v and lcd_text.v
  output reg [6:0]  column = 0,
  input      [7:0]  text_char,    // one clock later
  input      [7:0]  lcd_char,
  output reg        text_write = 0,
  output reg [12:0] text_address = 0,
  output reg [7:0]  text_data = 0
);

reg       lcd = 0;                // it copies the text LCD
reg       valid = 0, from_lcd = 0;
reg [11:0] place = 0;
wire [6:0] last_column = lcd ? 19 : page ? 77 : 70;
wire [4:0] row = lcd ? 14 + line : page ? 3 + line : 28;
wire [6:0] left = lcd ? 2 : page ? 1 : 8;

reg reading = 0, gap = 0;
always @(posedge clk) begin
  valid    <= reading && !gap;
  gap      <= 0;
  from_lcd <= lcd;
  place    <= { row, left + column };
  text_write   <= valid;
  text_address <= { 1'b0, place };
  text_data    <= from_lcd ? lcd_char : text_char;
  if (start) begin
    painting <= 1;
    reading  <= 1;
    lcd      <= 0;
    line     <= page ? 0 : 8;
    column   <= 0;
  end else if (reading && !gap) begin
    column <= column + 1;
    if (column == last_column) begin
      column <= 0;
      gap    <= 1;
      line   <= line + 1;
      if (line == (lcd ? 3 : 8)) begin
        line    <= 0;
        lcd     <= 1;
        reading <= page && !lcd;
      end
    end
  end else if (!reading && !valid)
    painting <= 0;
end

endmodule
