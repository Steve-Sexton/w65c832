// A color LCD of 96 x 64 with an SSD1331 controller on SPI port 0. It listens to the pins.
//
// Commands (dc = 0):
//   15 start end   column window, the pointer goes to start
//   75 start end   row window, the pointer goes to start
//   A0 value       remap. 0x72, the value of test/lcd.asm, shows the picture upright.
//                  bit 0: 1 = the pointer goes down first     bit 1: 0 = mirrored left-right
//                  bit 2: 1 = red and blue swapped            bit 4: 0 = upside down
//                  bits 7:6: 00 = one byte per pixel (RRRGGGBB), 11 = the same, with two
//                  pictures (see below), else two bytes, high byte first
//   others         only their argument bytes are taken
// Data (dc = 1) is pixels. The pointer wraps at the end of the window. An argument byte
// is each byte with dc = 0 that a command still needs, as in the chip. The drawing
// commands (21 to 27) draw nothing.
//
// cs = 1: the pins are not read. reset_n = 0 or reset = 1: window, pointer, remap and
// command state go back to the start. The picture stays.
//
// spi_clk comes from logic on clk: it is sampled, it is not used as a clock.
//
// Two pictures: remap bits 7:6 = 11. The SSD1331 does not have this mode. One half of the
// memory (the high bytes) is one picture, the other half is the other one. The pixels go to the
// picture that is not on the screen. The last pixel of the window (last column and last row)
// completes it. At the start of the next vertical blank the two change places, so the screen
// never shows pixels of two pictures.
//   ready = 0: a complete picture waits for the vertical blank. Pixels that come now move the
//   pointer, but they are not written. In the other modes ready is always 1.
// A reset or a new remap value drops a picture that waits. The picture on the screen stays, also
// after a reset. The first pixel in another mode ends the view of one half: then the screen
// shows the bytes of both halves as one color, until the program writes all places.
// COLOR_BITS 8 has only one half: 11 is the same as 00.
//
// Read port on pix_clk: color (RGB 5 6 5) comes 3 clocks after x and y. Outside of
// 96 x 64 it is black. COLOR_BITS 16: 6 block RAMs. COLOR_BITS 8: the picture keeps
// RRRGGGBB, 3 block RAMs.
module lcd_ssd1331
#(
  parameter COLOR_BITS = 16,
  parameter RESET_REMAP = 8'h72
)
(
  input             clk,
  input             reset,
  input             spi_clk,
  input             spi_mosi,
  input             dc,
  input             cs,
  input             reset_n,
  output            ready,        // to the MISO pin of the SPI port
  input             pix_clk,
  input             vblank,       // on pix_clk
  input       [6:0] x,
  input       [5:0] y,
  output reg [15:0] color = 0
);

wire restart = reset || !reset_n;

reg       clk_last = 0;
reg [6:0] shift = 0;
reg [2:0] count = 0;
wire rise = spi_clk && !clk_last;
wire byte_done = rise && !cs && !restart && count == 7;
wire [7:0] data = { shift, spi_mosi };

always @(posedge clk) begin
  clk_last <= spi_clk;
  if (restart || cs) count <= 0;
  else if (rise) begin
    shift <= data[6:0];
    count <= count + 3'd1;
  end
end

// Number of argument bytes of a command.
function [5:0] arguments(input [7:0] c);
  case (c)
    8'h15, 8'h75: arguments = 2;
    8'h81, 8'h82, 8'h83, 8'h87, 8'h8a, 8'h8b, 8'h8c, 8'ha0, 8'ha1, 8'ha2, 8'ha8,
    8'had, 8'hb0, 8'hb1, 8'hb3, 8'hbb, 8'hbe, 8'hfd, 8'h26: arguments = 1;
    8'h21: arguments = 7;
    8'h22: arguments = 10;
    8'h23: arguments = 6;
    8'h24, 8'h25: arguments = 4;
    8'h27, 8'hab: arguments = 5;
    8'hb8: arguments = 32;
    default: arguments = 0;
  endcase
endfunction

reg [7:0] command = 0;
reg [5:0] needed = 0;             // argument bytes that still come
reg [7:0] remap = RESET_REMAP;
reg [6:0] col_start = 0, col_end = 95, col = 0;
reg [5:0] row_start = 0, row_end = 63, row = 0;
reg       second = 0;             // the low byte of a pixel comes next
reg [7:0] high = 0;

wire two_pictures = COLOR_BITS == 16 && remap[7:6] == 3;
wire one_byte = remap[7:6] == 0 || remap[7:6] == 3;
wire pixel_done = byte_done && dc && (one_byte || second);

// The pixel as RGB 5 6 5.
function [15:0] wide(input [7:0] c);
  wide = { c[7:5], c[7:6], c[4:2], c[4:2], c[1:0], c[1:0], c[1] };
endfunction
wire [15:0] received = one_byte ? wide(data) : { high, data };
wire [15:0] ordered = remap[2] ? { received[4:0], received[10:5], received[15:11] } : received;

wire col_last = col == col_end;
wire row_last = row == row_end;
wire [6:0] col_next = col_last ? col_start : col + 7'd1;
wire [5:0] row_next = row_last ? row_start : row + 6'd1;

always @(posedge clk) begin
  if (restart) begin
    needed <= 0;
    second <= 0;
    remap <= RESET_REMAP;
    col_start <= 0;
    col_end <= 95;
    col <= 0;
    row_start <= 0;
    row_end <= 63;
    row <= 0;
  end else if (byte_done && !dc) begin
    second <= 0;
    if (needed == 0) begin
      command <= data;
      needed <= arguments(data);
    end else begin
      needed <= needed - 6'd1;
      case (command)
        8'h15:
          if (needed == 2) begin col_start <= data[6:0]; col <= data[6:0]; end
          else col_end <= data[6:0];
        8'h75:
          if (needed == 2) begin row_start <= data[5:0]; row <= data[5:0]; end
          else row_end <= data[5:0];
        8'ha0: remap <= data;
        default: ;
      endcase
    end
  end else if (byte_done) begin
    if (!pixel_done) begin
      high <= data;
      second <= 1;
    end else begin
      second <= 0;
      if (remap[0]) begin
        row <= row_next;
        if (row_last) col <= col_next;
      end else begin
        col <= col_next;
        if (col_last) row <= row_next;
      end
    end
  end
end

// Two pictures. vblank is from the other clock: two flip-flops, then the edge.
reg [2:0] vblank_sync = 3'b111;
always @(posedge clk) vblank_sync <= { vblank_sync[1:0], vblank };
wire frame = vblank_sync[1] && !vblank_sync[2];

wire new_remap = byte_done && !dc && needed == 1 && command == 8'ha0;
reg  waiting = 0;                 // a complete picture waits for the vertical blank
wire draw = pixel_done && !waiting;
reg  half = 0;                    // the picture on the screen: 0 = high bytes, 1 = low bytes
reg  view_half = 0;               // the screen shows one half. 0 = both, as one color
assign ready = !waiting;

always @(posedge clk) begin
  if (draw) view_half <= two_pictures;
  if (draw && two_pictures && col_last && row_last) waiting <= 1;
  if (waiting && frame) begin
    half <= !half;
    waiting <= 0;
  end
  if (restart || new_remap) waiting <= 0;
end

// Write of the picture.
wire [6:0] place_x = remap[1] ? col : 7'd95 - col;
wire [5:0] place_y = remap[4] ? row : ~row;
reg        write = 0;
reg [12:0] write_address = 0;
reg [COLOR_BITS-1:0] write_data = 0;
reg [1:0]  write_byte = 0;        // bit 1 = the high bytes
wire [7:0] short_color = { ordered[15:13], ordered[10:8], ordered[4:3] };

always @(posedge clk) begin
  write <= draw && col < 96;
  write_address <= { place_y, 6'd0 } + { place_y, 5'd0 } + place_x;
  write_data <= COLOR_BITS == 8 || two_pictures ? { 2 { short_color } } : ordered;
  write_byte <= !two_pictures ? 2'b11 : half ? 2'b10 : 2'b01;
end

// 3 parts of 2048 x 8 for each byte of a color. A block that is 16 bits wide would need its
// byte enables (see video/vid_dpram.v).
localparam BITS = 11;
localparam PARTS = 3;

reg [12:0]      read_address = 0;
wire [COLOR_BITS-1:0] part_out [0:PARTS-1];
reg [12-BITS:0] read_part = 0;
reg             visible_1 = 0, visible = 0;

genvar i, j;
generate
  for (i = 0; i < PARTS; i = i + 1) begin : parts
    for (j = 0; j < COLOR_BITS; j = j + 8) begin : bytes
      lcd_ram #(.WIDTH (8), .BITS (BITS)) ram_0(
        .clk_write     (clk),
        .write         (write && write_byte[j / 8] && write_address[12:BITS] == i),
        .write_address (write_address[BITS-1:0]),
        .data_in       (write_data[j +: 8]),
        .clk_read      (pix_clk),
        .read_address  (read_address[BITS-1:0]),
        .data_out      (part_out[i][j +: 8])
      );
    end
  end
endgenerate

wire [COLOR_BITS-1:0] stored = part_out[read_part];

// half changes only at the start of the vertical blank, so its two flip-flops are ready long
// before the picture.
reg [1:0] view_meta = 0, view = 0;
wire [7:0] one_half = view[0] ? stored[7:0] : stored[COLOR_BITS-1 -: 8];
wire [15:0] shown = COLOR_BITS == 16 && !view[1] ? stored : wide(one_half);

always @(posedge pix_clk) begin
  view_meta <= { view_half, half };
  view <= view_meta;
  read_address <= { y, 6'd0 } + { y, 5'd0 } + x;
  visible_1 <= x < 96;
  read_part <= read_address[12:BITS];
  visible <= visible_1;
  color <= visible ? shown : 16'd0;
end

endmodule

// One block RAM with a write clock and a read clock.
module lcd_ram
#(
  parameter WIDTH = 16,
  parameter BITS = 10
)
(
  input                  clk_write,
  input                  write,
  input       [BITS-1:0] write_address,
  input      [WIDTH-1:0] data_in,
  input                  clk_read,
  input       [BITS-1:0] read_address,
  output reg [WIDTH-1:0] data_out
);

reg [WIDTH-1:0] memory [0:(1 << BITS) - 1];

integer n;
initial for (n = 0; n < (1 << BITS); n = n + 1) memory[n] = 0;

always @(posedge clk_write)
  if (write) memory[write_address] <= data_in;

always @(posedge clk_read) data_out <= memory[read_address];

endmodule
