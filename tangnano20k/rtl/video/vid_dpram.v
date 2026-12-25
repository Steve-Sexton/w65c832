// vid_dpram.v - 8-bit dual-port block RAM, two independent clocks.
//   Port A: read/write (CPU clock). Read data is registered (1 clock latency)
//           and holds its value during a write ("no change" mode), which maps
//           straight onto Gowin BSRAM WRITE_MODE 0 with no extra logic.
//   Port B: read only (pixel clock), 1 clock latency.
// No byte enables are used (apicula lists byte-enable BSRAM modes as broken,
// YosysHQ/apicula issue #652). yosys maps a 4096 x 8 instance to two DPB in
// 4096 x 4 mode and the 9600 x 8 bitmap to five DPX9B in 2048 x 9 mode.
// From the TangNano9K project (MIT, Copyright (c) 2026 Steve Sexton, see LICENSE).
`timescale 1ns / 1ps
`default_nettype none

module vid_dpram #(
    parameter AW    = 12,
    parameter DEPTH = 4096,
    parameter INIT  = ""        // $readmemh file ("" = no init: 0 in hardware)
) (
    input  wire          clka,
    input  wire          ena,
    input  wire          wea,
    input  wire [AW-1:0] addra,
    input  wire [7:0]    dina,
    output reg  [7:0]    douta,
    input  wire          clkb,
    input  wire [AW-1:0] addrb,
    output reg  [7:0]    doutb
);
    reg [7:0] mem [0:DEPTH-1];

    initial begin
        if (INIT != "") $readmemh(INIT, mem);
        douta = 8'h00;
        doutb = 8'h00;
    end

    always @(posedge clka) begin
        if (ena) begin
            if (wea) mem[addra] <= dina;
            else     douta      <= mem[addra];
        end
    end

    always @(posedge clkb) begin
        doutb <= mem[addrb];
    end
endmodule

`default_nettype wire
