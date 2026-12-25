// A serial text LCD of 20 x 4 characters on SPI port 1. It listens to the pins.
//
//   | -          clear
//   | other      skipped, both bytes
//   0xFE byte    skipped, both bytes
//   other        a character. After the 20th of a line comes the next line, after the
//                4th line the 1st
//
// spi_clk comes from logic on clk: it is sampled, it is not used as a clock. A byte is
// taken on the rising edges of spi_clk, bit 7 first, while spi_cs is 0.
//
// Read port: row 0 to 3, col 0 to 19. char is valid one clock later.
module lcd_text
(
  input            clk,
  input            reset,
  input            spi_clk,
  input            spi_mosi,
  input            spi_cs,
  input      [1:0] row,
  input      [4:0] col,
  output reg [7:0] char = 8'h20
);

reg       clk_last = 0;
reg [6:0] shift = 0;
reg [2:0] count = 0;
wire rise = spi_clk && !clk_last;
wire byte_done = rise && !spi_cs && count == 7;
wire [7:0] data = { shift, spi_mosi };

always @(posedge clk) begin
  clk_last <= spi_clk;
  if (reset || spi_cs) count <= 0;
  else if (rise) begin
    shift <= data[6:0];
    count <= count + 3'd1;
  end
end

localparam TEXT = 0, BAR = 1, SKIP = 2;

reg [1:0]  state = TEXT;
reg [6:0]  place = 0;             // row * 20 + column
reg [79:0] used = 0;              // the place has a character: clear takes one clock
reg [7:0]  memory [0:79];
wire put = byte_done && !reset && state == TEXT && data != 8'h7c && data != 8'hfe;

always @(posedge clk) begin
  if (put) memory[place] <= data;
  if (reset) begin
    state <= TEXT;
    place <= 0;
    used  <= 0;
  end else if (byte_done) begin
    case (state)
      BAR: begin
        state <= TEXT;
        if (data == 8'h2d) begin
          place <= 0;
          used  <= 0;
        end
      end
      SKIP: state <= TEXT;
      default:
        if (data == 8'h7c) state <= BAR;
        else if (data == 8'hfe) state <= SKIP;
        else begin
          used[place] <= 1;
          place <= place == 79 ? 7'd0 : place + 7'd1;
        end
    endcase
  end
end

wire [6:0] read_place = { row, 4'd0 } + { row, 2'd0 } + col;

always @(posedge clk)
  char <= col < 20 && used[read_place] ? memory[read_place] : 8'h20;

endmodule
