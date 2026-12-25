// vid_dpram.v - 8-bit dual-port block RAM, two independent clocks.
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see LICENSE),
// here made of parts of 2048 x 8 bits.
//   Port A: read/write (CPU clock). Read data is valid in the clock after the address.
//   Port B: read only (pixel clock), 1 clock latency.
//
// Rules for block RAM on this board, from the README and the apicula issues 647, 649
// and 650. Each part is one block that follows them:
//   - 8 bits wide. yosys makes a 4096 x 8 memory from 4 bit wide blocks. On this board,
//     writes to narrow (1 bit) blocks also changed other bytes. 8 bit blocks do not.
//   - no byte enables
//   - no output register in the block
//   - always enabled, so nothing needs an output that keeps its value
// A write on port A and a read of the same byte on port B at the same time gives an
// unknown value on port B. For the text: from line 480 to line 511 the pixel port reads
// rows 30 and 31, so write rows 0 to 29 in this time.
//
// Contents at start: <INIT>_0.hex, <INIT>_1.hex and so on, one file for each part.
`timescale 1ns / 1ps
`default_nettype none

module vid_dpram #(
    parameter AW    = 12,
    parameter DEPTH = 4096,
    parameter INIT  = ""        // $readmemh files ("" = no init: 0 in hardware)
) (
    input  wire          clka,
    input  wire          ena,
    input  wire          wea,
    input  wire [AW-1:0] addra,
    input  wire [7:0]    dina,
    output wire [7:0]    douta,
    input  wire          clkb,
    input  wire [AW-1:0] addrb,
    output wire [7:0]    doutb
);
    localparam PARTS = (DEPTH + 2047) / 2048;

    wire [7:0] outa [0:PARTS-1];
    wire [7:0] outb [0:PARTS-1];
    reg [AW-12:0] parta = 0;
    reg [AW-12:0] partb = 0;
    always @(posedge clka) parta <= addra[AW-1:11];
    always @(posedge clkb) partb <= addrb[AW-1:11];
    assign douta = outa[parta];
    assign doutb = outb[partb];

    genvar i;
    generate
        for (i = 0; i < PARTS; i = i + 1) begin : g_part
            vid_dpram_part #(.FILE(INIT == "" ? "" : {INIT, "_", 8'd48 + i[7:0], ".hex"})) u_part (
                .clka(clka), .wea(ena && wea && addra[AW-1:11] == i), .addra(addra[10:0]),
                .dina(dina), .douta(outa[i]),
                .clkb(clkb), .addrb(addrb[10:0]), .doutb(outb[i]));
        end
    endgenerate
endmodule

module vid_dpram_part #(
    parameter FILE = ""
) (
    input  wire        clka,
    input  wire        wea,
    input  wire [10:0] addra,
    input  wire [7:0]  dina,
    output reg  [7:0]  douta,
    input  wire        clkb,
    input  wire [10:0] addrb,
    output reg  [7:0]  doutb
);
    reg [7:0] mem [0:2047];

    initial begin
        if (FILE != "") $readmemh(FILE, mem);
        douta = 8'h00;
        doutb = 8'h00;
    end

    always @(posedge clka) begin
        if (wea) mem[addra] <= dina;
        else     douta      <= mem[addra];
    end

    always @(posedge clkb) doutb <= mem[addrb];
endmodule

`default_nettype wire
