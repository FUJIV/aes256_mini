//-----------------------------------------------------------------------------
// aes256_mini_datapath
//   Byte data path: one 8-bit accumulator does MixColumns / InvMixColumns as
//   a bit-serial (Horner, MSB first) constant multiply-accumulate, and the
//   write-back byte gets AddRoundKey.
//
//     for bit = msb .. 0 :
//       for tap = 0 .. 3 :
//         acc = (tap == 0 ? 2*acc : acc) ^ (c[tap][bit] ? x[tap] : 0)
//     result = acc ^ (ark_en ? round_key_byte : 0)
//
//   Coefficients c[tap] : encrypt {2, 3, 1, 1}, decrypt {14, 11, 13, 9}
//   Outside MIXCOL there is one "bit" and only tap 0 adds, so the result is
//   simply x (INIT : state byte, SUBSHIFT : S-box output).
//
// "THE BEER-WARE LICENSE" (Revision 42): see LICENSE.
//-----------------------------------------------------------------------------
module aes256_mini_datapath (
  input  wire       clk,
  input  wire       reset_n,
  input  wire       acc_en,        // accumulator runs (INIT / SUBSHIFT / MIXCOL)
  input  wire       acc_clear,     // first cycle of a byte step
  input  wire       encrypt,
  input  wire       ph_subshift,
  input  wire       ph_mixcol,
  input  wire [1:0] tap,
  input  wire [1:0] mc_bit,        // coefficient bit index
  input  wire       ark_en,
  input  wire [7:0] state_byte,
  input  wire [7:0] sbox_out,
  input  wire [7:0] key_byte,
  output wire [7:0] result         // write-back byte (valid at tap 3)
);

  reg  [7:0] acc_r;

  wire [7:0] operand  = ph_subshift ? sbox_out : state_byte;
  wire       add_en   = ph_mixcol ? mc_coef_bit(encrypt, mc_bit, tap)
                                  : (tap == 2'd0);
  wire [7:0] acc_base = acc_clear     ? 8'h00 :
                        (tap == 2'd0) ? xtime(acc_r) : acc_r;
  wire [7:0] acc_next = acc_base ^ (add_en ? operand : 8'h00);

  assign result = acc_next ^ (ark_en ? key_byte : 8'h00);

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      acc_r <= 8'h00;
    else if (acc_en)
      acc_r <= acc_next;
  end

  //---------------------------------------------------------------------------
  // Functions
  //---------------------------------------------------------------------------
  // multiply by x (= 2) in GF(2^8)
  function [7:0] xtime;
    input [7:0] a;
    xtime = {a[6:0], 1'b0} ^ (a[7] ? 8'h1b : 8'h00);
  endfunction

  // bit b of the (Inv)MixColumns coefficient for column tap k
  //   encrypt : {2, 3, 1, 1}   decrypt : {14, 11, 13, 9}
  //   b=0 : {0,1,1,1} / {0,1,1,1}   b=1 : {1,1,0,0} / {1,1,0,0}
  //   b=2 : {0,0,0,0} / {1,0,1,0}   b=3 : {0,0,0,0} / {1,1,1,1}
  function mc_coef_bit;
    input       enc;
    input [1:0] b;
    input [1:0] k;
    case (b)
      2'd0    : mc_coef_bit = (k != 2'd0);
      2'd1    : mc_coef_bit = ~k[1];
      2'd2    : mc_coef_bit = ~enc & ~k[0];
      default : mc_coef_bit = ~enc;
    endcase
  endfunction

endmodule
