//-----------------------------------------------------------------------------
// aes256_mini_ctrl
//   Sequencer of aes256_mini.  Owns every control counter and turns them into
//   named phase flags and per-cycle strobes for the data path blocks.
//
//   Timing hierarchy
//     block  : LOAD (16 beats) -> [KEYPRE x 13] -> INIT -> {SUBSHIFT, MIXCOL} ... -> SUBSHIFT
//     pass   : one phase = 16 byte steps (byte_idx = 0..15 = {col, row})
//     step   : one byte  = 4 sub-cycles (tap = 0..3), repeated per coefficient
//              bit in MIXCOL (encrypt: 2 bits, decrypt: 4 bits)
//
//   Inside a byte step (S-box input: tap 0/1 state byte, tap 2/3 key byte)
//     tap 0 : state byte enters the accumulator (MIXCOL: column tap 0, acc*2)
//     tap 1 : MIXCOL only: column tap 1
//     tap 2 : MIXCOL: column tap 2.  Last bit: key t value is latched
//     tap 3 : MIXCOL: column tap 3.  Last bit: AddRoundKey, state write back,
//             key slot update ("byte_done")
//
// "THE BEER-WARE LICENSE" (Revision 42): see LICENSE.
//-----------------------------------------------------------------------------
module aes256_mini_ctrl (
  input  wire       clk,
  input  wire       reset_n,
  input  wire       dk_valid,
  input  wire       enc1dec0,

  // sequencing position
  output wire       encrypt,        // 1: this block is encrypted, 0: decrypted
  output wire [3:0] byte_idx,       // byte in pass ({col, row}) / beat count in LOAD
  output wire [1:0] tap,            // sub-cycle in a byte step (MIXCOL column tap)
  output wire [1:0] mc_bit,         // MixColumns coefficient bit (MSB first)
  output wire [3:0] round,          // AES round (encrypt: up, decrypt: down)

  // phase flags
  output wire       ph_load,        // idle / loading key and data
  output wire       ph_subshift,    // (Inv)SubBytes + (Inv)ShiftRows
  output wire       ph_mixcol,      // (Inv)MixColumns

  // strobes
  output wire       load_beat,      // one input beat is accepted
  output wire       acc_clear,      // first cycle of a byte step
  output wire       key_t_cycle,    // tap 2 of the last coefficient bit
  output wire       byte_done,      // tap 3 of the last coefficient bit (write back)
  output wire       state_busy,     // INIT / SUBSHIFT / MIXCOL (accumulator active)
  output wire       ark_en,         // AddRoundKey on the write-back byte
  output wire       key_update_en,  // key slot is updated in this pass
  output wire       out_byte        // write-back byte is also a result byte
);

  //---------------------------------------------------------------------------
  // Phase encoding
  //---------------------------------------------------------------------------
  localparam [2:0] PH_LOAD     = 3'd0;
  localparam [2:0] PH_KEYPRE   = 3'd1;
  localparam [2:0] PH_INIT     = 3'd2;
  localparam [2:0] PH_SUBSHIFT = 3'd3;
  localparam [2:0] PH_MIXCOL   = 3'd4;

  //---------------------------------------------------------------------------
  // Registers
  //---------------------------------------------------------------------------
  reg  [2:0] phase_r;    // current phase
  reg  [3:0] byte_r;     // byte index in a pass / beat counter in LOAD
  reg  [1:0] tap_r;      // sub-cycle in a byte step
  reg  [1:0] bitcnt_r;   // coefficient bit counter (bit index = ~bitcnt_r)
  reg  [3:0] round_r;    // round counter
  reg        encrypt_r;  // operation of the current block

  //---------------------------------------------------------------------------
  // Decode
  //---------------------------------------------------------------------------
  wire   ph_keypre   = (phase_r == PH_KEYPRE);  // decrypt only: forward key expansion
  wire   ph_init     = (phase_r == PH_INIT);    // initial AddRoundKey
  assign ph_load     = (phase_r == PH_LOAD);
  assign ph_subshift = (phase_r == PH_SUBSHIFT);
  assign ph_mixcol   = (phase_r == PH_MIXCOL);
  assign state_busy  = ph_init | ph_subshift | ph_mixcol;

  // MIXCOL repeats the 4 taps once per coefficient bit:
  //   encrypt {2,3,1,1}     -> bits 1..0 : counter starts at 2
  //   decrypt {14,11,13,9}  -> bits 3..0 : counter starts at 0
  // Other phases use a single 4-cycle step (counter stays at its start value).
  wire [1:0] bit_start  = {encrypt_r, 1'b0};
  wire       bit_first  = (bitcnt_r == bit_start);
  wire       bit_last   = ~ph_mixcol | (bitcnt_r == 2'd3);

  assign acc_clear   = (tap_r == 2'd0) & bit_first;
  assign key_t_cycle = (tap_r == 2'd2) & bit_last;
  assign byte_done   = (tap_r == 2'd3) & bit_last;

  wire       load_last  = load_beat & (byte_r == 4'd15);  // 16th beat
  wire       pass_done  = byte_done & (byte_r == 4'd15);  // 16th byte of a pass
  wire       last_round = encrypt_r ? (round_r == 4'd14) : (round_r == 4'd0);
  wire       final_pass = ph_subshift & last_round;      // produces the result

  assign load_beat     = ph_load & dk_valid;
  assign ark_en        = ph_init
                       | (ph_subshift & (~encrypt_r | last_round))
                       | (ph_mixcol & encrypt_r);
  assign key_update_en = ph_keypre | (ph_init & encrypt_r) | ph_mixcol;
  assign out_byte      = final_pass & byte_done;

  wire [3:0] round_next = encrypt_r ? (round_r + 4'd1) : (round_r - 4'd1);

  assign encrypt  = encrypt_r;
  assign byte_idx = byte_r;
  assign tap      = tap_r;
  assign mc_bit   = ~bitcnt_r;
  assign round    = round_r;

  //---------------------------------------------------------------------------
  // Sequential logic (one always block per register)
  //---------------------------------------------------------------------------
  // Phase sequence
  //   encrypt : LOAD -> INIT -> SUBSHIFT -> MIXCOL -> ... -> SUBSHIFT(r14) -> LOAD
  //   decrypt : LOAD -> KEYPRE(r0..12) -> INIT -> SUBSHIFT -> MIXCOL -> ...
  //             -> SUBSHIFT(r0) -> LOAD
  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      phase_r <= PH_LOAD;
    else if (load_last)
      phase_r <= encrypt_r ? PH_INIT : PH_KEYPRE;  // encrypt_r sampled at beat 0
    else if (pass_done) begin
      case (phase_r)
        PH_KEYPRE   : phase_r <= (round_r == 4'd12) ? PH_INIT : PH_KEYPRE;
        PH_INIT     : phase_r <= PH_SUBSHIFT;
        PH_SUBSHIFT : phase_r <= last_round ? PH_LOAD : PH_MIXCOL;
        PH_MIXCOL   : phase_r <= PH_SUBSHIFT;
        default     : phase_r <= PH_LOAD;
      endcase
    end
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      byte_r <= 4'd0;
    else if (load_beat | (~ph_load & byte_done))
      byte_r <= byte_r + 4'd1;
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      tap_r <= 2'd0;
    else if (~ph_load)
      tap_r <= tap_r + 2'd1;
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      bitcnt_r <= 2'd0;
    else if (ph_load | byte_done)
      bitcnt_r <= bit_start;
    else if (tap_r == 2'd3)
      bitcnt_r <= bitcnt_r + 2'd1;
  end

  // KEYPRE counts 0..12 and then jumps to 14 so that decryption starts with
  // rk[14] / rk[13] in the key window.
  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      round_r <= 4'd0;
    else if (ph_load)
      round_r <= 4'd0;
    else if (pass_done) begin
      if (ph_keypre)
        round_r <= (round_r == 4'd12) ? 4'd14 : (round_r + 4'd1);
      else if (ph_init | ph_mixcol)
        round_r <= round_next;
    end
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      encrypt_r <= 1'b1;
    else if (load_beat & (byte_r == 4'd0))
      encrypt_r <= enc1dec0;
  end

endmodule
