// The serial link of the monitor: commands from the PC and the text of the program on one
// USB serial port, 1,000,000 baud, 8N1.
//
// To the PC:
//   t, byte      one byte that the program sent on its serial port
//   K            the command is done
//   D, data      the command is done, and here is its data
//   E            the command is not known, not complete, or has a wrong value. Nothing is done,
//                but a W that stops in the middle can leave a part of its data
// A text pair never comes inside an answer.
//
// From the PC. Numbers with more than one byte start with the low byte.
//   ?                          D, "M", version. Bit 4 of version: C has data. Bit 5: there is
//                              a page 2
//   X start                    reset. start: 1 = 0x4000, 0 = 0xC000
//   R                          run
//   H                          stop
//   S count(4)                 run count instructions, 1 to 0xFFFFFF
//   V speed                    0 to 5, see monitor_control.v
//   B slot type address(3)     breakpoint. slot 0 to 3, type 0 off, 1 code, 2 write
//   O opcode on                opcode breakpoint
//   F switches                 stop at: bit 0 BRK and COP, bit 1 IRQ, bit 2 NMI
//   A set address(3)           memory window. set 0 = follow D, 1 = this address
//   P page                     0 or 1
//   U use                      buttons: 1 = as in the system design, 0 = interrupts
//   W address(2) length(2) data   write memory
//   G address(2) length(2)     read memory, at most 2048 bytes
//   T byte                     byte to the serial port of the program. E: no room
//   1, 2                       IRQ, NMI
//   Q                          D, QUERY_BYTES bytes from query_data. The order is below
//   C                          D, 2400 characters, 2400 colors. Or D alone if SCREEN is 0
//
// W and G reach 0x0000 to 0x7FFF and 0xC000 to 0xFFFF. Each other address gives E, and
// nothing is read or written. A command that stops in the middle gives E after TIMEOUT.
//
// Values for Q, 64 bytes, the first one in bits 7:0. Names of monitor_control.v and buttons.v.
// Numbers from the counters are decimal, 4 bits for each digit. class State in
// tools/monitor.py has the same order.
//   { 1'b0, program_select, mode_system, window_set, page, s2_down, s1_down, irq_waits,
//     4'd0, breaks[19:0], 4'd0, nmis[19:0], 4'd0, irqs[19:0], clocks[39:0], instructions[39:0],
//     4'd0, hits[19:0], 5'd0, sw_state[2:0], 7'd0, op_state[8:0] (bit 8 = on),
//     bp_addresses[95:0], bp_types[7:0], dbg[223:218], dbg[169:0],
//     5'd0, speed[2:0], 4'd0, reason[3:0], 5'd0, status[2:0] }
// status is the first byte: if it shows a stopped CPU, the bytes after it do not change
// while they go out. So live values are good, no copy is necessary.
//
// Text waits while an answer goes out. A new answer starts only when no text waits. The
// longest answer (C) takes 48 ms, and the program sends at most 556 bytes in this time. So
// the text memory of 2048 bytes is never full. G stays below it also when the memory is
// busy for 7 of 8 clocks.
//
// Bytes to the program wait until it has read the byte before (0x800C). So no byte is lost
// when the CPU is stopped or slow. 16 bytes can wait. A reset of the CPU deletes them.
module monitor_link
#(
  parameter BIT_CLKS = 27,
  parameter UART_CLKS_PER_BIT = 234,
  parameter TIMEOUT = 2700000,    // 100 ms, at most 4194303
  parameter QUERY_BYTES = 64,     // 1 to 512
  parameter SCREEN = 0,           // 1 = the design can read the screen for C
  parameter PAGES = 1
)
(
  input             clk,
  input             reset,        // of the CPU. The link itself goes on
  input             uart_rx,      // from the PC
  output            uart_tx,      // to the PC
  input     [229:0] dbg,          // from the core: shows when the program reads 0x800C

  output reg        cmd_run = 0,
  output reg        cmd_stop = 0,
  output reg        cmd_step = 0,
  output reg [23:0] cmd_count = 0,
  output reg        cmd_speed = 0,
  output reg [2:0]  cmd_speed_value = 0,
  output reg        bp_write = 0,
  output reg [1:0]  bp_slot = 0,
  output reg [1:0]  bp_type = 0,
  output reg [23:0] bp_address = 0,
  output reg        op_write = 0,
  output reg        op_on = 0,
  output reg [7:0]  op_value = 0,
  output reg        sw_write = 0,
  output reg [2:0]  sw_value = 0,
  output reg        key_reset = 0,
  output reg        key_irq = 0,
  output reg        key_nmi = 0,
  output reg        page = 0,
  output reg        window_set = 0,
  output reg [23:0] window_address = 0,
  output reg        mode_system = 0,
  output reg        program_select = 1,

  input             core_tx,      // no register in these two lines
  output            core_rx,
  output            text_valid,
  output [7:0]      text_byte,

  output reg        mem_request = 0,
  output [15:0]     mem_address,
  output reg        mem_write = 0,
  output reg [7:0]  mem_data_out = 0,
  input             mem_grant,
  input  [7:0]      mem_data,
  output reg        hold_cpu = 0, // stop the CPU before the next instruction

  output [8:0]      query_address,
  input  [7:0]      query_data,   // at once or one clock later
  output [12:0]     screen_address, // color, row, column, as text_address in monitor_paint.v
  input  [7:0]      screen_data     // of the address 200 clocks before
);

localparam VERSION = (PAGES > 1 ? 8'h20 : 8'h00) + (SCREEN ? 8'h10 : 8'h00) + 8'd1;
localparam MAX_READ = 2048;

// ---- Serial port of the PC ----

reg [1:0] rx_sync = 2'b11;
always @(posedge clk) rx_sync <= { rx_sync[0], uart_rx };

wire [7:0] rx_data;
wire       rx_valid, tx_idle;
reg  [7:0] tx_data = 0;
reg        tx_start = 0;
serial #(.BIT_CLKS (BIT_CLKS)) serial_pc(
  .clk      (clk),
  .rx       (rx_sync[1]),
  .rx_data  (rx_data),
  .rx_valid (rx_valid),
  .tx       (uart_tx),
  .tx_data  (tx_data),
  .tx_start (tx_start),
  .tx_idle  (tx_idle)
);

// Bytes of commands wait here while the memory is busy.
wire [7:0] in_data;
wire       in_empty, in_full;
reg        in_take = 0;
wire       in_valid = !in_empty && !in_take;
link_fifo in_fifo(
  .clk   (clk),
  .clear (1'b0),
  .write (rx_valid && !in_full),
  .data  (rx_data),
  .take  (in_take),
  .out   (in_data),
  .empty (in_empty),
  .full  (in_full)
);

// ---- Serial port of the program ----

wire [7:0] type_data;
wire       type_empty, type_full, type_busy, unread;
reg        type_write = 0, type_start = 0;
reg  [7:0] type_byte = 0;
link_fifo type_fifo(
  .clk   (clk),
  .clear (reset),
  .write (type_write),
  .data  (type_byte),
  .take  (type_start),
  .out   (type_data),
  .empty (type_empty),
  .full  (type_full)
);
always @(posedge clk)
  type_start <= !type_empty && !type_busy && !unread && !type_start && !reset;

uart #(.CLKS_PER_BIT (UART_CLKS_PER_BIT)) uart_program(
  .raw_clk        (clk),
  .tx_data        (type_data),
  .tx_strobe      (type_start),
  .tx_busy        (type_busy),
  .tx_pin         (core_rx),
  .rx_data        (text_byte),
  .rx_ready       (text_valid),
  .rx_ready_clear (text_valid),
  .rx_pin         (core_tx)
);

// The same receiver as in the core, with the same input and the same clear signal. So
// unread is always equal to rx_ready in the core, bit 1 of 0x800D.
wire program_read = dbg[227] && !dbg[228] && dbg[193:184] == 10'b0000000010 && dbg[175:170] == 6'h0c;
reg  program_read_last = 0;
always @(posedge clk) program_read_last <= program_read;
uart #(.CLKS_PER_BIT (UART_CLKS_PER_BIT)) uart_core_copy(
  .raw_clk        (clk),
  .tx_data        (8'd0),
  .tx_strobe      (1'b0),
  .tx_busy        (),
  .tx_pin         (),
  .rx_data        (),
  .rx_ready       (unread),
  .rx_ready_clear (program_read && !program_read_last),
  .rx_pin         (core_rx)
);

// ---- Text to the PC ----

reg  [10:0] text_in = 0, text_seen = 0, text_out = 0;
wire [7:0]  text_data;
wire        text_full  = text_in + 11'd1 == text_out;
wire        text_waits = text_seen != text_out;
link_text text_memory(
  .clk           (clk),
  .write         (text_valid && !text_full),
  .write_address (text_in),
  .write_data    (text_byte),
  .read_address  (text_out),
  .read_data     (text_data)
);
always @(posedge clk) begin
  if (text_valid && !text_full) text_in <= text_in + 1;
  text_seen <= text_in;           // the memory gives a new byte one clock later
end

// ---- Commands ----

localparam IDLE = 0, ARGUMENTS = 1, EXECUTE = 2, ANSWER = 3, WRITE_BYTE = 4, WRITE_MEMORY = 5,
           READ = 6, READ_WAIT = 7, READ_TAKE = 8, SEND = 9;
localparam FROM_VERSION = 0, FROM_MEMORY = 1, FROM_QUERY = 2, FROM_SCREEN = 3;

reg [3:0]  state = IDLE;
reg [7:0]  command = 0;
reg [39:0] arguments = 0;         // the last one is in the high byte
reg [2:0]  missing = 0;           // arguments that did not come yet
reg [7:0]  answer = 0;
reg [1:0]  source = 0;
reg [15:0] address = 0;
reg [15:0] left = 0;              // bytes of data
reg [7:0]  data = 0;
reg        failed = 0;            // W: do not write, the answer is E
reg        text_half = 0;         // t is sent, its byte is not
reg [21:0] idle_count = 0;

assign mem_address    = address;
assign query_address  = address[8:0];
assign screen_address = address[12:0];

wire [7:0]  last = arguments[39:32];
wire [15:0] block_start  = arguments[23:8];
wire [15:0] block_length = arguments[39:24];
wire [16:0] block_end    = block_start + block_length;    // the address after the block
wire        in_memory = block_end <= 17'h08000 || (&block_start[15:14] && block_end <= 17'h10000);

reg [2:0] count_of;               // arguments of the command in in_data, 7 = not known
always @*
  case (in_data)
    "?", "R", "H", "1", "2", "Q", "C": count_of = 0;
    "X", "V", "F", "P", "U", "T": count_of = 1;
    "O": count_of = 2;
    "S", "A", "W", "G": count_of = 4;
    "B": count_of = 5;
    default: count_of = 7;
  endcase

wire late = idle_count == TIMEOUT;

always @(posedge clk) begin
  { cmd_run, cmd_stop, cmd_step, cmd_speed, bp_write, op_write, sw_write } <= 0;
  { key_reset, key_irq, key_nmi } <= 0;
  { in_take, type_write, tx_start } <= 0;

  if (!late) idle_count <= idle_count + 1;

  case (state)
    IDLE:
      begin
        idle_count <= 0;
        failed <= 0;
        if (in_valid) begin
          in_take <= 1;
          command <= in_data;
          missing <= count_of;
          answer  <= "E";
          state   <= count_of == 7 ? ANSWER : count_of == 0 ? EXECUTE : ARGUMENTS;
        end
      end
    ARGUMENTS:
      if (in_valid) begin
        in_take    <= 1;
        idle_count <= 0;
        arguments  <= { in_data, arguments[39:8] };
        missing    <= missing - 1;
        if (missing == 1) state <= EXECUTE;
        if (command == "W") hold_cpu <= 1;
      end else if (late)
        state <= ANSWER;
    EXECUTE:
      begin
        state   <= ANSWER;
        address <= 0;
        left    <= 0;
        case (command)
          "?": begin answer <= "D"; source <= FROM_VERSION; left <= 2; end
          "R": begin answer <= "K"; cmd_run <= 1; end
          "H": begin answer <= "K"; cmd_stop <= 1; end
          "1": begin answer <= "K"; key_irq <= 1; end
          "2": begin answer <= "K"; key_nmi <= 1; end
          "X":
            if (last < 2) begin
              answer <= "K";
              key_reset <= 1;
              program_select <= last[0];
            end
          "S":
            if (last == 0 && arguments[31:8] != 0) begin
              answer <= "K";
              cmd_step <= 1;
              cmd_count <= arguments[31:8];
            end
          "V":
            if (last < 6) begin
              answer <= "K";
              cmd_speed <= 1;
              cmd_speed_value <= last[2:0];
            end
          "B":
            if (arguments[7:0] < 4 && arguments[15:8] < 3) begin
              answer <= "K";
              bp_write <= 1;
              bp_slot <= arguments[1:0];
              bp_type <= arguments[9:8];
              bp_address <= arguments[39:16];
            end
          "O":
            if (last < 2) begin
              answer <= "K";
              op_write <= 1;
              op_on <= last[0];
              op_value <= arguments[31:24];
            end
          "F":
            if (last < 8) begin
              answer <= "K";
              sw_write <= 1;
              sw_value <= last[2:0];
            end
          "A":
            if (arguments[15:8] < 2) begin
              answer <= "K";
              window_set <= arguments[8];
              window_address <= arguments[39:16];
            end
          "P": if (last < 2) begin answer <= "K"; page <= last[0]; end
          "U": if (last < 2) begin answer <= "K"; mode_system <= last[0]; end
          "T": if (!type_full) begin answer <= "K"; type_write <= 1; type_byte <= last; end
          "W":
            begin
              address <= block_start;
              left    <= block_length;
              failed  <= !in_memory;
              state   <= WRITE_BYTE;
            end
          "G":
            if (in_memory && block_length <= MAX_READ) begin
              address <= block_start;
              left    <= block_length;
              source  <= FROM_MEMORY;
              // The first byte comes before the D: without the memory, the answer is E.
              if (block_length == 0) answer <= "D";
              else state <= READ;
            end
          "Q": begin answer <= "D"; source <= FROM_QUERY; left <= QUERY_BYTES; end
          "C": begin answer <= "D"; source <= FROM_SCREEN; left <= SCREEN ? 4800 : 0; end
        endcase
      end

    // The first byte of the answer, when no text waits.
    ANSWER:
      begin
        hold_cpu   <= 0;
        idle_count <= 0;
        if (!text_waits && tx_idle) begin
          tx_start <= 1;
          tx_data  <= answer;
          state    <= answer != "D" || left == 0 ? IDLE : source == FROM_MEMORY ? SEND : READ;
        end
      end

    // W: also a refused block must be taken. Its bytes are not commands.
    WRITE_BYTE:
      if (left == 0) begin
        answer <= failed ? "E" : "K";
        state  <= ANSWER;
      end else if (in_valid) begin
        in_take    <= 1;
        idle_count <= 0;
        left       <= left - 1;
        if (!failed) begin
          mem_data_out <= in_data;
          mem_request  <= 1;
          mem_write    <= 1;
          state        <= WRITE_MEMORY;
        end
      end else if (late) begin
        left   <= 0;
        failed <= 1;
      end
    WRITE_MEMORY:
      if (mem_grant || late) begin
        if (!mem_grant) failed <= 1;
        mem_request <= 0;
        mem_write   <= 0;
        address     <= address + 1;
        idle_count  <= 0;
        state       <= WRITE_BYTE;
      end

    // One byte of an answer.
    READ:
      begin
        idle_count  <= 0;
        mem_request <= source == FROM_MEMORY;
        state       <= READ_WAIT;
      end
    READ_WAIT:
      if (source == FROM_SCREEN ? tx_idle : source != FROM_MEMORY || mem_grant) begin
        mem_request <= 0;
        state       <= READ_TAKE;
      end else if (late) begin
        mem_request <= 0;
        state       <= answer == "D" ? IDLE : ANSWER;
      end
    READ_TAKE:
      begin
        case (source)
          FROM_VERSION: data <= address[0] ? VERSION : "M";
          FROM_MEMORY:  data <= mem_data;
          FROM_QUERY:   data <= query_data;
          FROM_SCREEN:  data <= screen_data;
        endcase
        address <= address + 1;
        if (source == FROM_SCREEN && address[6:0] == 79)
          address <= address[11:7] == 29 ? 16'h1000 : { address[15:7] + 9'd1, 7'd0 };
        answer <= "D";
        state  <= answer == "D" ? SEND : ANSWER;
      end
    SEND:
      if (tx_idle) begin
        tx_start <= 1;
        tx_data  <= data;
        left     <= left - 1;
        state    <= left == 1 ? IDLE : READ;
      end
    default: state <= IDLE;
  endcase

  // Text goes out when no answer does. It has the first right in the state ANSWER. The pair
  // is one unit: text_out goes on, and text_waits can become 0, only with its second byte.
  if (tx_idle && !tx_start && state < READ && text_waits) begin
    tx_start  <= 1;
    tx_data   <= text_half ? text_data : "t";
    text_half <= !text_half;
    if (text_half) text_out <= text_out + 1;
  end
end

endmodule

// 16 bytes. out is the oldest one.
module link_fifo
(
  input        clk,
  input        clear,
  input        write,
  input  [7:0] data,
  input        take,
  output [7:0] out,
  output       empty,
  output       full
);

reg [7:0] memory [0:15];
reg [4:0] in = 0, first = 0;
assign out   = memory[first[3:0]];
assign empty = in == first;
assign full  = in == { !first[4], first[3:0] };
always @(posedge clk) begin
  if (write) memory[in[3:0]] <= data;
  if (clear) begin
    in <= 0;
    first <= 0;
  end else begin
    if (write) in <= in + 1;
    if (take) first <= first + 1;
  end
end

endmodule

// One block RAM, 2 KB. The byte comes one clock after its address. It is not used in the
// clock of a write to the same address.
module link_text
(
  input             clk,
  input             write,
  input      [10:0] write_address,
  input       [7:0] write_data,
  input      [10:0] read_address,
  output reg  [7:0] read_data
);

(* no_rw_check *) reg [7:0] memory [0:2047];
always @(posedge clk) begin
  if (write) memory[write_address] <= write_data;
  read_data <= memory[read_address];
end

endmodule
