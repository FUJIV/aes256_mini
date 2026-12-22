//-----------------------------------------------------------------------------
// aes256_mini_sbox
//   Shared forward / inverse AES S-box (combinational).
//   S(x)    = A(inv(x))       (inv = 0)
//   S^-1(x) = inv(A^-1(x))    (inv = 1)
//   The GF(2^8) multiplicative inverse table is shared between both
//   directions; only the affine / inverse-affine maps are duplicated.
//
// "THE BEER-WARE LICENSE" (Revision 42): see LICENSE.
//-----------------------------------------------------------------------------
module aes256_mini_sbox (
  input  wire [7:0] x,
  input  wire       inv,
  output wire [7:0] y
);

  wire [7:0] iaff;  // inverse affine of x
  wire [7:0] gin;   // GF inverse input
  wire [7:0] gout;  // GF inverse output
  wire [7:0] faff;  // forward affine of gout

  // A^-1(s) = (s <<< 1) ^ (s <<< 3) ^ (s <<< 6) ^ 8'h05
  assign iaff = {x[6:0], x[7]} ^ {x[4:0], x[7:5]} ^ {x[1:0], x[7:2]} ^ 8'h05;
  assign gin  = inv ? iaff : x;
  assign gout = inv_tbl(gin);
  // A(b) = b ^ (b <<< 1) ^ (b <<< 2) ^ (b <<< 3) ^ (b <<< 4) ^ 8'h63
  assign faff = gout ^ {gout[6:0], gout[7]} ^ {gout[5:0], gout[7:6]}
              ^ {gout[4:0], gout[7:5]} ^ {gout[3:0], gout[7:4]} ^ 8'h63;
  assign y    = inv ? gout : faff;

  // GF(2^8) multiplicative inverse (poly x^8+x^4+x^3+x+1), inv(0) = 0
  function [7:0] inv_tbl;
    input [7:0] a;
    case (a)
      8'h00: inv_tbl = 8'h00;
      8'h01: inv_tbl = 8'h01;
      8'h02: inv_tbl = 8'h8d;
      8'h03: inv_tbl = 8'hf6;
      8'h04: inv_tbl = 8'hcb;
      8'h05: inv_tbl = 8'h52;
      8'h06: inv_tbl = 8'h7b;
      8'h07: inv_tbl = 8'hd1;
      8'h08: inv_tbl = 8'he8;
      8'h09: inv_tbl = 8'h4f;
      8'h0a: inv_tbl = 8'h29;
      8'h0b: inv_tbl = 8'hc0;
      8'h0c: inv_tbl = 8'hb0;
      8'h0d: inv_tbl = 8'he1;
      8'h0e: inv_tbl = 8'he5;
      8'h0f: inv_tbl = 8'hc7;
      8'h10: inv_tbl = 8'h74;
      8'h11: inv_tbl = 8'hb4;
      8'h12: inv_tbl = 8'haa;
      8'h13: inv_tbl = 8'h4b;
      8'h14: inv_tbl = 8'h99;
      8'h15: inv_tbl = 8'h2b;
      8'h16: inv_tbl = 8'h60;
      8'h17: inv_tbl = 8'h5f;
      8'h18: inv_tbl = 8'h58;
      8'h19: inv_tbl = 8'h3f;
      8'h1a: inv_tbl = 8'hfd;
      8'h1b: inv_tbl = 8'hcc;
      8'h1c: inv_tbl = 8'hff;
      8'h1d: inv_tbl = 8'h40;
      8'h1e: inv_tbl = 8'hee;
      8'h1f: inv_tbl = 8'hb2;
      8'h20: inv_tbl = 8'h3a;
      8'h21: inv_tbl = 8'h6e;
      8'h22: inv_tbl = 8'h5a;
      8'h23: inv_tbl = 8'hf1;
      8'h24: inv_tbl = 8'h55;
      8'h25: inv_tbl = 8'h4d;
      8'h26: inv_tbl = 8'ha8;
      8'h27: inv_tbl = 8'hc9;
      8'h28: inv_tbl = 8'hc1;
      8'h29: inv_tbl = 8'h0a;
      8'h2a: inv_tbl = 8'h98;
      8'h2b: inv_tbl = 8'h15;
      8'h2c: inv_tbl = 8'h30;
      8'h2d: inv_tbl = 8'h44;
      8'h2e: inv_tbl = 8'ha2;
      8'h2f: inv_tbl = 8'hc2;
      8'h30: inv_tbl = 8'h2c;
      8'h31: inv_tbl = 8'h45;
      8'h32: inv_tbl = 8'h92;
      8'h33: inv_tbl = 8'h6c;
      8'h34: inv_tbl = 8'hf3;
      8'h35: inv_tbl = 8'h39;
      8'h36: inv_tbl = 8'h66;
      8'h37: inv_tbl = 8'h42;
      8'h38: inv_tbl = 8'hf2;
      8'h39: inv_tbl = 8'h35;
      8'h3a: inv_tbl = 8'h20;
      8'h3b: inv_tbl = 8'h6f;
      8'h3c: inv_tbl = 8'h77;
      8'h3d: inv_tbl = 8'hbb;
      8'h3e: inv_tbl = 8'h59;
      8'h3f: inv_tbl = 8'h19;
      8'h40: inv_tbl = 8'h1d;
      8'h41: inv_tbl = 8'hfe;
      8'h42: inv_tbl = 8'h37;
      8'h43: inv_tbl = 8'h67;
      8'h44: inv_tbl = 8'h2d;
      8'h45: inv_tbl = 8'h31;
      8'h46: inv_tbl = 8'hf5;
      8'h47: inv_tbl = 8'h69;
      8'h48: inv_tbl = 8'ha7;
      8'h49: inv_tbl = 8'h64;
      8'h4a: inv_tbl = 8'hab;
      8'h4b: inv_tbl = 8'h13;
      8'h4c: inv_tbl = 8'h54;
      8'h4d: inv_tbl = 8'h25;
      8'h4e: inv_tbl = 8'he9;
      8'h4f: inv_tbl = 8'h09;
      8'h50: inv_tbl = 8'hed;
      8'h51: inv_tbl = 8'h5c;
      8'h52: inv_tbl = 8'h05;
      8'h53: inv_tbl = 8'hca;
      8'h54: inv_tbl = 8'h4c;
      8'h55: inv_tbl = 8'h24;
      8'h56: inv_tbl = 8'h87;
      8'h57: inv_tbl = 8'hbf;
      8'h58: inv_tbl = 8'h18;
      8'h59: inv_tbl = 8'h3e;
      8'h5a: inv_tbl = 8'h22;
      8'h5b: inv_tbl = 8'hf0;
      8'h5c: inv_tbl = 8'h51;
      8'h5d: inv_tbl = 8'hec;
      8'h5e: inv_tbl = 8'h61;
      8'h5f: inv_tbl = 8'h17;
      8'h60: inv_tbl = 8'h16;
      8'h61: inv_tbl = 8'h5e;
      8'h62: inv_tbl = 8'haf;
      8'h63: inv_tbl = 8'hd3;
      8'h64: inv_tbl = 8'h49;
      8'h65: inv_tbl = 8'ha6;
      8'h66: inv_tbl = 8'h36;
      8'h67: inv_tbl = 8'h43;
      8'h68: inv_tbl = 8'hf4;
      8'h69: inv_tbl = 8'h47;
      8'h6a: inv_tbl = 8'h91;
      8'h6b: inv_tbl = 8'hdf;
      8'h6c: inv_tbl = 8'h33;
      8'h6d: inv_tbl = 8'h93;
      8'h6e: inv_tbl = 8'h21;
      8'h6f: inv_tbl = 8'h3b;
      8'h70: inv_tbl = 8'h79;
      8'h71: inv_tbl = 8'hb7;
      8'h72: inv_tbl = 8'h97;
      8'h73: inv_tbl = 8'h85;
      8'h74: inv_tbl = 8'h10;
      8'h75: inv_tbl = 8'hb5;
      8'h76: inv_tbl = 8'hba;
      8'h77: inv_tbl = 8'h3c;
      8'h78: inv_tbl = 8'hb6;
      8'h79: inv_tbl = 8'h70;
      8'h7a: inv_tbl = 8'hd0;
      8'h7b: inv_tbl = 8'h06;
      8'h7c: inv_tbl = 8'ha1;
      8'h7d: inv_tbl = 8'hfa;
      8'h7e: inv_tbl = 8'h81;
      8'h7f: inv_tbl = 8'h82;
      8'h80: inv_tbl = 8'h83;
      8'h81: inv_tbl = 8'h7e;
      8'h82: inv_tbl = 8'h7f;
      8'h83: inv_tbl = 8'h80;
      8'h84: inv_tbl = 8'h96;
      8'h85: inv_tbl = 8'h73;
      8'h86: inv_tbl = 8'hbe;
      8'h87: inv_tbl = 8'h56;
      8'h88: inv_tbl = 8'h9b;
      8'h89: inv_tbl = 8'h9e;
      8'h8a: inv_tbl = 8'h95;
      8'h8b: inv_tbl = 8'hd9;
      8'h8c: inv_tbl = 8'hf7;
      8'h8d: inv_tbl = 8'h02;
      8'h8e: inv_tbl = 8'hb9;
      8'h8f: inv_tbl = 8'ha4;
      8'h90: inv_tbl = 8'hde;
      8'h91: inv_tbl = 8'h6a;
      8'h92: inv_tbl = 8'h32;
      8'h93: inv_tbl = 8'h6d;
      8'h94: inv_tbl = 8'hd8;
      8'h95: inv_tbl = 8'h8a;
      8'h96: inv_tbl = 8'h84;
      8'h97: inv_tbl = 8'h72;
      8'h98: inv_tbl = 8'h2a;
      8'h99: inv_tbl = 8'h14;
      8'h9a: inv_tbl = 8'h9f;
      8'h9b: inv_tbl = 8'h88;
      8'h9c: inv_tbl = 8'hf9;
      8'h9d: inv_tbl = 8'hdc;
      8'h9e: inv_tbl = 8'h89;
      8'h9f: inv_tbl = 8'h9a;
      8'ha0: inv_tbl = 8'hfb;
      8'ha1: inv_tbl = 8'h7c;
      8'ha2: inv_tbl = 8'h2e;
      8'ha3: inv_tbl = 8'hc3;
      8'ha4: inv_tbl = 8'h8f;
      8'ha5: inv_tbl = 8'hb8;
      8'ha6: inv_tbl = 8'h65;
      8'ha7: inv_tbl = 8'h48;
      8'ha8: inv_tbl = 8'h26;
      8'ha9: inv_tbl = 8'hc8;
      8'haa: inv_tbl = 8'h12;
      8'hab: inv_tbl = 8'h4a;
      8'hac: inv_tbl = 8'hce;
      8'had: inv_tbl = 8'he7;
      8'hae: inv_tbl = 8'hd2;
      8'haf: inv_tbl = 8'h62;
      8'hb0: inv_tbl = 8'h0c;
      8'hb1: inv_tbl = 8'he0;
      8'hb2: inv_tbl = 8'h1f;
      8'hb3: inv_tbl = 8'hef;
      8'hb4: inv_tbl = 8'h11;
      8'hb5: inv_tbl = 8'h75;
      8'hb6: inv_tbl = 8'h78;
      8'hb7: inv_tbl = 8'h71;
      8'hb8: inv_tbl = 8'ha5;
      8'hb9: inv_tbl = 8'h8e;
      8'hba: inv_tbl = 8'h76;
      8'hbb: inv_tbl = 8'h3d;
      8'hbc: inv_tbl = 8'hbd;
      8'hbd: inv_tbl = 8'hbc;
      8'hbe: inv_tbl = 8'h86;
      8'hbf: inv_tbl = 8'h57;
      8'hc0: inv_tbl = 8'h0b;
      8'hc1: inv_tbl = 8'h28;
      8'hc2: inv_tbl = 8'h2f;
      8'hc3: inv_tbl = 8'ha3;
      8'hc4: inv_tbl = 8'hda;
      8'hc5: inv_tbl = 8'hd4;
      8'hc6: inv_tbl = 8'he4;
      8'hc7: inv_tbl = 8'h0f;
      8'hc8: inv_tbl = 8'ha9;
      8'hc9: inv_tbl = 8'h27;
      8'hca: inv_tbl = 8'h53;
      8'hcb: inv_tbl = 8'h04;
      8'hcc: inv_tbl = 8'h1b;
      8'hcd: inv_tbl = 8'hfc;
      8'hce: inv_tbl = 8'hac;
      8'hcf: inv_tbl = 8'he6;
      8'hd0: inv_tbl = 8'h7a;
      8'hd1: inv_tbl = 8'h07;
      8'hd2: inv_tbl = 8'hae;
      8'hd3: inv_tbl = 8'h63;
      8'hd4: inv_tbl = 8'hc5;
      8'hd5: inv_tbl = 8'hdb;
      8'hd6: inv_tbl = 8'he2;
      8'hd7: inv_tbl = 8'hea;
      8'hd8: inv_tbl = 8'h94;
      8'hd9: inv_tbl = 8'h8b;
      8'hda: inv_tbl = 8'hc4;
      8'hdb: inv_tbl = 8'hd5;
      8'hdc: inv_tbl = 8'h9d;
      8'hdd: inv_tbl = 8'hf8;
      8'hde: inv_tbl = 8'h90;
      8'hdf: inv_tbl = 8'h6b;
      8'he0: inv_tbl = 8'hb1;
      8'he1: inv_tbl = 8'h0d;
      8'he2: inv_tbl = 8'hd6;
      8'he3: inv_tbl = 8'heb;
      8'he4: inv_tbl = 8'hc6;
      8'he5: inv_tbl = 8'h0e;
      8'he6: inv_tbl = 8'hcf;
      8'he7: inv_tbl = 8'had;
      8'he8: inv_tbl = 8'h08;
      8'he9: inv_tbl = 8'h4e;
      8'hea: inv_tbl = 8'hd7;
      8'heb: inv_tbl = 8'he3;
      8'hec: inv_tbl = 8'h5d;
      8'hed: inv_tbl = 8'h50;
      8'hee: inv_tbl = 8'h1e;
      8'hef: inv_tbl = 8'hb3;
      8'hf0: inv_tbl = 8'h5b;
      8'hf1: inv_tbl = 8'h23;
      8'hf2: inv_tbl = 8'h38;
      8'hf3: inv_tbl = 8'h34;
      8'hf4: inv_tbl = 8'h68;
      8'hf5: inv_tbl = 8'h46;
      8'hf6: inv_tbl = 8'h03;
      8'hf7: inv_tbl = 8'h8c;
      8'hf8: inv_tbl = 8'hdd;
      8'hf9: inv_tbl = 8'h9c;
      8'hfa: inv_tbl = 8'h7d;
      8'hfb: inv_tbl = 8'ha0;
      8'hfc: inv_tbl = 8'hcd;
      8'hfd: inv_tbl = 8'h1a;
      8'hfe: inv_tbl = 8'h41;
      8'hff: inv_tbl = 8'h1c;
      default: inv_tbl = 8'h00;
    endcase
  endfunction

endmodule
