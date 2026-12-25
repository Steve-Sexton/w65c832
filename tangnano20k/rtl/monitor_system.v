// The monitor without the video: the CPU with its memory, run control, the values for the
// screen, and the painter. The output is a write port for the text memory of video_core.
//
// The second port of the CPU memory has one user at a time. The first one that asks gets
// it: the painter, the opcode breakpoint, the disassembler, the link to the PC. A read gets
// no grant while the CPU writes memory, because the data would not be valid. A write of the
// link does not need this: hold_cpu stops the CPU before it. With this rule for writes, too,
// yosys joins the two write ports and makes two blocks from each block of RAM.
module monitor_system
#(
  parameter ROM_FILE = "build/monitor_demo",
  parameter TABLE_FILE = "build/monitor_table",
  parameter DISASM_FILE = "build/disasm_table.hex",
  parameter CLOCK = 27000000,
  parameter SPEED = 2,            // after power-up: 5 instructions each second
  parameter UART_CLKS_PER_BIT = 234,    // serial port of the program
  parameter LINK_CLKS_PER_BIT = 27,     // serial port of the PC
  parameter LINK_TIMEOUT = CLOCK / 10
)
(
  input         clk,
  input         s1,               // buttons, 1 = pressed
  input         s2,
  input         vblank,           // from the pixel clock
  output        text_write,
  output [12:0] text_address,
  output [7:0]  text_data,
  output [12:0] screen_address,   // the PC reads the screen: address as text_address
  input  [7:0]  screen_data,      // see monitor_top.v
  output [4:0]  ioport,
  output [23:0] rgb,
  output        uart_tx,          // to the PC
  input         uart_rx,
  output        sd_clk,
  output        sd_cmd,
  input         sd_dat0,
  output        sd_dat3
);

wire [229:0] dbg;
wire reset, irq, nmi, irq_taken, irq_waits, button_0, s1_down, s2_down;

// ---- The link to the PC and the buttons ----

wire cmd_run, cmd_stop, cmd_step, cmd_speed, bp_write, op_write, sw_write;
wire [23:0] cmd_count, bp_address, window_address;
wire [2:0]  cmd_speed_value, sw_value;
wire [1:0]  bp_slot, bp_type;
wire        op_on, page, window_set, mode_system, program_select, hold_cpu;
wire [7:0]  op_value;
wire        key_irq, key_nmi, key_reset;
wire        core_tx, core_rx;
wire        link_request, link_grant, link_write;
wire [15:0] link_address;
wire [7:0]  link_data, mem_data;
wire [8:0]  query_address;
reg  [7:0]  query_data = 0;
monitor_link #(
  .BIT_CLKS          (LINK_CLKS_PER_BIT),
  .UART_CLKS_PER_BIT (UART_CLKS_PER_BIT),
  .TIMEOUT           (LINK_TIMEOUT),
  .SCREEN            (1)
) link(
  .clk             (clk),
  .reset           (reset),
  .uart_rx         (uart_rx),
  .uart_tx         (uart_tx),
  .dbg             (dbg),
  .cmd_run         (cmd_run),
  .cmd_stop        (cmd_stop),
  .cmd_step        (cmd_step),
  .cmd_count       (cmd_count),
  .cmd_speed       (cmd_speed),
  .cmd_speed_value (cmd_speed_value),
  .bp_write        (bp_write),
  .bp_slot         (bp_slot),
  .bp_type         (bp_type),
  .bp_address      (bp_address),
  .op_write        (op_write),
  .op_on           (op_on),
  .op_value        (op_value),
  .sw_write        (sw_write),
  .sw_value        (sw_value),
  .key_reset       (key_reset),
  .key_irq         (key_irq),
  .key_nmi         (key_nmi),
  .page            (page),
  .window_set      (window_set),
  .window_address  (window_address),
  .mode_system     (mode_system),
  .program_select  (program_select),
  .core_tx         (core_tx),
  .core_rx         (core_rx),
  .text_valid      (),
  .text_byte       (),
  .mem_request     (link_request),
  .mem_address     (link_address),
  .mem_write       (link_write),
  .mem_data_out    (link_data),
  .mem_grant       (link_grant),
  .mem_data        (mem_data),
  .hold_cpu        (hold_cpu),
  .query_address   (query_address),
  .query_data      (query_data),
  .screen_address  (screen_address),
  .screen_data     (screen_data)
);

buttons #(.CLOCK (CLOCK)) buttons_0(
  .clk         (clk),
  .s1          (s1),
  .s2          (s2),
  .mode_system (mode_system),
  .key_irq     (key_irq),
  .key_nmi     (key_nmi),
  .key_reset   (key_reset),
  .irq_taken   (irq_taken),
  .irq         (irq),
  .nmi         (nmi),
  .reset       (reset),
  .button_0    (button_0),
  .s1_down     (s1_down),
  .s2_down     (s2_down),
  .irq_waits   (irq_waits)
);

// ---- Second port of the memory ----

wire fields_request, control_request, disasm_request;
wire [15:0] fields_address, control_address, disasm_address;
wire port_free     = !dbg[228];   // the CPU does not write
wire fields_grant  = fields_request && port_free;
wire control_grant = control_request && port_free && !fields_request;
wire disasm_grant  = disasm_request && port_free && !fields_request && !control_request;
assign link_grant  = link_request && (port_free || link_write) && !fields_request && !control_request && !disasm_request;
wire [15:0] mem_address = fields_request ? fields_address : control_request ? control_address :
                          disasm_request ? disasm_address : link_address;

// ---- Run control ----

wire stop, full, copy, step, first, paint, painting, fetch, start;
wire [2:0]  speed, status, sw_state;
wire [3:0]  reason;
wire [7:0]  bp_types;
wire [95:0] bp_addresses;
wire [8:0]  op_state;
wire [19:0] hits;
monitor_control #(.CLOCK (CLOCK), .SPEED (SPEED)) control(
  .clk             (clk),
  .reset           (reset),
  .speed           (speed),
  .vblank          (vblank),
  .fetch           (fetch),
  .start           (start),
  .stop            (stop),
  .full            (full),
  .copy            (copy),
  .step            (step),
  .first           (first),
  .paint           (paint),
  .painting        (painting),
  .cmd_run         (cmd_run),
  .cmd_stop        (cmd_stop),
  .cmd_step        (cmd_step),
  .cmd_count       (cmd_count),
  .cmd_speed       (cmd_speed),
  .cmd_speed_value (cmd_speed_value),
  .bp_write        (bp_write),
  .bp_slot         (bp_slot),
  .bp_type         (bp_type),
  .bp_address      (bp_address),
  .op_write        (op_write),
  .op_on           (op_on),
  .op_value        (op_value),
  .sw_write        (sw_write),
  .sw_value        (sw_value),
  .dbg             (dbg),
  .irq             (irq),
  .mem_request     (control_request),
  .mem_address     (control_address),
  .mem_grant       (control_grant),
  .mem_data        (mem_data),
  .status          (status),
  .reason          (reason),
  .bp_types        (bp_types),
  .bp_addresses    (bp_addresses),
  .op_state        (op_state),
  .sw_state        (sw_state),
  .hits            (hits),
  .irq_taken       (irq_taken),
  .nmi_taken       ()
);

// ---- Values and history ----

wire is_irq, is_nmi, move;
wire [539:0] digits;
wire [27:0]  changed, unused;
wire [61:0]  facts;
wire [23:0]  next_address, window;
wire [9:0]   next_flags;
wire [15:0]  stack;
wire [2:0]   writes;
wire [95:0]  write_address;
wire [139:0] counters_now;
monitor_values values(
  .clk            (clk),
  .reset          (reset),
  .dbg            (dbg),
  .irq            (irq),
  .full           (full),
  .speed          (speed),
  .copy           (copy),
  .step           (step),
  .first          (first),
  .paint          (paint),
  .status         (status),
  .reason         (reason),
  .hits           (hits),
  .bp_types       (bp_types),
  .bp_addresses   (bp_addresses),
  .op_state       (op_state),
  .sw_state       (sw_state),
  .s1_down        (s1_down),
  .s2_down        (s2_down),
  .window_set     (window_set),
  .window_address (window_address),
  .fetch          (fetch),
  .start          (start),
  .is_irq         (is_irq),
  .is_nmi         (is_nmi),
  .move           (move),
  .digits         (digits),
  .changed        (changed),
  .unused         (unused),
  .facts          (facts),
  .next_address   (next_address),
  .next_flags     (next_flags),
  .stack          (stack),
  .window         (window),
  .counters_now   (counters_now),
  .writes         (writes),
  .write_address  (write_address)
);

// The answer to the command Q of the PC, in the order of monitor_link.v.
wire [511:0] query = {
  1'b0, program_select, mode_system, window_set, page, s2_down, s1_down, irq_waits,
  4'd0, counters_now[139:120], 4'd0, counters_now[119:100], 4'd0, counters_now[99:80], counters_now[79:0],
  4'd0, hits, 5'd0, sw_state, 7'd0, op_state, bp_addresses, bp_types, dbg[223:218], dbg[169:0],
  5'd0, speed, 4'd0, reason, 5'd0, status
};
always @(posedge clk) query_data <= query[{ query_address[5:0], 3'd0 } +: 8];

wire [2:0]  line_index;
wire [36:0] line_entry;
monitor_history history(
  .clk     (clk),
  .reset   (reset),
  .start   (start),
  .address ({ dbg[151:144], dbg[143:128] }),
  .flags   (dbg[169:160]),
  .is_irq  (is_irq),
  .is_nmi  (is_nmi),
  .move    (move),
  .freeze  (paint || painting),
  .index   (line_index),
  .entry   (line_entry)
);

// ---- The painter: first the fields, then the lines NEXT and HISTORY ----

wire fields_painting, fields_done, fields_write, lines_painting, lines_write;
wire [12:0] fields_text_address, lines_text_address;
wire [7:0]  fields_text_data, lines_text_data;
assign painting     = fields_painting || fields_done || lines_painting;
assign text_write   = fields_write || lines_write;
assign text_address = lines_write ? lines_text_address : fields_text_address;
assign text_data    = lines_write ? lines_text_data : fields_text_data;

monitor_paint #(.TABLE_FILE (TABLE_FILE)) painter(
  .clk           (clk),
  .start         (paint),
  .painting      (fields_painting),
  .done          (fields_done),
  .digits        (digits),
  .changed       (changed),
  .unused        (unused),
  .facts         (facts),
  .stack         (stack),
  .window        (window),
  .writes        (writes),
  .write_address (write_address),
  .mem_request   (fields_request),
  .mem_address   (fields_address),
  .mem_grant     (fields_grant),
  .mem_data      (mem_data),
  .text_write    (fields_write),
  .text_address  (fields_text_address),
  .text_data     (fields_text_data)
);

wire line_request, line_done, char_write;
wire [1:0]  line_kind;
wire [23:0] line_address;
wire [9:0]  line_flags;
wire [2:0]  line_length;
wire [39:0] line_bytes;
wire [4:0]  line_no_data, char_column;
wire [7:0]  char;
monitor_lines lines(
  .clk          (clk),
  .start        (fields_done),
  .painting     (lines_painting),
  .address      (next_address),
  .flags        (next_flags),
  .index        (line_index),
  .entry        (line_entry),
  .request      (line_request),
  .kind         (line_kind),
  .line_address (line_address),
  .line_flags   (line_flags),
  .done         (line_done),
  .length       (line_length),
  .bytes        (line_bytes),
  .no_data      (line_no_data),
  .char_write   (char_write),
  .char_column  (char_column),
  .char         (char),
  .text_write   (lines_write),
  .text_address (lines_text_address),
  .text_data    (lines_text_data)
);

monitor_disasm #(.TABLE_FILE (DISASM_FILE)) disasm(
  .clk         (clk),
  .request     (line_request),
  .kind        (line_kind),
  .address     (line_address),
  .flags       (line_flags),
  .busy        (),
  .done        (line_done),
  .length      (line_length),
  .bytes       (line_bytes),
  .no_data     (line_no_data),
  .text        (),
  .char_write  (char_write),
  .char_column (char_column),
  .char        (char),
  .mem_request (disasm_request),
  .mem_address (disasm_address),
  .mem_grant   (disasm_grant),
  .mem_data    (mem_data)
);

// ---- The CPU ----

w65c832 #(
  .ROM_FILE          (ROM_FILE),
  .UART_CLKS_PER_BIT (UART_CLKS_PER_BIT)
) cpu(
  .raw_clk               (clk),
  .sd_card_di            (sd_cmd),
  .sd_card_do            (sd_dat0),
  .sd_card_clk           (sd_clk),
  .sd_card_cs            (sd_dat3),
  .speaker_p             (),
  .speaker_m             (),
  .ioport_0              (ioport[0]),
  .ioport_1              (ioport[1]),
  .ioport_2              (ioport[2]),
  .ioport_3              (ioport[3]),
  .ioport_4              (ioport[4]),
  .button_reset          (!reset),
  .button_halt           (1'b1),
  .button_program_select (program_select),
  .button_0              (button_0),
  .spi_clk_0             (),
  .spi_mosi_0            (),
  .spi_miso_0            (1'b1),
  .spi_cs_1              (),
  .spi_clk_1             (),
  .spi_mosi_1            (),
  .spi_miso_1            (1'b1),
  .uart_tx_0             (core_tx),
  .irq                   (irq),
  .nmi                   (nmi),
  .rgb                   (rgb),
  .dbg_stop              (stop || hold_cpu),
  .dbg                   (dbg),
  .dbg_mem_address       ({ 8'd0, mem_address }),
  .dbg_mem_data_in       (link_data),
  .dbg_mem_write         (link_grant && link_write),
  .dbg_mem_data_out      (mem_data),
  .uart_rx_0             (core_rx)
);

endmodule
