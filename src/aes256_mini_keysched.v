//-----------------------------------------------------------------------------
// aes256_mini_keysched
//   Round key storage and in-place key expansion.
//
//   Key window
//     The key RAM keeps 32 bytes of the expanded key.  Expanded key byte kb
//     (kb = 0..239) lives in slot kb % 32, so the window always holds two
//     consecutive round keys.  The RAM is split into an even-byte and an
//     odd-byte bank (16 x 8 each) so that LOAD can write 2 key bytes / beat.
//
//   Expansion = one operation in both directions
//     slot <= slot ^ t(kb)
//       forward  (KEYPRE, encrypt INIT / MIXCOL):
//         kb = 16*(round+2) + byte      rk[round]   -> rk[round+2]
//       backward (decrypt MIXCOL):
//         kb = 16*(round+1) + 15 - byte rk[round+1] -> rk[round-1]
//     so the slot is {round[0], byte} and is bit-inverted on backward passes.
//
//   t value (word j = kb/4, byte m = kb%4), from word j-1:
//       j % 8 == 0 : S(w[j-1][(m+1)%4]) ^ (m == 0 ? Rcon[j/8] : 0)
//       j % 8 == 4 : S(w[j-1][m])
//       else       :   w[j-1][m]
//     Rcon index j/8 is round[3:1] + 1 in every pass that applies it.
//
//   Per byte step: tap 2 reads the source byte w[j-1][..] and latches t,
//   tap 3 reads the slot (AddRoundKey uses this old value) and writes
//   slot ^ t.
//
// "THE BEER-WARE LICENSE" (Revision 42): see LICENSE.
//-----------------------------------------------------------------------------
module aes256_mini_keysched (
  input  wire        clk,
  input  wire        reset_n,
  input  wire        load_beat,     // LOAD: write key_in to slot pair byte_idx
  input  wire [15:0] key_in,
  input  wire        ph_load,
  input  wire        ph_mixcol,
  input  wire        encrypt,
  input  wire [3:0]  byte_idx,
  input  wire [1:0]  tap,
  input  wire [3:0]  round,
  input  wire        t_capture,     // latch t value (tap 2)
  input  wire        slot_write,    // write slot ^ t (tap 3)
  input  wire [7:0]  sbox_out,      // S-box result for the key byte
  output wire [7:0]  key_byte       // tap 2: t source byte, tap 3: round key byte
);

  // Key RAM banks: no reset by design (map to LUTRAM, fully rewritten by
  // every load).
  (* ram_style = "distributed" *)
  reg  [7:0] ram_even [0:15];  // slots 0, 2, 4, ...
  (* ram_style = "distributed" *)
  reg  [7:0] ram_odd  [0:15];  // slots 1, 3, 5, ...

  reg  [7:0] t_r;              // t value of the byte being updated

  //---------------------------------------------------------------------------
  // Slot addressing
  //---------------------------------------------------------------------------
  wire       backward  = ph_mixcol & ~encrypt;
  wire [4:0] slot      = {round[0], byte_idx} ^ {5{backward}};  // = kb % 32

  // word / byte position of kb inside the 8-word (32-byte) key window
  wire       rot_word  = (slot[4:2] == 3'd0);    // j % 8 == 0 : RotWord+SubWord+Rcon
  wire       sub_word  = (slot[3:2] == 2'd0);    // j % 4 == 0 : SubWord
  wire [4:0] src_slot  = {slot[4:2] - 3'd1,                     // word j-1
                          slot[1:0] + {1'b0, rot_word}};        // byte m (+1 if rotated)
  wire [7:0] rcon      = (slot == 5'd0) ? (8'h01 << round[3:1]) : 8'h00;

  wire [4:0] rd_slot   = (tap == 2'd2) ? src_slot : slot;
  wire [3:0] ram_addr  = ph_load ? byte_idx : rd_slot[4:1];
  wire       odd_bank  = rd_slot[0];

  wire [7:0] even_rd   = ram_even[ram_addr];
  wire [7:0] odd_rd    = ram_odd[ram_addr];
  assign key_byte = odd_bank ? odd_rd : even_rd;

  //---------------------------------------------------------------------------
  // t value
  //---------------------------------------------------------------------------
  wire [7:0] t_val = (sub_word ? sbox_out : key_byte) ^ rcon;

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      t_r <= 8'h00;
    else if (t_capture)
      t_r <= t_val;
  end

  //---------------------------------------------------------------------------
  // RAM write: LOAD writes both banks, expansion writes the selected bank
  //---------------------------------------------------------------------------
  wire       even_we = load_beat | (slot_write & ~odd_bank);
  wire       odd_we  = load_beat | (slot_write &  odd_bank);
  wire [7:0] even_wd = ph_load ? key_in[15:8] : (even_rd ^ t_r);
  wire [7:0] odd_wd  = ph_load ? key_in[7:0]  : (odd_rd  ^ t_r);

  always @(posedge clk) begin
    if (even_we)
      ram_even[ram_addr] <= even_wd;
  end

  always @(posedge clk) begin
    if (odd_we)
      ram_odd[ram_addr] <= odd_wd;
  end

endmodule
