// Writes to screens.txt what the CPU of the monitor design does and what goes to the
// screen, for run_monitor_tb.py. The lines of the file:
//   S <kind> <address> <flags> <A> <X> <Y> <S> <D> <PC> <PBR> <DBR> <E16 E8 P>
//                                an instruction (0), IRQ (1) or NMI (2) starts
//   O <opcode>                   the opcode of the instruction
//   R <address> <byte>           a read, also of the instruction
//   W <address> <byte>           a write
//   P <step> <A> <X> <Y> <S> <D> <PC> <PBR> <DBR> <E16 E8 P> <state> <opcode> <clocks>
//                                the copy of the registers. step = 1: after an instruction,
//                                but not during a reset. clocks: since the reset, without
//                                those in which the CPU is held before an instruction
//   B <speed> <status> <reason> <hits> <types> <addresses> <opcode> <switches> <S1> <S2>
//     <IRQ> <masked> <NMI> <window set> <window> <page> <full>   the painter starts. The
//                                rest of the values. page: 0 or 1. full: at full speed
//   U <byte>                     a byte of the program comes from its serial port
//   L <byte>                     a byte comes to the text LCD
//   K                            the painter starts to copy these texts
//   E                            the painter is ready
//   Z                            reset of the CPU
`timescale 1ns/1ps
module monitor_log(input clk, input integer out);
integer cpu_clocks = 0;
reg painting_last = 0, reset_last = 0;
wire step = `SYSTEM.cpu.cpu_enable && !`SYSTEM.cpu.mem_bus_halted && !`SYSTEM.reset;
wire start = step && `SYSTEM.cpu.state == 2;
always @(posedge clk) if (out != 0) begin
  if (`SYSTEM.reset) cpu_clocks <= 0;
  else if (!`SYSTEM.cpu.dbg_hold && `SYSTEM.cpu.state >= 2) cpu_clocks <= cpu_clocks + 1;
  painting_last <= `SYSTEM.painting;
  reset_last <= `SYSTEM.reset;
  if (`SYSTEM.reset && !reset_last) $fwrite(out, "Z\n");
  if (painting_last && !`SYSTEM.painting) $fwrite(out, "E\n");
  if (`SYSTEM.copy)
    $fwrite(out, "P %b %h %h %h %h %h %h %h %h %h %0d %h %0d\n", `SYSTEM.step && !`SYSTEM.reset, `SYSTEM.cpu.reg_a,
            `SYSTEM.cpu.reg_x, `SYSTEM.cpu.reg_y, `SYSTEM.cpu.sp, `SYSTEM.cpu.dr, `SYSTEM.cpu.pc, `SYSTEM.cpu.pbr,
            `SYSTEM.cpu.dbr, `SYSTEM.cpu.flags[9:0], `SYSTEM.cpu.state, `SYSTEM.cpu.instruction, cpu_clocks);
  if (`SYSTEM.paint)
    $fwrite(out, "B %0d %0d %0d %h %h %h %h %h %b %b %b %b %b %b %h %b %b\n", `SYSTEM.speed, `SYSTEM.status,
            `SYSTEM.reason, `SYSTEM.hits, `SYSTEM.bp_types, `SYSTEM.bp_addresses, `SYSTEM.op_state,
            `SYSTEM.sw_state, `SYSTEM.s1_down, `SYSTEM.s2_down, `SYSTEM.irq, `SYSTEM.cpu.irq_masked,
            `SYSTEM.cpu.nmi_pending, `SYSTEM.window_set, `SYSTEM.window_address, `SYSTEM.page, `SYSTEM.full);
  if (`SYSTEM.copy_start) $fwrite(out, "K\n");
  if (`SYSTEM.sent_valid && !`SYSTEM.reset) $fwrite(out, "U %h\n", `SYSTEM.sent_byte);
  if (`SYSTEM.text_lcd.byte_done && !`SYSTEM.reset) $fwrite(out, "L %h\n", `SYSTEM.text_lcd.data);
  if (start)
    $fwrite(out, "S %0d %h%h %h %h %h %h %h %h %h %h %h %h\n", `SYSTEM.cpu.nmi_pending ? 2 : `SYSTEM.cpu.interrupt_request ? 1 : 0,
            `SYSTEM.cpu.pbr, `SYSTEM.cpu.pc, `SYSTEM.cpu.flags[9:0], `SYSTEM.cpu.reg_a,
            `SYSTEM.cpu.reg_x, `SYSTEM.cpu.reg_y, `SYSTEM.cpu.sp, `SYSTEM.cpu.dr, `SYSTEM.cpu.pc, `SYSTEM.cpu.pbr,
            `SYSTEM.cpu.dbr, `SYSTEM.cpu.flags[9:0]);
  if (step && `SYSTEM.cpu.mem_bus_enable && !`SYSTEM.cpu.mem_write_enable)
    $fwrite(out, "R %h %h\n", `SYSTEM.cpu.mem_address, `SYSTEM.cpu.mem_read);
  if (step && `SYSTEM.cpu.state == 3) $fwrite(out, "O %h\n", `SYSTEM.cpu.mem_read);
  if (step && `SYSTEM.cpu.mem_write_enable) $fwrite(out, "W %h %h\n", `SYSTEM.cpu.mem_address, `SYSTEM.cpu.mem_write);
end
endmodule
