// video_core.v - text + bitmap video controller with a CPU memory-mapped port.
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see LICENSE),
// with other default values: no bitmap, empty text, font in this folder.
//
// Picture (640x480 @ 60 Hz):
//   * Text:   80 x 30 cells of 8 x 16 pixels, 256-glyph RAM font (CP437 order,
//             CPU-writable), per-cell attribute byte {bg[3:0], fg[3:0]},
//             hardware row scroll (32-row ring buffer), hardware cursor.
//   * Bitmap: 9600-byte frame buffer, shown either as
//               mode 0: 320 x 240 x 1 bpp (each pixel 2x2), two colour indexes
//               mode 1: 160 x 120 x 4 bpp (each pixel 4x4), 16 colour indexes
//   * Text can be drawn over the bitmap: with OVERLAY set, cells whose
//     background index equals KEY are transparent.
//   * 16-entry palette of 12-bit RGB (RGB444, expanded to 8 bits per channel).
//
// CPU port (cpu_clk domain, any frequency, unrelated to the pixel clock):
//   synchronous slave, 8-bit data, 15-bit byte address (32 KB window).
//   A write happens on the cpu_clk edge where cpu_en & cpu_we.
//   A read is requested with cpu_en & !cpu_we; cpu_rdata is valid on the
//   following cycle only (1 clock latency, like a synchronous block RAM). The CPU
//   never waits: the pixel side has its own RAM
//   ports, so neither side stalls the other.
//
//   0x0000-0x0FFF  TEXT  character codes, address = row*128 + col
//                  (row 0..31, col 0..79; cols 80..127 are spare RAM)
//   0x1000-0x1FFF  ATTR  attributes, same layout: bits 7:4 bg, 3:0 fg
//   0x2000-0x2FFF  FONT  glyph rows, address = char*16 + row, bit 7 = left
//   0x3000-0x303F  REGS  (see below, mirrored every 64 bytes up to 0x3FFF)
//   0x4000-0x657F  BITMAP 9600 bytes, address = 0x4000 + y*40 + x/8 (mode 0)
//                  or 0x4000 + y*80 + x/2 (mode 1, high nibble = left pixel)
//
//   REGS (offset from 0x3000):
//   0x00 CTRL    b0 TEXT_EN  b1 GFX_EN  b2 GFX_MODE (0 = 320x240x1,
//                1 = 160x120x4)  b3 OVERLAY  b4 CURSOR_EN  b5 CURSOR_BLINK
//                b6 IRQ_EN (cpu_irq = VBL_FLAG & IRQ_EN)
//   0x01 GFXCOL  b3:0 colour index of 0-bits, b7:4 of 1-bits (mode 0)
//   0x02 KEY     b3:0 transparent text background index (OVERLAY)
//                b7:4 backdrop index (shown where neither text nor bitmap)
//   0x03 SCROLL  b4:0 text buffer row shown on screen row 0 (rows wrap at 32)
//   0x04 CUR_X   b6:0 cursor column (0..79)
//   0x05 CUR_Y   b4:0 cursor buffer row (0..31, same row numbering as TEXT)
//   0x06 STATUS  read: b0 VBLANK (live, synchronised), b7 VBL_FLAG (set at the
//                start of every vertical blank); write 1 to b7 clears VBL_FLAG
//   0x07 FRAME_L frame counter (+1 at every vblank start), low byte
//   0x08 FRAME_H frame counter high byte
//   0x0F ID      reads 0x56 ('V')
//   0x20-0x3F    PALETTE: entry n at 0x20+2n: low byte {G[3:0],B[3:0]},
//                high byte {4'b0, R[3:0]}  (12-bit 0x0RGB, little endian)
//
// Control registers 0x00-0x05 take effect at the next vertical blank
// (tear-free); palette writes take effect immediately.
//
// Pixel pipeline (pix_clk): timing (S0) -> text/attr/bitmap RAM (S1) ->
// font RAM (S2) -> colour index (S3) -> palette RGB (S4 = outputs).
`timescale 1ns / 1ps
`default_nettype none

module video_core #(
    parameter FONT_INIT     = "rtl/video/font",
    parameter TEXT_INIT     = "",           // <name>_0.hex and so on, "" = zeros
    parameter ATTR_INIT     = "",
    parameter BMP_INIT      = "",
    parameter ENABLE_GFX    = 0,            // 1 adds the bitmap (5 BSRAM)
    parameter PAGES         = 1,            // 2: text and colors of two pages, in the
                                            // order of ../screen_place.v, no scroll
    parameter [7:0] CTRL_RESET   = 8'h31,   // text on, cursor on + blink
    parameter [7:0] GFXCOL_RESET = 8'hF0,   // 1-bits white, 0-bits black
    parameter [7:0] KEY_RESET    = 8'h00,
    parameter [4:0] SCROLL_RESET = 5'd0,
    parameter [6:0] CURX_RESET   = 7'd0,
    parameter [4:0] CURY_RESET   = 5'd0,
    parameter BLINK_BIT     = 5             // cursor blinks every 2^BLINK_BIT frames
) (
    // ---- CPU port (cpu_clk domain) ----
    input  wire        cpu_clk,
    input  wire        cpu_rst,
    input  wire        cpu_en,
    input  wire        cpu_we,
    input  wire [14:0] cpu_addr,
    input  wire [7:0]  cpu_wdata,
    output reg  [7:0]  cpu_rdata,
    output wire        cpu_irq,
    // ---- pixel side (pix_clk domain) ----
    input  wire        pix_clk,
    input  wire        pix_rst,
    output reg  [7:0]  red,
    output reg  [7:0]  green,
    output reg  [7:0]  blue,
    output reg         hsync,
    output reg         vsync,
    output reg         de,
    output wire        vblank,        // pixel-domain vblank (for LEDs etc.)
    // ---- for a second picture source (see ../monitor_window.v) ----
    input  wire        page,          // 1 = page 2, any clock. Shown from the next
                                      // vertical blank on, so never inside a frame
    output reg         page_shown = 0,
    output wire [10:0] x,             // 4 clocks before red, green and blue
    output wire [9:0]  y
);
    // =====================================================================
    // CPU-domain registers
    // =====================================================================
    localparam R_TEXT = 2'd0, R_ATTR = 2'd1, R_FONT = 2'd2, R_REGS = 2'd3;

    wire       is_bmp = cpu_addr[14];
    wire [1:0] region = cpu_addr[13:12];
    wire       wr     = cpu_en &  cpu_we;
    wire       rd     = cpu_en & ~cpu_we;

    reg [7:0]  r_ctrl   = CTRL_RESET;
    reg [7:0]  r_gfxcol = GFXCOL_RESET;
    reg [7:0]  r_key    = KEY_RESET;
    reg [4:0]  r_scroll = SCROLL_RESET;
    reg [6:0]  r_curx   = CURX_RESET;
    reg [4:0]  r_cury   = CURY_RESET;
    reg [15:0] r_frame  = 16'd0;
    reg        r_vflag  = 1'b0;

    // palette: 16 x 12-bit, kept in flip-flops (read asynchronously by the
    // pixel side; quasi-static, a write can disturb at most one pixel)
    (* ram_style = "logic" *) reg [3:0] pal_r [0:15];
    (* ram_style = "logic" *) reg [3:0] pal_g [0:15];
    (* ram_style = "logic" *) reg [3:0] pal_b [0:15];

    // default palette: the standard 16 CGA/EGA/VGA text colours
    localparam [191:0] PAL_DEFAULT = {
        12'hFFF, 12'hFF5, 12'hF5F, 12'hF55, 12'h5FF, 12'h5F5, 12'h55F, 12'h555,
        12'hAAA, 12'hA50, 12'hA0A, 12'hA00, 12'h0AA, 12'h0A0, 12'h00A, 12'h000 };

    integer p;
    initial begin
        for (p = 0; p < 16; p = p + 1) begin
            pal_r[p] = PAL_DEFAULT[p*12+8 +: 4];
            pal_g[p] = PAL_DEFAULT[p*12+4 +: 4];
            pal_b[p] = PAL_DEFAULT[p*12+0 +: 4];
        end
    end

    // vblank -> CPU domain (2-flop synchroniser + edge detect)
    reg  pix_vblank_r;              // registered pixel-domain source
    reg  [2:0] vb_sync = 3'b000;
    always @(posedge cpu_clk) vb_sync <= {vb_sync[1:0], pix_vblank_r};
    wire vb_cpu  = vb_sync[1];
    wire vb_rise = vb_sync[1] & ~vb_sync[2];

    wire reg_wr = wr & ~is_bmp & (region == R_REGS);

    always @(posedge cpu_clk) begin
        if (cpu_rst) begin
            r_ctrl   <= CTRL_RESET;
            r_gfxcol <= GFXCOL_RESET;
            r_key    <= KEY_RESET;
            r_scroll <= SCROLL_RESET;
            r_curx   <= CURX_RESET;
            r_cury   <= CURY_RESET;
            r_frame  <= 16'd0;
            r_vflag  <= 1'b0;
        end else begin
            if (vb_rise) r_frame <= r_frame + 16'd1;
            if (vb_rise)
                r_vflag <= 1'b1;
            else if (reg_wr && cpu_addr[5:0] == 6'h06 && cpu_wdata[7])
                r_vflag <= 1'b0;
            if (reg_wr && !cpu_addr[5]) begin
                case (cpu_addr[4:0])
                    5'h00: r_ctrl   <= cpu_wdata;
                    5'h01: r_gfxcol <= cpu_wdata;
                    5'h02: r_key    <= cpu_wdata;
                    5'h03: r_scroll <= cpu_wdata[4:0];
                    5'h04: r_curx   <= cpu_wdata[6:0];
                    5'h05: r_cury   <= cpu_wdata[4:0];
                    default: ;
                endcase
            end
        end
    end

    always @(posedge cpu_clk) begin
        if (reg_wr && cpu_addr[5]) begin
            if (!cpu_addr[0]) begin
                pal_g[cpu_addr[4:1]] <= cpu_wdata[7:4];
                pal_b[cpu_addr[4:1]] <= cpu_wdata[3:0];
            end else begin
                pal_r[cpu_addr[4:1]] <= cpu_wdata[3:0];
            end
        end
    end

    assign cpu_irq = r_vflag & r_ctrl[6];

    // register read data (1 clock, like the RAMs)
    reg [7:0] reg_rdata;
    always @(posedge cpu_clk) begin
        if (rd) begin
            if (cpu_addr[5])
                reg_rdata <= cpu_addr[0] ? {4'h0, pal_r[cpu_addr[4:1]]}
                                         : {pal_g[cpu_addr[4:1]], pal_b[cpu_addr[4:1]]};
            else case (cpu_addr[4:0])
                5'h00: reg_rdata <= r_ctrl;
                5'h01: reg_rdata <= r_gfxcol;
                5'h02: reg_rdata <= r_key;
                5'h03: reg_rdata <= {3'b000, r_scroll};
                5'h04: reg_rdata <= {1'b0, r_curx};
                5'h05: reg_rdata <= {3'b000, r_cury};
                5'h06: reg_rdata <= {r_vflag, 6'b000000, vb_cpu};
                5'h07: reg_rdata <= r_frame[7:0];
                5'h08: reg_rdata <= r_frame[15:8];
                5'h0F: reg_rdata <= 8'h56;
                default: reg_rdata <= 8'h00;
            endcase
        end
    end

    // =====================================================================
    // Pixel domain: control shadow registers (CDC)
    // =====================================================================
    // Stage 1 samples the CPU registers every pixel clock; the shadow copy is
    // loaded from stage 1 only once per frame (start of vblank), so any
    // metastability has a whole pixel clock to resolve and the picture never
    // changes mid-frame.
    localparam CW = 8 + 8 + 8 + 5 + 7 + 5;
    wire [CW-1:0] ctl_cpu   = {r_ctrl, r_gfxcol, r_key, r_scroll, r_curx, r_cury};
    wire [CW-1:0] ctl_reset = {CTRL_RESET, GFXCOL_RESET, KEY_RESET, SCROLL_RESET, CURX_RESET, CURY_RESET};
    reg  [CW-1:0] ctl_meta  = {CTRL_RESET, GFXCOL_RESET, KEY_RESET, SCROLL_RESET, CURX_RESET, CURY_RESET};
    reg  [CW-1:0] ctl       = {CTRL_RESET, GFXCOL_RESET, KEY_RESET, SCROLL_RESET, CURX_RESET, CURY_RESET};

    wire [7:0] s_ctrl   = ctl[CW-1 -: 8];
    wire [7:0] s_gfxcol = ctl[CW-9 -: 8];
    wire [7:0] s_key    = ctl[CW-17 -: 8];
    wire [4:0] s_scroll = ctl[CW-25 -: 5];
    wire [6:0] s_curx   = ctl[CW-30 -: 7];
    wire [4:0] s_cury   = ctl[CW-37 -: 5];

    wire text_en  = s_ctrl[0];
    wire gfx_en   = s_ctrl[1] && (ENABLE_GFX != 0);
    wire mode4    = s_ctrl[2];
    wire overlay  = s_ctrl[3];
    wire cur_en   = s_ctrl[4];
    wire cur_blk  = s_ctrl[5];

    // =====================================================================
    // Pixel domain: timing (stage 0)
    // =====================================================================
    wire [10:0] h0;
    wire [9:0]  v0;
    wire        hs0, vs0, de0, vb0, fs0;

    video_timing u_timing (
        .clk(pix_clk), .rst(pix_rst),
        .hcount(h0), .vcount(v0), .hsync(hs0), .vsync(vs0), .de(de0),
        .vblank(vb0), .frame_start(fs0)
    );

    reg       vb0_d = 1'b1;
    reg [5:0] blink_cnt = 6'd0;
    always @(posedge pix_clk) begin
        vb0_d        <= vb0;
        pix_vblank_r <= vb0;
        ctl_meta     <= ctl_cpu;
        if (pix_rst) begin
            ctl       <= ctl_reset;
            blink_cnt <= 6'd0;
        end else if (vb0 && !vb0_d) begin
            ctl       <= ctl_meta;
            blink_cnt <= blink_cnt + 6'd1;
        end
    end
    initial pix_vblank_r = 1'b1;

    reg page_meta = 0;
    always @(posedge pix_clk) begin
        page_meta <= page;
        if (vb0 && !vb0_d) page_shown <= page_meta;
    end
    assign x = h0;
    assign y = v0;
    assign vblank = pix_vblank_r;

    // text RAM address: buffer row = screen row + scroll (mod 32)
    wire [4:0]  brow0  = v0[8:4] + s_scroll;
    wire [6:0]  col0   = h0[9:3];
    wire [11:0] taddr0;
    generate
        if (PAGES > 1)
            screen_place u_place (.page(page_shown), .row(v0[8:4]), .column(col0), .place(taddr0));
        else
            assign taddr0 = {brow0, col0};
    endgenerate

    // bitmap address: y*40 + byte column (both modes share the multiplier)
    wire [7:0]  gy0    = mode4 ? {v0[8:2], 1'b0} : v0[8:1];
    wire [13:0] gbase0 = {1'b0, gy0, 5'b00000} + {3'b000, gy0, 3'b000};
    wire [6:0]  gcol0  = mode4 ? h0[9:3] : {1'b0, h0[9:4]};
    wire [13:0] baddr0 = gbase0 + {7'd0, gcol0};

    wire cur0 = cur_en && (col0 == s_curx) && (brow0 == s_cury) &&
                (v0[3:1] == 3'b111) && (!cur_blk || blink_cnt[BLINK_BIT]);

    // =====================================================================
    // RAMs (port A = CPU, port B = pixel)
    // =====================================================================
    wire [7:0] text_a, attr_a, font_a, bmp_a;
    wire [7:0] char1, attr1, bmp1, font2;
    wire [11:0] faddr1;

    wire en_text = cpu_en & ~is_bmp & (region == R_TEXT);
    wire en_attr = cpu_en & ~is_bmp & (region == R_ATTR);
    wire en_font = cpu_en & ~is_bmp & (region == R_FONT);
    wire en_bmp  = cpu_en &  is_bmp;

    vid_dpram #(.AW(12), .DEPTH(4096), .INIT(TEXT_INIT)) u_text (
        .clka(cpu_clk), .ena(en_text), .wea(cpu_we), .addra(cpu_addr[11:0]),
        .dina(cpu_wdata), .douta(text_a),
        .clkb(pix_clk), .addrb(taddr0), .doutb(char1));

    vid_dpram #(.AW(12), .DEPTH(4096), .INIT(ATTR_INIT)) u_attr (
        .clka(cpu_clk), .ena(en_attr), .wea(cpu_we), .addra(cpu_addr[11:0]),
        .dina(cpu_wdata), .douta(attr_a),
        .clkb(pix_clk), .addrb(taddr0), .doutb(attr1));

    vid_dpram #(.AW(12), .DEPTH(4096), .INIT(FONT_INIT)) u_font (
        .clka(cpu_clk), .ena(en_font), .wea(cpu_we), .addra(cpu_addr[11:0]),
        .dina(cpu_wdata), .douta(font_a),
        .clkb(pix_clk), .addrb(faddr1), .doutb(font2));

    generate
        if (ENABLE_GFX != 0) begin : g_bmp
            vid_dpram #(.AW(14), .DEPTH(9600), .INIT(BMP_INIT)) u_bmp (
                .clka(cpu_clk), .ena(en_bmp), .wea(cpu_we), .addra(cpu_addr[13:0]),
                .dina(cpu_wdata), .douta(bmp_a),
                .clkb(pix_clk), .addrb(baddr0), .doutb(bmp1));
        end else begin : g_nobmp
            assign bmp_a = 8'h00;
            assign bmp1  = 8'h00;
        end
    endgenerate

    // CPU read mux (select delayed to match the 1-clock RAM/reg latency)
    reg [2:0] rsel = 3'd0;
    always @(posedge cpu_clk) if (rd) rsel <= is_bmp ? 3'd4 : {1'b0, region};
    always @(*) begin
        case (rsel)
            3'd0:    cpu_rdata = text_a;
            3'd1:    cpu_rdata = attr_a;
            3'd2:    cpu_rdata = font_a;
            3'd3:    cpu_rdata = reg_rdata;
            default: cpu_rdata = bmp_a;
        endcase
    end

    // =====================================================================
    // Pixel pipeline
    // =====================================================================
    // S1: char/attr/bitmap bytes arrive
    reg [3:0] line1 = 0;
    reg [3:0] hx1 = 0;
    reg       cur1 = 0, de1 = 0, hs1 = 1, vs1 = 1;
    always @(posedge pix_clk) begin
        line1 <= v0[3:0];
        hx1   <= h0[3:0];
        cur1  <= cur0;
        de1   <= de0;
        hs1   <= hs0;
        vs1   <= vs0;
    end
    assign faddr1 = {char1, line1};

    wire [3:0] gidx1 = mode4 ? (hx1[2] ? bmp1[3:0] : bmp1[7:4])
                             : (bmp1[~hx1[3:1]] ? s_gfxcol[7:4] : s_gfxcol[3:0]);

    // S2: glyph row arrives
    reg [7:0] attr2 = 0;
    reg [3:0] gidx2 = 0;
    reg [2:0] px2 = 0;
    reg       cur2 = 0, de2 = 0, hs2 = 1, vs2 = 1;
    always @(posedge pix_clk) begin
        attr2 <= attr1;
        gidx2 <= gidx1;
        px2   <= hx1[2:0];
        cur2  <= cur1;
        de2   <= de1;
        hs2   <= hs1;
        vs2   <= vs1;
    end

    wire       pix_on = font2[~px2] | cur2;
    wire [3:0] fg2    = attr2[3:0];
    wire [3:0] bg2    = attr2[7:4];
    wire       bg_see = !(overlay && gfx_en && bg2 == s_key[3:0]);

    // S3: colour index
    reg [3:0] cidx3 = 0;
    reg       de3 = 0, hs3 = 1, vs3 = 1;
    always @(posedge pix_clk) begin
        if (text_en && pix_on)        cidx3 <= fg2;
        else if (text_en && bg_see)   cidx3 <= bg2;
        else if (gfx_en)              cidx3 <= gidx2;
        else                          cidx3 <= s_key[7:4];
        de3 <= de2;
        hs3 <= hs2;
        vs3 <= vs2;
    end

    // S4: palette -> RGB888 (outputs)
    initial begin red = 0; green = 0; blue = 0; hsync = 1; vsync = 1; de = 0; end
    always @(posedge pix_clk) begin
        red   <= de3 ? {pal_r[cidx3], pal_r[cidx3]} : 8'h00;
        green <= de3 ? {pal_g[cidx3], pal_g[cidx3]} : 8'h00;
        blue  <= de3 ? {pal_b[cidx3], pal_b[cidx3]} : 8'h00;
        hsync <= hs3;
        vsync <= vs3;
        de    <= de3;
    end
endmodule

`default_nettype wire
