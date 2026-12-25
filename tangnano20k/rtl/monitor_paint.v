// The painter: writes the live fields of a page to the text memory of video_core. After it,
// monitor_lines.v writes the lines NEXT and HISTORY, and monitor_copy.v the text of the
// program and of the text LCD.
// It works through a table in block RAM, one field character after the other. The labels
// are already in the text memory. tools/layout.py makes the table and the labels.
//
// A table entry has 32 bits:
//   11:0   place on the screen: row * 128 + column
//   14:12  kind
//     0  end of the table
//     1  character   22:15 code, 28:23 fact, 31:29 color. Written if the fact is true.
//                    With color 6 always: white if the fact is true, dark gray if not
//     2  hex digit   22:15 digit, 28:23 group
//     3  decimal     22:15 digit, 23 first digit of the number, 24 last. The zeros
//                    before the number are spaces
//     4  read the byte at stack + offset 20:15 (nothing is written)
//     5  read the byte at window + offset 20:15
//     6  character   as 1, but written if the fact is not true
//     7  on page 2 go to the entry 24:15. So both pages have the entries of the title
//
// Digits 135 to 138 are the address of the byte, 139 and 140 the byte. I/O and other banks
// are not read: the byte shows as "--". Groups: 0 to 27 as in monitor_values.v, 28 the byte
// (yellow: the last instruction wrote it), 29 label, 30 value.
//
// An entry takes 6 clocks, or 4 if it writes nothing. More if the memory port is not free.
module monitor_paint
#(
  parameter TABLE_FILE = "build/monitor_table"
)
(
  input          clk,
  input          start,
  input          page,            // 0 = page 1
  output reg     page_now = 0,    // the page that it paints: page at the last start
  output reg     painting = 0,
  output reg     done = 0,        // one clock, after the last entry
  input  [539:0] digits,
  input  [27:0]  changed,
  input  [27:0]  unused,
  input  [61:0]  facts,
  input  [15:0]  stack,
  input  [23:0]  window,
  input  [2:0]   writes,
  input  [95:0]  write_address,
  // Second port of the CPU memory.
  output         mem_request,
  output reg [15:0] mem_address = 0,
  input          mem_grant,       // it takes the address in this clock
  input  [7:0]   mem_data,        // one clock later
  // Text memory: address bit 12 = 1 is the color.
  output reg     text_write = 0,
  output reg [12:0] text_address = 0,
  output reg [7:0]  text_data = 0
);

localparam END = 0, CHAR = 1, HEX = 2, DECIMAL = 3, STACK = 4, WINDOW = 5, CHAR_NOT = 6,
           JUMP = 7;
localparam LABEL = 8'h07, VALUE = 8'h0f, CHANGED = 8'h0e, UNUSED = 8'h08, TITLE = 8'h1f,
           GREEN_BOX = 8'h2f, WAIT_BOX = 8'h6f, RED_BOX = 8'h4f;

reg [9:0]  item = 0;
reg [2:0]  phase = 0;
wire [31:0] table_out;
monitor_table #(.FILE ({ TABLE_FILE, "_lo.hex" })) table_lo(.clk(clk), .address(item), .data(table_out[15:0]));
monitor_table #(.FILE ({ TABLE_FILE, "_hi.hex" })) table_hi(.clk(clk), .address(item), .data(table_out[31:16]));

reg [31:0] entry = 0;
wire [2:0] kind = entry[14:12];
wire       reads = kind == STACK || kind == WINDOW;
wire       writes_char = kind == CHAR || kind == CHAR_NOT;

reg [7:0] data = 0;
reg       is_memory = 0;          // the byte is from block RAM
reg       written = 0;            // the last instruction wrote it
wire [563:0] all_digits = { data, mem_address, digits };
wire [31:0]  all_changed = { 3'd0, written, changed };
wire [31:0]  all_unused = { 4'd0, unused };

// The same byte of RAM has two addresses: bit 13 does not count there.
function [15:0] place(input [15:0] a);
  place = { a[15:14], a[13] && a[15:14] != 0, a[12:0] };
endfunction
reg hit;
integer n;
always @* begin
  hit = 0;
  for (n = 0; n < 4; n = n + 1)
    if (n < writes && write_address[24 * n + 16 +: 8] == 0 &&
        place(write_address[24 * n +: 16]) == place(mem_address)) hit = 1;
end

reg [3:0] digit = 0;
reg       is_changed = 0, is_unused = 0, fact = 0;
reg       leading = 0;            // no digit of this number yet, but zeros
wire      blank = (leading || entry[23]) && digit == 0 && !entry[24];
wire [7:0] digit_char = (digit < 10 ? 8'h30 : 8'h37) + digit;
wire      no_byte = entry[22:15] >= 139 && !is_memory;
reg [7:0] char_color;
always @*
  case (entry[31:29])
    0: char_color = LABEL;
    1: char_color = VALUE;
    2: char_color = TITLE;
    3: char_color = GREEN_BOX;
    4: char_color = WAIT_BOX;
    5: char_color = RED_BOX;
    6: char_color = fact ? VALUE : UNUSED;
    7: char_color = CHANGED;
  endcase

reg [7:0] char = 0, color = 0;
reg       show = 0;
wire      shows = writes_char ? fact != (kind == CHAR_NOT) || entry[31:29] == 6 : !reads;
reg       bank_0 = 0;             // of the byte
assign    mem_request = painting && phase == 3 && reads;

always @(posedge clk) begin
  text_write <= 0;
  done <= 0;
  if (!painting) begin
    painting <= start;
    if (start) page_now <= page;
    item <= 0;
    phase <= 0;
  end else begin
    phase <= phase + 1;
    case (phase)
      0: ;                                      // the table reads the entry
      1: entry <= table_out;
      2: begin
          digit      <= all_digits[{ entry[22:15], 2'b00 } +: 4];
          is_changed <= all_changed[entry[27:23]];
          is_unused  <= all_unused[entry[27:23]];
          fact       <= facts[entry[28:23]];
          if (kind == STACK)  mem_address <= stack + entry[20:15];
          if (kind == WINDOW) mem_address <= window[15:0] + entry[20:15];
          bank_0 <= kind == STACK || window[23:16] == 0;
          if (kind == END) begin
            painting <= 0;
            done <= 1;
          end
          if (kind == JUMP) begin
            item <= page_now ? entry[24:15] : item + 1;
            phase <= 0;
          end
        end
      3: begin
          // The block RAM takes the address at the end of this clock.
          if (reads && !mem_grant) phase <= 3;
          if (!reads && !shows) begin
            item  <= item + 1;
            phase <= 0;
          end
          show <= shows;
          char <= writes_char ? entry[22:15] :
                  kind == DECIMAL ? (blank ? 8'h20 : digit_char) :
                  no_byte ? 8'h2d : digit_char;
          color <= writes_char ? char_color :
                   kind == DECIMAL ? VALUE :
                   entry[27:23] == 29 ? LABEL :
                   is_unused ? UNUSED : is_changed ? CHANGED : VALUE;
          if (kind == DECIMAL) leading <= blank;
        end
      4: begin
          if (reads) begin
            data      <= mem_data;
            is_memory <= bank_0 && mem_address[15:14] != 2;
            written   <= hit && bank_0 && mem_address[15:14] != 2;
          end
          text_write   <= show;
          text_address <= { 1'b0, entry[11:0] };
          text_data    <= char;
        end
      default: begin
          text_write   <= show;
          text_address <= { 1'b1, entry[11:0] };
          text_data    <= color;
          item  <= item + 1;
          phase <= 0;
        end
    endcase
  end
end

endmodule

// Half of the table. 16 bits wide and always enabled: narrow or 32 bit wide ROM blocks
// have faults with these tools (apicula issue 649).
module monitor_table
#(
  parameter FILE = ""
)
(
  input             clk,
  input       [9:0] address,
  output reg [15:0] data
);

reg [15:0] memory [0:1023];
initial $readmemh(FILE, memory);
always @(posedge clk) data <= memory[address];

endmodule
