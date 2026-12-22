//-----------------------------------------------------------------------------
// aes256_mini_state
//   128-bit AES state held in a 32-deep x 8-bit shift register (SRLC32E).
//
//   Every pass writes the 16 new bytes at the head while the 16 old bytes are
//   still further down the register, so a pass needs no second buffer.
//   ShiftRows and the MixColumns column access are done only by choosing
//   which old byte to read:
//
//     byte_idx = i = {col, row}       : byte being produced in this pass
//     src      = j                    : old byte needed for it
//     position = 15 - j + i           : where old byte j sits after i shifts
//
//       INIT              j = i                     -> 15
//       SUBSHIFT encrypt  j = {col + row, row}      -> 15 - 4*row + 16*wrap
//       SUBSHIFT decrypt  j = {col - row, row}      -> 15 + 4*row - 16*wrap
//       MIXCOL            j = {col, row + tap}      -> 15 - tap   +  4*wrap
//
//   ("wrap" = the 2-bit column / row sum crossed 4.)  Every position ends in
//   ...11 for SUBSHIFT and in ~tap for MIXCOL, so only the upper 3 bits are
//   computed.
//
// "THE BEER-WARE LICENSE" (Revision 42): see LICENSE.
//-----------------------------------------------------------------------------
module aes256_mini_state (
  input  wire       clk,
  input  wire       shift_en,     // push shift_in at position 0
  input  wire [7:0] shift_in,
  input  wire       encrypt,
  input  wire       ph_subshift,
  input  wire       ph_mixcol,
  input  wire [3:0] byte_idx,
  input  wire [1:0] tap,
  output wire [7:0] state_byte    // old state byte at the read position
);

  // State shift register: no reset by design (maps to SRLC32E, fully
  // rewritten by every load).
  (* srl_style = "srl" *)
  reg  [7:0] srl [0:31];

  //---------------------------------------------------------------------------
  // Read position
  //---------------------------------------------------------------------------
  wire [1:0] col = byte_idx[3:2];
  wire [1:0] row = byte_idx[1:0];

  // SUBSHIFT : (Inv)ShiftRows, source column = col +/- row
  wire       shrows_wrap = encrypt ? (({1'b0, col} + {1'b0, row}) >= 3'd4)
                                   : (col < row);
  wire [2:0] shrows_hi   = encrypt ? (3'd3 - {1'b0, row} + {shrows_wrap, 2'b00})
                                   : (3'd3 + {1'b0, row} - {shrows_wrap, 2'b00});

  // MIXCOL : column tap, source row = row + tap
  wire       mixcol_wrap = ({1'b0, row} + {1'b0, tap}) >= 3'd4;
  wire [2:0] mixcol_hi   = 3'd3 + {2'b00, mixcol_wrap};

  wire [4:0] rd_pos = ph_mixcol   ? {mixcol_hi, ~tap}   :
                      ph_subshift ? {shrows_hi, 2'b11} :
                                    5'd15;              // INIT: j = i

  assign state_byte = srl[rd_pos];

  //---------------------------------------------------------------------------
  // Shift
  //---------------------------------------------------------------------------
  integer n;
  always @(posedge clk) begin
    if (shift_en) begin
      srl[0] <= shift_in;
      for (n = 1; n < 32; n = n + 1)
        srl[n] <= srl[n-1];
    end
  end

endmodule
