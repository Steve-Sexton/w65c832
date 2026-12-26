// W65C832 FPGA Soft Processor
// License: MIT

// SD card reader with a buffer of more than one sector. It has the ports of
// sd_card.v and sends the same commands to the card. memory_bus.v uses it in
// place of sd_card.v when SD_SECTORS is defined.
//
//  - The buffer holds SECTORS sectors of 512 bytes. A new one takes the place
//    of the oldest one. Code that needs a few sectors in turn does not load
//    them again.
//  - The CPU goes on as soon as its byte is in the buffer. The other bytes of
//    the sector come while the CPU runs, also when it uses other memory.
//
// As in sd_card.v: the card is read only, the block size is 512 bytes, the CRC
// is not checked, there is no SDHC, and without a card the CPU waits for ever.
//
// The end of each transfer follows the SD Physical Layer Simplified
// Specification: a data block ends with 2 CRC bytes (7.3.3.2), and the card gets
// 8 more clocks before SCLK stops (4.4). Chip select is high in these 8 clocks.
// A card can look at chip select only when SCLK rises, so it needs them to see
// the end of a command. The CPU does not wait for this part, if it needs no
// other new sector.

module sd_cache
#(
  parameter CLOCK = 12000000,       // clk in Hz
  parameter SECTORS = 4             // 2, 4, 8 ...
)
(
  input [23:0] address,
  output reg [7:0] data_out,
  output reg busy,
  output reg spi_cs,
  output reg spi_clk,
  output spi_do,
  output reg [7:0] load_count,
  input  spi_di,
  input  enable,                    // a read. Do not set it for a write
  input  clk,
  input  reset
);

// SCLK stays at each level for this number of clocks: about 100kHz while the
// card starts, then 40ns or more (see sd_card.v).
localparam SLOW = CLOCK / 200000 + 2;
localparam FAST = CLOCK <= 50000000 ? 2 : (CLOCK + 24999999) / 25000000;

localparam STATE_OFF   = 0;         // no access to the card yet
localparam STATE_WAKE  = 1;         // 80 pulses with chip select high
localparam STATE_RESET = 2;         // CMD0
localparam STATE_INIT  = 3;         // CMD1
localparam STATE_IDLE  = 4;
localparam STATE_READ  = 5;         // CMD17, then the wait for the data token
localparam STATE_DATA  = 6;
localparam STATE_CRC   = 7;         // the last 2 bytes of the block
localparam STATE_REST  = 8;         // 8 pulses with chip select high, then next_state

// The number of sectors must be 2, 4, 8 ... No such module exists, so the build
// stops for any other number.
generate
  if (SECTORS < 2 || (SECTORS & (SECTORS - 1)) != 0)
    SD_SECTORS_must_be_2_or_4_or_8 wrong_number_of_sectors();
endgenerate

// ---- the buffer ----
localparam PLACE = $clog2(SECTORS);
(* no_rw_check *)
reg [7:0] memory [SECTORS*512-1:0];
reg [SECTORS*15-1:0] pages;         // the page (address 23:9) of each sector
reg [SECTORS-1:0] valid;            // the sector is complete
reg [PLACE-1:0] oldest;             // the place of the next load, or of the present one
reg [8:0] filled;                   // bytes of the present load that are in the buffer

reg [3:0] state;
reg [3:0] next_state;               // after STATE_REST

wire [14:0] page = address[23:9];
wire [SECTORS-1:0] same;            // this place has, or gets, the page of the address
wire [SECTORS-1:0] here;            // and it has the byte of the address
genvar i;
generate
  for (i = 0; i < SECTORS; i = i + 1) begin : places
    assign same[i] = pages[i*15 +: 15] == page;
    assign here[i] = same[i] && (valid[i] ||
      (state == STATE_DATA && oldest == i && address[8:0] < filled));
  end
endgenerate

wire hit = here != 0;
wire miss = enable && !hit;
reg [PLACE-1:0] place;              // the place with the byte
integer n;
always @ * begin
  place = 0;
  for (n = 0; n < SECTORS; n = n + 1)
    if (here[n]) place = place | n;
end

always @(posedge clk) begin
  data_out <= memory[{ place, address[8:0] }];

  if (reset) busy <= 0;
  else if (enable) busy <= !hit;
end

// ---- the card ----
reg [$clog2(SLOW)-1:0] timer;
reg [2:0] bits;                     // bits of this byte that are done
reg [3:0] bytes;                    // bytes that are done: to 9 in WAKE, to 7 in a command
reg [47:0] tx_buffer;               // after the command it sends ones
reg [7:0] rx_buffer;
reg release_card;                   // the command is done: chip select goes high

wire is_fast = state == STATE_IDLE || state == STATE_READ || state == STATE_DATA ||
               state == STATE_CRC || (state == STATE_REST && next_state == STATE_IDLE);
wire step = timer == 0;             // SCLK can change
wire byte_done = step && spi_clk && bits == 7;
assign spi_do = tx_buffer[47];

always @(posedge clk) begin
  timer <= !step ? timer - 1 : is_fast ? FAST - 1 : SLOW - 1;

  release_card <= 0;
  if (release_card) spi_cs <= 1;    // SCLK is low since the clock before

  if (reset) begin
    state      <= STATE_OFF;
    timer      <= SLOW - 1;
    spi_cs     <= 1;
    spi_clk    <= 0;
    tx_buffer  <= 48'hffffffffffff;
    bits       <= 0;
    bytes      <= 0;
    valid      <= 0;
    oldest     <= 0;
    filled     <= 0;
    load_count <= 0;
  end else if (state == STATE_OFF) begin
    if (miss) state <= STATE_WAKE;
  end else if (step) begin
    if (state == STATE_WAKE || state == STATE_REST || spi_cs == 0) begin
      // One half of an SCLK pulse. The card takes a bit when SCLK rises, and
      // puts out its next one when SCLK falls.
      spi_clk <= !spi_clk;

      if (spi_clk == 0) begin
        rx_buffer <= { rx_buffer[6:0], spi_di };
      end else begin
        tx_buffer <= { tx_buffer[46:0], 1'b1 };
        bits <= bits + 1;
      end
    end else begin
      // Chip select was high for one step or more: begin a command.
      case (state)
        STATE_RESET: tx_buffer <= 48'h400000000095;
        STATE_INIT:  tx_buffer <= 48'h410000000001;     // no CRC, end bit
        default:     tx_buffer <= { 16'h5100, page, 17'h1 };
      endcase

      if (state != STATE_IDLE) begin
        spi_cs <= 0;
      end else if (miss) begin
        spi_cs <= 0;
        state  <= STATE_READ;
        load_count <= load_count + 1;
        pages[oldest*15 +: 15] <= page;
        valid[oldest] <= 0;
      end
    end

    if (byte_done) begin
      bytes <= bytes + 1;

      case (state)
        STATE_WAKE:
          if (bytes == 9) begin
            state <= STATE_RESET;
            bytes <= 0;
          end
        STATE_RESET, STATE_INIT:
          // The answer is the second byte after the command. Without the right
          // answer the command goes out again.
          if (bytes == 7) begin
            next_state <= state == STATE_RESET ? (rx_buffer == 8'h01 ? STATE_INIT : STATE_RESET) :
                                                 (rx_buffer[0] == 0 ? STATE_IDLE : STATE_INIT);
            state <= STATE_REST;
            release_card <= 1;
            bytes <= 0;
          end
        STATE_READ:
          if (bytes == 7) begin
            // The answer, or no data yet, or the data token.
            bytes <= rx_buffer == 8'hfe ? 0 : 7;
            if (rx_buffer == 8'hfe) state <= STATE_DATA;
          end
        STATE_DATA:
          begin
            bytes  <= 0;
            filled <= filled + 1;

            if (filled == 511) begin
              state <= STATE_CRC;
              valid[oldest] <= 1;
              oldest <= oldest + 1;
            end
          end
        STATE_CRC:
          if (bytes == 1) begin
            state <= STATE_REST;
            next_state <= STATE_IDLE;
            release_card <= 1;
            bytes <= 0;
          end
        STATE_REST:
          begin
            state <= next_state;
            bytes <= 0;
          end
      endcase
    end
  end
end

always @(posedge clk)
  if (byte_done && state == STATE_DATA) memory[{ oldest, filled }] <= rx_buffer;

endmodule

