// Runs spec65832.v (not the core) on SingleStepTests vectors and on decimal
// sums. Used by check_spec.py.
`timescale 1ns/1ps
module spec_tb;
reg e16, e8;
reg [7:0] p, dbr, pbr;
reg [31:0] a, x, y;
reg [15:0] s, d, pc;
reg [71:0] rd;
wire [3:0] nr, nrb;
wire [215:0] ra;
wire [2:0] nw;
wire [95:0] wa;
wire [31:0] wd, o_a, o_x, o_y;
wire o_e16, o_e8;
wire [7:0] o_p, o_dbr, o_pbr;
wire [15:0] o_s, o_d, o_pc;
spec65832 spec (.kind(2'd0), .e16(e16), .e8(e8), .p(p), .a(a), .x_raw(x), .y_raw(y), .s(s), .d(d), .pc(pc),
  .dbr(dbr), .pbr(pbr), .rd(rd), .nr(nr), .nrb(nrb), .ra(ra), .nw(nw), .wa(wa), .wd(wd),
  .o_e16(o_e16), .o_e8(o_e8), .o_p(o_p), .o_a(o_a), .o_x(o_x), .o_y(o_y), .o_s(o_s), .o_d(o_d),
  .o_pc(o_pc), .o_dbr(o_dbr), .o_pbr(o_pbr));

reg [7:0] mem [0:16777215];
integer stamp [0:16777215];
integer f, n, i, k, r, id = 0, op, e, adr, val, pass = 0, bad, nbad;
integer v [0:8];
integer w [0:8];
integer la [0:31];
integer lv [0:31];
reg [8*256-1:0] name;
initial begin
  if ($value$plusargs("in=%s", name)) begin
    for (i = 0; i < 16777216; i = i + 1) stamp[i] = 0;
    f = $fopen(name, "r");
    while ($fscanf(f, "%h %h", op, e) == 2) begin
      id = id + 1;
      for (i = 0; i < 9; i = i + 1) r = $fscanf(f, "%h", v[i]);
      r = $fscanf(f, "%h", n);
      for (i = 0; i < n; i = i + 1) begin r = $fscanf(f, "%h %h", adr, val); mem[adr] = val; stamp[adr] = id; end
      for (i = 0; i < 9; i = i + 1) r = $fscanf(f, "%h", w[i]);
      pc = v[0]; s = v[1]; p = v[2]; a = v[3]; x = v[4]; y = v[5]; dbr = v[6]; d = v[7]; pbr = v[8];
      e16 = 1; e8 = e; rd = 0;
      bad = 0;
      for (i = 0; i < 9; i = i + 1) begin
        #1;
        if (i < nr) begin
          adr = ra[24*i +: 24];
          if (stamp[adr] != id) bad[0] = 1;       // a read that the vector does not have
          rd[8*i +: 8] = mem[adr];
        end
      end
      #1;
      for (i = 0; i < nw; i = i + 1) begin
        adr = wa[24*i +: 24];
        mem[adr] = wd[8*i +: 8];
      end
      if (o_pc != w[0][15:0]) bad[2] = 1;
      if (o_s != w[1][15:0]) bad[3] = 1;
      if (o_p != w[2][7:0]) bad[4] = 1;
      if (o_a != w[3]) bad[5] = 1;
      if (o_x != w[4]) bad[6] = 1;
      if (o_y != w[5]) bad[7] = 1;
      if (o_dbr != w[6][7:0]) bad[8] = 1;
      if (o_d != w[7][15:0]) bad[9] = 1;
      if (o_pbr != w[8][7:0]) bad[10] = 1;
      r = $fscanf(f, "%h", n);
      for (i = 0; i < n; i = i + 1) begin
        r = $fscanf(f, "%h %h", adr, val);
        if (mem[adr] !== val[7:0]) bad[11] = 1;
        stamp[adr] = id;
      end
      for (i = 0; i < nw; i = i + 1)               // a write that the vector does not have
        if (stamp[wa[24*i +: 24]] != id) bad[1] = 1;
      $display("%02x %0d %03x", op[7:0], e, bad[11:0]);
    end
  end
  $finish;
end
endmodule
