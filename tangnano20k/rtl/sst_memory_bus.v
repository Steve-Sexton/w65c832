// Takes the place of ../src/memory_bus.v in the single step build (same module
// name and ports). It runs one instruction at a time from any CPU state and
// reports every register and memory byte, so test vectors made for a simulator
// can run on the real chip.
//
// The CPU never sees normal memory. Each read gets the next byte of a stream,
// or a byte of a small 24-bit memory:
//   IDLE     NOPs, until a test has arrived
//   SETUP    the instructions sent by the PC: they load all registers and end
//            with a JML to the instruction under test
//   TEST     a memory of ENTRIES bytes, each with its own 24-bit address
//   CAPTURE  starts when the CPU reads the expected next address: fixed
//            instructions that push all registers. The writes are logged.
//
// Serial, 1 Mbaud 8N1. '?' answers 'S'. 'L' red green blue sets the color LED
// and answers 'K'. A test is
//   'T' n setup[n] next24 m {address24 data8}[m]       (low byte first)
// and the answer is
//   status  1 = reached next24, 2 = did not (the CPU is reset after that)
//   S       2 bytes
//   missed  writes to addresses that are not in the list
//   log     17 bytes, see tools/singlestep_board.py
//   m bytes the memory after the instruction
module memory_bus
#(
  parameter ROM_FILE = "",          // not used
  parameter UART_CLKS_PER_BIT = 27  // 1 Mbaud at 27 MHz
)
(
  input [23:0] address,
  input  [7:0] data_in,
  output [7:0] data_out,
  input  bus_enable,
  input  write_enable,
  output bus_halt,
  input [23:0] early_address,
  input  [7:0] early_data_in,
  input  early_write,
  output bus_fast,
  input  clk,
  input  raw_clk,
  output speaker_p,
  output speaker_m,
  output ioport_0,
  output ioport_1,
  output ioport_2,
  output ioport_3,
  output ioport_4,
  input  button_0,
  output spi_clk_0,
  output spi_mosi_0,
  input  spi_miso_0,
  output spi_cs_1,
  output spi_clk_1,
  output spi_mosi_1,
  input  spi_miso_1,
  output uart_tx_0,
  input  uart_rx_0,
  output sd_card_di,
  input  sd_card_do,
  output sd_card_clk,
  output sd_card_cs,
  output reg [23:0] rgb = 0,   // color LED: red, green, blue
  input  reset
);

localparam ENTRIES = 40;
localparam LOG = 17;
localparam TIMEOUT = 16383; // raw clocks for one test

assign bus_halt = 0;
assign bus_fast = 1;
assign { speaker_p, speaker_m, ioport_2, ioport_3, ioport_4 } = 0;
assign { spi_clk_0, spi_mosi_0, spi_cs_1, spi_clk_1, spi_mosi_1 } = 0;
assign { sd_card_di, sd_card_clk, sd_card_cs } = 0;

wire [7:0] rx_data;
wire       rx_valid;
reg        tx_start = 0;
reg  [7:0] tx_data = 0;
wire       tx_idle;

serial #(.BIT_CLKS (UART_CLKS_PER_BIT)) serial_0(
  .clk(raw_clk), .rx(uart_rx_0), .rx_data(rx_data), .rx_valid(rx_valid),
  .tx(uart_tx_0), .tx_data(tx_data), .tx_start(tx_start), .tx_idle(tx_idle)
);

// Receive buffer: the next test arrives while this one runs.
reg [7:0] fifo [511:0];
reg [8:0] fifo_in = 0;
reg [8:0] fifo_out = 0;
wire      fifo_ready = fifo_in != fifo_out;
wire [7:0] fifo_data = fifo[fifo_out];
always @(posedge raw_clk)
  if (rx_valid) begin
    fifo[fifo_in] <= rx_data;
    fifo_in <= fifo_in + 1;
  end

localparam P_IDLE = 0, P_SETUP = 1, P_TEST = 2, P_CAPTURE = 3;
reg [1:0] phase = P_IDLE;

localparam H_COMMAND = 0, H_SETUP_LEN = 1, H_SETUP = 2, H_NEXT = 3, H_ENTRY_LEN = 4,
           H_ENTRY = 5, H_START = 6, H_RUN = 7, H_ANSWER = 8, H_RESET = 9, H_LED = 10;
reg [3:0]  host = H_COMMAND;
reg [6:0]  count = 0;
reg [1:0]  part = 0;
reg [6:0]  setup_len = 0;
reg [5:0]  entry_len = 0;
reg [7:0]  setup [127:0];
reg [23:0] next = 0;
reg [23:0] entry_address [ENTRIES-1:0];
reg [7:0]  entry_data [ENTRIES-1:0];
reg [7:0]  log [31:0];
reg [4:0]  log_count = 0;
reg [15:0] sp = 0;
reg [7:0]  missed = 0;
reg [7:0]  status = 0;
reg [13:0] timer = 0;
reg [6:0]  index = 0;       // next byte of the setup or capture stream
reg        fetched = 0;     // the instruction under test has been read
reg        alive = 0;       // the CPU has read something since its reset
reg [3:0]  reset_count = 15;
assign ioport_0 = reset_count == 0; // the top level uses this as CPU run
assign ioport_1 = phase != P_IDLE;

// One access of the CPU: bus_enable goes high for one clock and low for one or
// more. The CPU reads data_out at the end of this clock. So data_out comes from
// registers that are ready at its start: the place in the stream, and the byte of
// the small memory, which is looked up with the early address as in a RAM. A byte
// that is written is in entry_data one clock later, before the next look-up.
reg  enable_before = 0;
wire access = bus_enable && !enable_before;

// PHP: P. REP #$41; XFE (42 FB); PHP: C and V are the E8 and E16 of the test.
// REP #$40; SEC; XFE; REP #$30: 32 bit A, X and Y. PHA PHX PHY PHD PHB.
reg [7:0] capture;
always @* case (index)
  0: capture = 8'h08;
  1: capture = 8'hc2;
  2: capture = 8'h41;
  3: capture = 8'h42;
  4: capture = 8'hfb;
  5: capture = 8'h08;
  6: capture = 8'hc2;
  7: capture = 8'h40;
  8: capture = 8'h38;
  9: capture = 8'h42;
  10: capture = 8'hfb;
  11: capture = 8'hc2;
  12: capture = 8'h30;
  13: capture = 8'h48;
  14: capture = 8'hda;
  15: capture = 8'h5a;
  16: capture = 8'h0b;
  17: capture = 8'h8b;
  default: capture = 8'hea;
endcase

// The 24-bit memory.
integer i;
reg       find;
reg [5:0] find_index;
reg [7:0] find_data;
always @* begin
  find = 0;
  find_index = 0;
  find_data = 0;
  for (i = 0; i < ENTRIES; i = i + 1)
    if (i < entry_len && entry_address[i] == early_address) begin
      find = 1;
      find_index = find_index | i;
      find_data = find_data | entry_data[i];
    end
end
reg       hit = 0;          // these belong to address
reg [5:0] hit_index = 0;
reg [7:0] hit_data = 0;
always @(posedge raw_clk) begin
  hit <= find;
  hit_index <= find_index;
  hit_data <= find_data;
end

wire at_next = phase == P_TEST && fetched && !write_enable && address == next;

// What the CPU reads. (An assign: a simulator does not start an always @* before one of
// its inputs changes, so the first bytes after power-up would have no value.)
assign data_out = phase == P_IDLE ? 8'hea :
                  phase == P_SETUP ? setup[index] :
                  phase == P_TEST && !at_next ? hit_data : capture;    // at_next: index is 0

always @(posedge raw_clk) begin
  enable_before <= bus_enable;
  tx_start <= 0;
  if (reset_count != 0) reset_count <= reset_count - 1;
  if (reset_count != 0) alive <= 0;
  else if (access) alive <= 1;

  if (access) begin
    if (write_enable) begin
      if (phase == P_TEST) begin
        if (hit) entry_data[hit_index] <= data_in;
        else missed <= missed + (missed != 8'hff);
      end else if (phase == P_CAPTURE) begin
        if (log_count == 0) sp <= address[15:0];
        log[log_count] <= data_in;
        log_count <= log_count + 1;
      end
    end else begin
      case (phase)
        P_IDLE: ;
        P_SETUP:
          begin
            index <= index + 1;
            if (index + 1 == setup_len) begin
              phase <= P_TEST;
              index <= 0;
            end
          end
        P_TEST:
          if (at_next) begin
            index <= 1;
            phase <= P_CAPTURE;
          end else
            fetched <= 1;
        P_CAPTURE:
          if (index != 18) index <= index + 1;
      endcase
    end
  end

  case (host)
    H_COMMAND:
      begin
        count <= 0;
        part <= 0;
        if (fifo_ready) begin
          fifo_out <= fifo_out + 1;
          if (fifo_data == "T") host <= H_SETUP_LEN;
          if (fifo_data == "?") begin tx_data <= "S"; tx_start <= 1; end
          if (fifo_data == "L") host <= H_LED;
        end
      end
    H_LED:
      if (fifo_ready) begin
        fifo_out <= fifo_out + 1;
        rgb <= { rgb[15:0], fifo_data };
        part <= part + 1;
        if (part == 2) begin
          tx_data <= "K";
          tx_start <= 1;
          host <= H_COMMAND;
        end
      end
    H_SETUP_LEN:
      if (fifo_ready) begin
        fifo_out <= fifo_out + 1;
        setup_len <= fifo_data;
        host <= H_SETUP;
      end
    H_SETUP:
      if (fifo_ready) begin
        fifo_out <= fifo_out + 1;
        setup[count] <= fifo_data;
        count <= count + 1;
        if (count + 1 == setup_len) begin count <= 0; host <= H_NEXT; end
      end
    H_NEXT:
      if (fifo_ready) begin
        fifo_out <= fifo_out + 1;
        next <= { fifo_data, next[23:8] };
        part <= part + 1;
        if (part == 2) begin part <= 0; host <= H_ENTRY_LEN; end
      end
    H_ENTRY_LEN:
      if (fifo_ready) begin
        fifo_out <= fifo_out + 1;
        entry_len <= fifo_data;
        host <= H_ENTRY;
      end
    H_ENTRY:
      if (fifo_ready) begin
        fifo_out <= fifo_out + 1;
        part <= part + 1;
        if (part == 3) begin
          entry_data[count[5:0]] <= fifo_data;
          count <= count + 1;
          if (count + 1 == entry_len) begin count <= 0; host <= H_START; end
        end else
          entry_address[count[5:0]] <= { fifo_data, entry_address[count[5:0]][23:8] };
      end
    H_START:
      if (alive && !bus_enable) begin
        phase <= P_SETUP;
        index <= 0;
        fetched <= 0;
        log_count <= 0;
        missed <= 0;
        timer <= 0;
        host <= H_RUN;
      end
    H_RUN:
      begin
        timer <= timer + 1;
        if (log_count == LOG || timer == TIMEOUT) begin
          status <= log_count == LOG ? 1 : 2;
          phase <= P_IDLE;
          if (log_count != LOG) reset_count <= 15;
          count <= 0;
          host <= H_ANSWER;
        end
      end
    H_ANSWER:
      if (tx_idle && !tx_start) begin
        tx_start <= 1;
        count <= count + 1;
        case (count)
          0: tx_data <= status;
          1: tx_data <= sp[7:0];
          2: tx_data <= sp[15:8];
          3: tx_data <= missed;
          default: tx_data <= count < 4 + LOG ? log[count - 4] : entry_data[count - 4 - LOG];
        endcase
        if (count + 1 == 4 + LOG + entry_len) host <= H_COMMAND;
      end
  endcase
end

endmodule
