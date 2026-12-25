// The disassembler of the monitor: one instruction to its length, its bytes and a text
// of 20 characters, for example "LDA #12345678". All numbers are hex. Branches, BRL and
// PER show the target address.
//
// request = 1 for one clock starts it. The inputs count only in this clock. done = 1 for
// one clock when length, bytes, no_data and text are ready. They stay until the next
// request.
//
//   bytes[7:0] is the first byte (the opcode). Bytes after the length are 0
//   no_data    1 for each byte that is not in block RAM: I/O or SD card. Its digits show
//              as "--". If it is the opcode, the name is ??? and the length 1
//   text       the first character is text[159:152], as in a Verilog string
//   char_*     the same characters one by one, with 2 clocks for each. If the user of this
//              block takes these, leave text open: then it costs no flip-flops
//
// The memory port has one user at a time: mem_grant = 1 takes the address in this clock,
// mem_data is ready in the next one. An operand wraps inside its bank.
//
// The names and the forms of the operands are in one block RAM, made by
// tools/disasm_table.py. That file describes the table.
module monitor_disasm
#(
  parameter TABLE_FILE = "build/disasm_table.hex"
)
(
  input             clk,
  input             request,
  input      [1:0]  kind,          // as in monitor_history.v: 0 spaces, 1 instruction,
                                   // 2 "-- IRQ --", 3 "-- NMI --"
  input      [23:0] address,
  input      [9:0]  flags,         // E16 E8 N V M X D I Z C
  output            busy,
  output reg        done = 0,
  output reg [2:0]  length = 0,
  output reg [39:0] bytes = 0,
  output reg [4:0]  no_data = 0,
  output reg [159:0] text = 0,
  output            char_write,
  output     [4:0]  char_column,
  output     [7:0]  char,
  output            mem_request,
  output     [15:0] mem_address,
  input             mem_grant,
  input      [7:0]  mem_data
);

localparam IDLE = 0, READ = 1, DATA = 2, LOOKUP = 3, NAME = 4, FORM = 5, LENGTH = 6,
           PRINT = 7, CHAR = 8;
// Lines of the table that are not an opcode.
localparam SPECIAL = 10'h180, UNKNOWN = 10'h181, XFE = 10'h184;
// Size rules of the table.
localparam BY_A = 1, BY_X = 2, MOVE = 3;

reg [3:0]  state = IDLE;
reg [1:0]  the_kind = 0;
reg        bank_0 = 0;
reg [15:0] pc = 0;                 // the next byte. After the last one: the next instruction
reg [1:0]  size_a = 0, size_x = 0; // 0, 1, 2 = 8, 16, 32 bits
reg [2:0]  count = 0;              // bytes that are read
reg        known = 0;              // the length is known, not only 1 or 2 bytes to read
reg [4:0]  form = 0;
reg [15:0] name = 0;
reg        short_branch = 0;
reg [4:0]  column = 0;

wire is_6502 = flags[9:8] == 3;
wire has_data = bank_0 && pc[15:14] != 2;

assign busy = state != IDLE;
assign mem_request = state == READ && count != length && has_data;
assign mem_address = pc;

reg  [9:0]  place;
wire [15:0] entry;
disasm_table #(.FILE (TABLE_FILE)) table_0(.clk(clk), .address(place), .data(entry));
always @*
  case (state)
    LOOKUP:  place = the_kind != 1 ? SPECIAL | the_kind :
                     no_data[0] ? UNKNOWN :
                     bytes[15:0] == 16'hfb42 ? XFE : { 2'd0, bytes[7:0] };
    NAME:    place = { 3'b010, entry[6:0] };
    FORM:    place = { 1'b1, form, 4'd0 };
    default: place = { 1'b1, form, column[3:0] };
  endcase

// The operand, digit by digit. 0 to 7: the bytes after the opcode, low digit first.
// 8 to 11: the target of a branch.
wire [15:0] target = pc + (short_branch ? { { 8 { bytes[15] } }, bytes[15:8] } : bytes[23:8]);
wire [47:0] digits = { target, bytes[39:8] };
wire [3:0]  digit = digits[{ entry[3:0], 2'b00 } +: 4];
wire        no_digit = entry[3] ? no_data[1] || no_data[2] : no_data[entry[2:1] + 3'd1];

// A letter of the name has 5 bits. Bit 15 is 1 for a name with ? - or spaces.
wire [4:0] letter = column == 0 ? name[4:0] : column == 1 ? name[9:5] : name[14:10];
assign char = column < 3 ? { 1'b0, !name[15], name[15], letter } :
              column > 15 ? 8'h20 :
              !entry[7] ? { 1'b0, entry[6:0] } :
              no_digit ? 8'h2d : (digit < 10 ? 8'h30 : 8'h37) + digit;
assign char_write = state == CHAR;
assign char_column = column;
always @(posedge clk) if (char_write) text <= { text[151:0], char };

always @(posedge clk) begin
  done <= 0;
  case (state)
    READ:
      if (count == length)
        state <= known ? PRINT : LOOKUP;
      else if (!has_data) begin
        no_data[count] <= 1;
        count <= count + 1;
        pc <= pc + 1;
      end else if (mem_grant)
        state <= DATA;
    DATA: begin
        bytes[{ count, 3'b000 } +: 8] <= mem_data;
        // 42 needs its second byte for the name: XFE or WDM.
        if (count == 0 && mem_data == 8'h42) length <= 2;
        count <= count + 1;
        pc <= pc + 1;
        state <= READ;
      end
    LOOKUP:
      state <= NAME;
    NAME: begin
        form <= entry[13:12] == BY_A ? entry[11:7] + size_a :
                entry[13:12] == BY_X ? entry[11:7] + size_x :
                entry[13:12] == MOVE && size_x == 2 ? 5'd0 : entry[11:7];
        state <= FORM;
      end
    FORM: begin
        name <= entry;
        state <= LENGTH;
      end
    LENGTH: begin
        length <= entry[2:0];
        short_branch <= entry[3];
        known <= 1;
        state <= READ;
      end
    PRINT:                          // the table reads the character
      state <= CHAR;
    CHAR: begin
        column <= column + 1;
        state <= PRINT;
        if (column == 19) begin
          done <= 1;
          state <= IDLE;
        end
      end
    default:
      if (request) begin
        the_kind <= kind;
        bank_0 <= address[23:16] == 0;
        pc <= address[15:0];
        size_a <= is_6502 || flags[5] ? 0 : !flags[9] && flags[8] ? 2 : 1;
        size_x <= is_6502 || flags[4] ? 0 : !flags[9] ? 2 : 1;
        length <= kind == 1;
        bytes <= 0;
        no_data <= 0;
        count <= 0;
        known <= 0;
        column <= 0;
        state <= READ;
      end
  endcase
end

endmodule

// 16 bits wide and always enabled, as the table of the painter.
module disasm_table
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
