//-----------------------------------------------------------------------------
// tb_lockstep : golden (verif/golden) vs refactored (src) in lock step
//   Runs sim/tb_aes256_mini.v unchanged (it drives and checks the refactored
//   DUT) and attaches the golden core to the same input signals.  At every
//   falling clock edge it compares
//     - the output ports, and
//     - every register / storage element, paired as in verif/regmap.txt.
//   Any difference (including X vs 0/1) is an error.
//   (SystemVerilog 'final' is used for the summary: iverilog -g2012 / xsim.)
//
// "THE BEER-WARE LICENSE" (Revision 42): see LICENSE.
//-----------------------------------------------------------------------------
module tb_lockstep;

  tb_aes256_mini u_tb ();

  wire [7:0] g_d_out_r;
  wire       g_d_out_valid_r;

  aes256_mini_golden u_gold (
    .clk           (u_tb.clk),
    .reset_n       (u_tb.reset_n),
    .key_in        (u_tb.key_in),
    .d_in          (u_tb.d_in),
    .dk_valid      (u_tb.dk_valid),
    .enc1dec0      (u_tb.enc1dec0),
    .d_out_r       (g_d_out_r),
    .d_out_valid_r (g_d_out_valid_r)
  );

  integer ls_err = 0;
  integer ls_cyc = 0;
  integer j;

  task chk;
    input [8*24-1:0] name;
    input [7:0]      g;
    input [7:0]      r;
    begin
      if (g !== r) begin
        if (ls_err < 20)
          $display("LOCKSTEP MISMATCH cyc %0d %0s : golden=%h refactored=%h", ls_cyc, name, g, r);
        ls_err = ls_err + 1;
      end
    end
  endtask

  always @(negedge u_tb.clk) begin
    ls_cyc = ls_cyc + 1;
    chk("d_out_r",       g_d_out_r,         u_tb.dut.d_out_r);
    chk("d_out_valid_r", {7'd0, g_d_out_valid_r}, {7'd0, u_tb.dut.d_out_valid_r});
    chk("phase_r",  {5'd0, u_gold.phase_r}, {5'd0, u_tb.dut.u_ctrl.phase_r});
    chk("byte_r",   {4'd0, u_gold.byte_r},  {4'd0, u_tb.dut.u_ctrl.byte_r});
    chk("tap_r",    {6'd0, u_gold.tap_r},   {6'd0, u_tb.dut.u_ctrl.tap_r});
    chk("bit_r",    {6'd0, u_gold.bit_r},   {6'd0, u_tb.dut.u_ctrl.bitcnt_r});
    chk("rnd_r",    {4'd0, u_gold.rnd_r},   {4'd0, u_tb.dut.u_ctrl.round_r});
    chk("enc_r",    {7'd0, u_gold.enc_r},   {7'd0, u_tb.dut.u_ctrl.encrypt_r});
    chk("acc_r",    u_gold.acc_r,           u_tb.dut.u_dp.acc_r);
    chk("tmp_r",    u_gold.tmp_r,           u_tb.dut.u_key.t_r);
    for (j = 0; j < 32; j = j + 1)
      chk("st_mem", u_gold.st_mem[j], u_tb.dut.u_state.srl[j]);
    for (j = 0; j < 16; j = j + 1) begin
      chk("ke_mem", u_gold.ke_mem[j], u_tb.dut.u_key.ram_even[j]);
      chk("ko_mem", u_gold.ko_mem[j], u_tb.dut.u_key.ram_odd[j]);
    end
  end

  // summary at $finish (called by the base testbench)
  final begin
    if (ls_err == 0)
      $display("LOCKSTEP PASS: %0d cycles, ports + %0d registers/bytes identical every cycle",
               ls_cyc, 10 + 32 + 16 + 16);
    else
      $display("LOCKSTEP FAIL: %0d mismatches", ls_err);
  end

endmodule
