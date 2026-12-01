//-----------------------------------------------------------------------------
// aes256_mini
//   Area-optimized AES-256 encrypt / decrypt core (byte-serial).
//   Target : AMD Spartan UltraScale+ (XCSUxxP)
//
//   Top level: wires the blocks together.  Data flow of one byte step:
//
//            d_in                     key_in
//              | (LOAD)                 | (LOAD)
//              v                        v
//        +-----------+            +--------------+
//   +--->| state SRL |            | key schedule |<-------------+
//   |    +-----------+            +--------------+              |
//   |          | state_byte              | key_byte             |
//   |          |                         |                      |
//   |          +--- tap 0/1 --+ +-- tap 2/3 ---+                |
//   |          |              v v              |                |
//   |          |             S-box --- sbox_out --- t value ----+
//   |          |               |               |
//   |          v               v               v  (AddRoundKey)
//   |    +--------------------------------------------+
//   |    | datapath : (Inv)MixColumns MAC + ARK       |
//   |    +--------------------------------------------+
//   |                          | result (tap 3)
//   +--------------------------+-----------------> d_out_r (last round)
//
//   Blocks
//     aes256_mini_ctrl     : phase / byte / tap / round counters and strobes
//     aes256_mini_state    : state shift register + (Inv)ShiftRows / column
//                            read addressing
//     aes256_mini_keysched : key RAM window + in-place key expansion
//     aes256_mini_datapath : (Inv)MixColumns accumulator + AddRoundKey
//     aes256_mini_sbox     : shared forward / inverse S-box
//
//   Control registers use asynchronous active-low reset.  The storage arrays
//   (state SRL / key RAM) intentionally have no reset so that they map to
//   SRL / LUTRAM; they are fully rewritten by every load.
//   See doc/usage.md for interface timing and cycle counts.
//
// "THE BEER-WARE LICENSE" (Revision 42): see LICENSE.
//-----------------------------------------------------------------------------
module aes256_mini (
  input  wire        clk,
  input  wire        reset_n,
  input  wire [15:0] key_in,
  input  wire [7:0]  d_in,
  input  wire        dk_valid,
  input  wire        enc1dec0,
  output reg  [7:0]  d_out_r,
  output reg         d_out_valid_r
);

  //---------------------------------------------------------------------------
  // Sequencer
  //---------------------------------------------------------------------------
  wire       encrypt;
  wire [3:0] byte_idx;
  wire [1:0] tap;
  wire [1:0] mc_bit;
  wire [3:0] round;
  wire       ph_load;
  wire       ph_subshift;
  wire       ph_mixcol;
  wire       load_beat;
  wire       acc_clear;
  wire       key_t_cycle;
  wire       byte_done;
  wire       state_busy;
  wire       ark_en;
  wire       key_update_en;
  wire       out_byte;

  aes256_mini_ctrl u_ctrl (
    .clk           (clk),
    .reset_n       (reset_n),
    .dk_valid      (dk_valid),
    .enc1dec0      (enc1dec0),
    .encrypt       (encrypt),
    .byte_idx      (byte_idx),
    .tap           (tap),
    .mc_bit        (mc_bit),
    .round         (round),
    .ph_load       (ph_load),
    .ph_subshift   (ph_subshift),
    .ph_mixcol     (ph_mixcol),
    .load_beat     (load_beat),
    .acc_clear     (acc_clear),
    .key_t_cycle   (key_t_cycle),
    .byte_done     (byte_done),
    .state_busy    (state_busy),
    .ark_en        (ark_en),
    .key_update_en (key_update_en),
    .out_byte      (out_byte)
  );

  //---------------------------------------------------------------------------
  // State
  //---------------------------------------------------------------------------
  wire [7:0] state_byte;
  wire [7:0] result;
  wire       state_shift = load_beat | (state_busy & byte_done);
  wire [7:0] state_in    = ph_load ? d_in : result;

  aes256_mini_state u_state (
    .clk         (clk),
    .shift_en    (state_shift),
    .shift_in    (state_in),
    .encrypt     (encrypt),
    .ph_subshift (ph_subshift),
    .ph_mixcol   (ph_mixcol),
    .byte_idx    (byte_idx),
    .tap         (tap),
    .state_byte  (state_byte)
  );

  //---------------------------------------------------------------------------
  // Key schedule
  //---------------------------------------------------------------------------
  wire [7:0] key_byte;
  wire [7:0] sbox_out;

  aes256_mini_keysched u_key (
    .clk        (clk),
    .reset_n    (reset_n),
    .load_beat  (load_beat),
    .key_in     (key_in),
    .ph_load    (ph_load),
    .ph_mixcol  (ph_mixcol),
    .encrypt    (encrypt),
    .byte_idx   (byte_idx),
    .tap        (tap),
    .round      (round),
    .t_capture  (key_t_cycle & key_update_en),
    .slot_write (byte_done & key_update_en),
    .sbox_out   (sbox_out),
    .key_byte   (key_byte)
  );

  //---------------------------------------------------------------------------
  // Shared S-box (time-shared: taps 0/1 state byte, taps 2/3 key byte)
  //---------------------------------------------------------------------------
  wire [7:0] sbox_in  = tap[1] ? key_byte : state_byte;
  wire       sbox_inv = ~encrypt & ph_subshift;  // InvSubBytes only

  // keep_hierarchy: flattening lets synthesis merge the input/output muxes
  // into the S-box table, which costs ~25 LUTs more on UltraScale+.
  (* keep_hierarchy = "yes" *)
  aes256_mini_sbox u_sbox (
    .x   (sbox_in),
    .inv (sbox_inv),
    .y   (sbox_out)
  );

  //---------------------------------------------------------------------------
  // Data path ((Inv)MixColumns + AddRoundKey)
  //---------------------------------------------------------------------------
  aes256_mini_datapath u_dp (
    .clk         (clk),
    .reset_n     (reset_n),
    .acc_en      (state_busy),
    .acc_clear   (acc_clear),
    .encrypt     (encrypt),
    .ph_subshift (ph_subshift),
    .ph_mixcol   (ph_mixcol),
    .tap         (tap),
    .mc_bit      (mc_bit),
    .ark_en      (ark_en),
    .state_byte  (state_byte),
    .sbox_out    (sbox_out),
    .key_byte    (key_byte),
    .result      (result)
  );

  //---------------------------------------------------------------------------
  // Output: the write-back bytes of the last SUBSHIFT pass
  //   state_in == result outside LOAD.  Taking it from the shared state input
  //   mux instead of result avoids a second 8-bit path (~16 LUT smaller).
  //---------------------------------------------------------------------------
  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      d_out_r <= 8'h00;
    else if (out_byte)
      d_out_r <= state_in;
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      d_out_valid_r <= 1'b0;
    else
      d_out_valid_r <= out_byte;
  end

endmodule
