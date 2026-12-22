//-----------------------------------------------------------------------------
// tb_wave : signal trace for the WaveDrom diagrams in doc/architecture.md
//   Runs FIPS-197 C.3 (encrypt, then decrypt of its result) and writes the
//   internal select / data signals of every clock cycle to trace.csv.
//   Values are sampled at the falling edge, i.e. the combinational values of
//   the cycle that ends at the next rising edge.
//   Used by doc/wave/gen_waves.py; not part of the regression.
//
// "THE BEER-WARE LICENSE" (Revision 42): see LICENSE.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_wave;

  reg         clk      = 1'b0;
  reg         reset_n  = 1'b0;
  reg  [15:0] key_in   = 16'h0000;
  reg  [7:0]  d_in     = 8'h00;
  reg         dk_valid = 1'b0;
  reg         enc1dec0 = 1'b1;
  wire [7:0]  d_out_r;
  wire        d_out_valid_r;

  aes256_mini dut (
    .clk           (clk),
    .reset_n       (reset_n),
    .key_in        (key_in),
    .d_in          (d_in),
    .dk_valid      (dk_valid),
    .enc1dec0      (enc1dec0),
    .d_out_r       (d_out_r),
    .d_out_valid_r (d_out_valid_r)
  );

  always #5 clk = ~clk;

  // FIPS-197 C.3
  reg [255:0] key = 256'h000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f;
  reg [127:0] pt  = 128'h00112233445566778899aabbccddeeff;
  reg [127:0] ct;

  integer fd;
  integer cyc = 0;
  integer i;
  integer nout;

  // one line per cycle
  always @(negedge clk) begin
    if (reset_n) begin
      $fwrite(fd, "%0d,%0d,%0d,%0d,%0d,%0d,%0d,", cyc,
              dut.u_ctrl.phase_r, dut.byte_idx, dut.tap, dut.u_ctrl.bitcnt_r,
              dut.round, dut.encrypt);
      $fwrite(fd, "%0d,%0d,%0d,%0d,", dk_valid, dut.load_beat, d_in, key_in);
      $fwrite(fd, "%0d,%0d,", dut.u_state.rd_pos, dut.state_byte);
      $fwrite(fd, "%0d,%0d,%0d,", dut.sbox_in, dut.sbox_inv, dut.sbox_out);
      $fwrite(fd, "%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,", dut.u_key.slot, dut.u_key.rd_slot,
              dut.key_byte, dut.u_key.sub_word, dut.u_key.rcon, dut.u_key.t_r,
              dut.u_key.t_capture, dut.u_key.slot_write);
      $fwrite(fd, "%0d,%0d,%0d,%0d,%0d,%0d,%0d,", dut.u_dp.operand, dut.u_dp.add_en,
              dut.acc_clear, dut.u_dp.acc_r, dut.u_dp.acc_next, dut.ark_en, dut.result);
      $fwrite(fd, "%0d,%0d,%0d,%0d,%0d,%0d\n", dut.state_shift, dut.state_in,
              dut.byte_done, dut.out_byte, d_out_r, d_out_valid_r);
      cyc = cyc + 1;
    end
  end

  task send_block;
    input [127:0] blk;
    input         enc;
    integer b;
    begin
      for (b = 0; b < 16; b = b + 1) begin
        @(posedge clk); #1;
        dk_valid = 1'b1;
        enc1dec0 = enc;
        key_in   = key[255 - 16*b -: 16];
        d_in     = blk[127 - 8*b -: 8];
      end
      @(posedge clk); #1;
      dk_valid = 1'b0;
    end
  endtask

  task get_block;
    output [127:0] blk;
    begin
      nout = 0;
      while (nout < 16) begin
        @(posedge clk); #1;
        if (d_out_valid_r) begin
          blk[127 - 8*nout -: 8] = d_out_r;
          nout = nout + 1;
        end
      end
    end
  endtask

  reg [127:0] res;

  initial begin
    fd = $fopen("trace.csv", "w");
    $fwrite(fd, "cyc,phase,byte,tap,bitcnt,round,encrypt,dk_valid,load_beat,d_in,key_in,");
    $fwrite(fd, "rd_pos,state_byte,sbox_in,sbox_inv,sbox_out,");
    $fwrite(fd, "slot,rd_slot,key_byte,sub_word,rcon,t_r,t_capture,slot_write,");
    $fwrite(fd, "operand,add_en,acc_clear,acc_r,acc_next,ark_en,result,");
    $fwrite(fd, "state_shift,state_in,byte_done,out_byte,d_out_r,d_out_valid_r\n");
    repeat (3) @(posedge clk);
    #1 reset_n = 1'b1;
    repeat (2) @(posedge clk);

    send_block(pt, 1'b1);
    get_block(ct);
    $display("encrypt: %h", ct);
    send_block(ct, 1'b0);
    get_block(res);
    $display("decrypt: %h", res);
    repeat (2) @(posedge clk);
    $fclose(fd);
    if (ct == 128'h8ea2b7ca516745bfeafc49904b496089 && res == pt)
      $display("TRACE OK");
    else
      $display("TRACE NG");
    $finish;
  end

endmodule
