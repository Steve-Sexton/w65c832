// Minimal SPI-mode SD card model for simulating upstream sd_card.v.
// Supports what sd_card.v uses: CMD0 (R1 = 0x01), CMD1 (R1 = 0x00, after
// reporting 0x01 "idle" INIT_BUSY times) and CMD17 single block read with
// byte addressing (R1 0x00, a few 0xFF, token 0xFE, 512 data bytes, 2 CRC).
// SPI mode 0: MOSI sampled on rising SCLK, MISO changes on falling SCLK.
// Card contents: IMAGE_FILE, one hex byte per line ($readmemh), 512 B blocks.
`timescale 1ns/1ps
module sd_card_model
#(parameter IMAGE_FILE = "build/sd_image.txt",
  parameter BLOCKS     = 512,
  parameter INIT_BUSY  = 2,
  parameter WAIT       = 2,         // 0xFF bytes between R1 and the token
  // 1: a card that looks at chip select only when SCLK rises, and that needs the 8 clocks
  // of the SD specification (part 1, 4.4) after each command. Without 8 pulses with chip
  // select high since the last command it does not see the next one and never answers.
  parameter STRICT     = 0)
(
  input  sclk,
  input  mosi,
  input  cs_n,
  output miso
);

reg [7:0] image [0:BLOCKS*512-1];
initial $readmemh(IMAGE_FILE, image);

reg [7:0] rx_shift = 8'hff;
reg [2:0] rx_bits = 0;
reg [7:0] cmd [0:5];
integer cmd_len = 0;

// Response queue.
reg [7:0] q [0:1023];
integer q_head = 0, q_tail = 0;
reg [7:0] tx_byte = 8'hff;
reg [2:0] tx_bit = 7;
reg miso_r = 1'b1;
reg deaf = 0;
assign miso = cs_n || deaf ? 1'b1 : miso_r;

// For STRICT and for test benches.
integer pulses = 0;             // SCLK pulses with chip select high, since it went high
integer too_early = 0;          // commands without 8 pulses before them
integer cut = 0;                // commands that ended before the last bit of the answer (with CRC)
reg sending = 0;                // a byte of the answer is on the way
always @(posedge sclk) if (cs_n) pulses = pulses + 1;
always @(negedge cs_n) begin
  if (pulses < 8) too_early = too_early + 1;
  deaf = STRICT && pulses < 8;
end

integer init_left = INIT_BUSY;
integer reads = 0;              // number of CMD17s served (for testbenches)
integer cmd_count = 0;
integer k;
reg [31:0] arg;

task push(input [7:0] b);
  begin q[q_tail % 1024] = b; q_tail = q_tail + 1; end
endtask

always @(posedge cs_n) begin
  pulses = 0;
  if (cmd_len != 0 || rx_bits != 0 || q_head < q_tail || sending) cut = cut + 1;
  sending = 0; rx_bits = 0; cmd_len = 0; q_head = 0; q_tail = 0; tx_byte = 8'hff; tx_bit = 7; miso_r = 1'b1;
end

always @(posedge sclk) if (!cs_n && !deaf) begin
  rx_shift = { rx_shift[6:0], mosi };
  rx_bits = rx_bits + 1;
  if (rx_bits == 0) begin
    // A whole byte arrived.
    sending = 0;
    if (cmd_len == 0 && rx_shift[7:6] == 2'b01) begin
      cmd[0] = rx_shift; cmd_len = 1;
    end else if (cmd_len > 0) begin
      cmd[cmd_len] = rx_shift; cmd_len = cmd_len + 1;
      if (cmd_len == 6) begin
        cmd_len = 0;
        cmd_count = cmd_count + 1;
        arg = { cmd[1], cmd[2], cmd[3], cmd[4] };
        push(8'hff);                                // N_CR = 1 byte
        case (cmd[0] & 8'h3f)
          0: push(cmd[5] == 8'h95 ? 8'h01 : 8'h09);     // checksum error
          1: begin
               if (init_left > 0) begin push(8'h01); init_left = init_left - 1; end
               else push(8'h00);
             end
          17: begin
               push(8'h00);
               for (k = 0; k < WAIT; k = k + 1) push(8'hff);
               push(8'hfe);
               for (k = 0; k < 512; k = k + 1) push(image[(arg + k) % (BLOCKS*512)]);
               push(8'h12); push(8'h34);               // CRC (ignored)
               reads = reads + 1;
             end
          default: push(8'h04);                         // illegal command
        endcase
      end
    end
  end
end

// The falling edge after rising edge i of a byte (rx_bits = i) presents bit
// 7-i; the one after the 8th rising edge (rx_bits wrapped to 0) loads the next
// byte and presents its MSB. Kept aligned to the host's byte boundaries.
always @(negedge sclk) if (!cs_n) begin
  if (rx_bits == 0) begin
    if (q_head < q_tail) begin tx_byte = q[q_head % 1024]; q_head = q_head + 1; sending = 1; end
    else tx_byte = 8'hff;
    miso_r = tx_byte[7];
  end else begin
    miso_r = tx_byte[7 - rx_bits];
  end
end

endmodule
