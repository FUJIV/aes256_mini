//-----------------------------------------------------------------------------
// aes256_mini
//   Area-optimized AES-256 encrypt / decrypt core (byte-serial).
//   Target : AMD Spartan UltraScale+ (XCSUxxP)
//
//   - Data path is 8-bit wide with a single shared S-box
//     (forward / inverse, also used by the key schedule).
//   - State (128 bit) is held in a 32-deep x 8-bit dynamic shift register
//     (maps to SRLC32E).  Old and new state co-exist in it during a pass.
//   - Round key (256 bit window) is held in a 32 x 8-bit single-port
//     distributed RAM split into even / odd byte banks, and is expanded
//     in place (forward for encryption, backward for decryption).
//   - (Inv)MixColumns is a bit-serial (Horner) constant multiply-accumulate
//     on a single 8-bit accumulator.
//   - Control registers use asynchronous active-low reset.  The storage
//     arrays (st_mem / ke_mem / ko_mem) intentionally have no reset so that
//     they map to SRL / LUTRAM; they are fully rewritten by every load.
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
  // Phase encoding
  //---------------------------------------------------------------------------
  localparam [2:0] PH_IDLE = 3'd0;  // wait / load 16 beats
  localparam [2:0] PH_PRE  = 3'd1;  // (dec only) forward key expansion
  localparam [2:0] PH_INIT = 3'd2;  // initial AddRoundKey
  localparam [2:0] PH_A    = 3'd3;  // (Inv)ShiftRows + (Inv)SubBytes (+ARK)
  localparam [2:0] PH_B    = 3'd4;  // (Inv)MixColumns (+ARK)

  //---------------------------------------------------------------------------
  // Registers
  //---------------------------------------------------------------------------
  reg  [2:0] phase_r;   // current phase
  reg  [3:0] byte_r;    // byte index in a pass / beat counter in IDLE
  reg  [1:0] tap_r;     // tap index (column row offset)
  reg  [1:0] bit_r;     // MixColumns coefficient bit step (bit = ~bit_r)
  reg  [3:0] rnd_r;     // round counter
  reg        enc_r;     // 1: encrypt, 0: decrypt
  reg  [7:0] acc_r;     // MixColumns accumulator
  reg  [7:0] tmp_r;     // key schedule temporary (t value)

  // Storage is forced to SRL / LUTRAM so that no block RAM is used.
  (* srl_style = "srl" *)
  reg  [7:0] st_mem [0:31];  // state shift register (no reset -> SRL)
  (* ram_style = "distributed" *)
  reg  [7:0] ke_mem [0:15];  // key RAM, even bytes (no reset -> LUTRAM)
  (* ram_style = "distributed" *)
  reg  [7:0] ko_mem [0:15];  // key RAM, odd bytes  (no reset -> LUTRAM)

  //---------------------------------------------------------------------------
  // Control decode
  //---------------------------------------------------------------------------
  wire       ph_idle  = (phase_r == PH_IDLE);
  wire       ph_pre   = (phase_r == PH_PRE);
  wire       ph_init  = (phase_r == PH_INIT);
  wire       ph_a     = (phase_r == PH_A);
  wire       ph_b     = (phase_r == PH_B);
  wire       st_pass  = ph_init | ph_a | ph_b;
  wire       tap0     = (tap_r == 2'd0);
  wire       last_q   = ~ph_b | (bit_r == 2'd3);  // last bit step of a byte
  wire       tap2     = (tap_r == 2'd2) & last_q;
  wire       tap3     = (tap_r == 2'd3) & last_q;  // byte done (write cycle)
  wire [1:0] bit_ini  = {enc_r, 1'b0};             // enc: bits 1..0, dec: 3..0
  wire       load     = ph_idle & dk_valid;
  wire       load_end = load & (byte_r == 4'd15);
  wire       pass_end = (byte_r == 4'd15) & tap3;
  wire       last_rnd = enc_r ? (rnd_r == 4'd14) : (rnd_r == 4'd0);
  wire       final_a  = ph_a & last_rnd;
  wire       ark_en   = ph_init | (ph_a & (~enc_r | last_rnd)) | (ph_b & enc_r);
  wire       kupd_en  = ph_pre | (ph_init & enc_r) | ph_b;
  wire       st_shift = load | (st_pass & tap3);
  wire [3:0] rnd_step = enc_r ? (rnd_r + 4'd1) : (rnd_r - 4'd1);

  //---------------------------------------------------------------------------
  // Key schedule
  //   The key RAM is a 32-byte circular window of the expanded key; absolute
  //   key byte kb lives in slot kb % 32.  A slot update is always
  //     slot <= slot ^ t(kb)
  //   forward : kb = 16*(rnd+2) + byte      (generate rk[rnd+2] over rk[rnd])
  //   backward: kb = 16*(rnd+1) + 15 - byte (recover rk[rnd-1] from rk[rnd+1])
  //   so slot = {rnd[0], byte} inverted on backward (dec PH_B) passes.
  //   t(kb) is derived from word j-1 (j = kb/4, m = kb%4):
  //     j%8==0 : S(w[j-1][(m+1)%4]) ^ (m==0 ? Rcon : 0)
  //     j%8==4 : S(w[j-1][m])
  //     else   :   w[j-1][m]
  //   Rcon index (j/8) is rnd[3:1] + 1 in every pass that applies it.
  //---------------------------------------------------------------------------
  wire       k_rev    = ph_b & ~enc_r;
  wire [4:0] k_slot   = {rnd_r[0], byte_r} ^ {5{k_rev}};
  wire       k_rot    = (k_slot[4:2] == 3'd0);  // j % 8 == 0 : RotWord+SubWord+Rcon
  wire       k_sub    = (k_slot[3:2] == 2'd0);  // j % 4 == 0 : SubWord
  wire [4:0] k_src    = {k_slot[4:2] - 3'd1, k_slot[1:0] + {1'b0, k_rot}};
  wire [7:0] k_rcon   = (k_slot == 5'd0) ? (8'h01 << rnd_r[3:1]) : 8'h00;
  wire [4:0] key_slot = (tap_r == 2'd2) ? k_src : k_slot;
  wire [3:0] key_addr = ph_idle ? byte_r : key_slot[4:1];
  wire [7:0] ke_rd    = ke_mem[key_addr];
  wire [7:0] ko_rd    = ko_mem[key_addr];
  wire [7:0] key_rd   = key_slot[0] ? ko_rd : ke_rd;
  wire       key_we   = kupd_en & tap3;
  wire       ke_we    = load | (key_we & ~key_slot[0]);
  wire       ko_we    = load | (key_we &  key_slot[0]);
  wire [7:0] ke_wd    = ph_idle ? key_in[15:8] : (ke_rd ^ tmp_r);
  wire [7:0] ko_wd    = ph_idle ? key_in[7:0]  : (ko_rd ^ tmp_r);

  //---------------------------------------------------------------------------
  // State read address
  //   Old byte j sits at SRL position 15 - j + (bytes written in this pass).
  //---------------------------------------------------------------------------
  wire [1:0] col      = byte_r[3:2];
  wire [1:0] row      = byte_r[1:0];
  //   INIT : j = i                -> 15
  //   A enc: j = {col+row, row}   -> 15 - 4*row + 16*(col+row >= 4)
  //   A dec: j = {col-row, row}   -> 15 + 4*row - 16*(col < row)
  //   B    : j = {col, row+tap}   -> 15 - tap   +  4*(row+tap >= 4)
  wire       wrap_a   = enc_r ? (({1'b0, col} + {1'b0, row}) >= 3'd4) : (col < row);
  wire       wrap_b   = ({1'b0, row} + {1'b0, tap_r}) >= 3'd4;
  wire [2:0] adr_ae   = 3'd3 - {1'b0, row} + {wrap_a, 2'b00};
  wire [2:0] adr_ad   = 3'd3 + {1'b0, row} - {wrap_a, 2'b00};
  wire [2:0] adr_b    = 3'd3 + {2'b00, wrap_b};
  wire [4:0] st_addr  = ph_b ? {adr_b, ~tap_r} :
                        ph_a ? {(enc_r ? adr_ae : adr_ad), 2'b11} : 5'd15;
  wire [7:0] st_rd    = st_mem[st_addr];

  //---------------------------------------------------------------------------
  // Shared S-box
  //---------------------------------------------------------------------------
  wire [7:0] sb_x     = tap_r[1] ? key_rd : st_rd;
  wire [7:0] sb_y;

  // keep_hierarchy: flattening lets synthesis merge the input/output muxes
  // into the S-box table, which costs ~25 LUTs more on UltraScale+.
  (* keep_hierarchy = "yes" *)
  aes256_mini_sbox u_sbox (
    .x   (sb_x),
    .inv (~enc_r & ph_a),
    .y   (sb_y)
  );

  //---------------------------------------------------------------------------
  // Data path
  //---------------------------------------------------------------------------
  wire [7:0] dp_x     = ph_a ? sb_y : st_rd;
  // Horner (MSB first) bit-serial constant multiply-accumulate:
  //   for bit = msb..0 : for tap = 0..3 : acc = (tap==0 ? 2*acc : acc) ^ c[tap][bit]*x[tap]
  wire       acc_clr  = tap0 & (bit_r == bit_ini);
  wire [7:0] acc_base = acc_clr ? 8'h00 : (tap0 ? xtime(acc_r) : acc_r);
  wire       acc_add  = ph_b ? mc_cbit(enc_r, ~bit_r, tap_r) : tap0;
  wire [7:0] acc_nxt  = acc_base ^ (acc_add ? dp_x : 8'h00);
  wire [7:0] wdata    = acc_nxt ^ (ark_en ? key_rd : 8'h00);
  wire [7:0] st_din   = ph_idle ? d_in : wdata;
  wire [7:0] t_val    = (k_sub ? sb_y : key_rd) ^ k_rcon;

  //---------------------------------------------------------------------------
  // Sequential logic (one always block per register)
  //---------------------------------------------------------------------------
  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      phase_r <= PH_IDLE;
    else if (load_end)
      phase_r <= enc_r ? PH_INIT : PH_PRE;  // enc_r sampled at 1st beat
    else if (pass_end) begin
      case (phase_r)
        PH_PRE  : phase_r <= (rnd_r == 4'd12) ? PH_INIT : PH_PRE;
        PH_INIT : phase_r <= PH_A;
        PH_A    : phase_r <= last_rnd ? PH_IDLE : PH_B;
        PH_B    : phase_r <= PH_A;
        default : phase_r <= PH_IDLE;
      endcase
    end
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      byte_r <= 4'd0;
    else if (load | (~ph_idle & tap3))
      byte_r <= byte_r + 4'd1;
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      tap_r <= 2'd0;
    else if (~ph_idle)
      tap_r <= tap_r + 2'd1;
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      bit_r <= 2'd0;
    else if (ph_idle | tap3)
      bit_r <= bit_ini;
    else if (tap_r == 2'd3)
      bit_r <= bit_r + 2'd1;
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      rnd_r <= 4'd0;
    else if (ph_idle)
      rnd_r <= 4'd0;
    else if (pass_end) begin
      if (ph_pre)
        rnd_r <= (rnd_r == 4'd12) ? 4'd14 : (rnd_r + 4'd1);
      else if (ph_init | ph_b)
        rnd_r <= rnd_step;
    end
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      enc_r <= 1'b1;
    else if (load & (byte_r == 4'd0))
      enc_r <= enc1dec0;
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      acc_r <= 8'h00;
    else if (st_pass)
      acc_r <= acc_nxt;
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      tmp_r <= 8'h00;
    else if (tap2 & kupd_en)
      tmp_r <= t_val;
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      d_out_r <= 8'h00;
    else if (final_a & tap3)
      d_out_r <= st_din;  // == wdata outside IDLE
  end

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n)
      d_out_valid_r <= 1'b0;
    else
      d_out_valid_r <= final_a & tap3;
  end

  // State shift register (SRLC32E), no reset by design
  integer n;
  always @(posedge clk) begin
    if (st_shift) begin
      st_mem[0] <= st_din;
      for (n = 1; n < 32; n = n + 1)
        st_mem[n] <= st_mem[n-1];
    end
  end

  // Key RAM even bank (distributed RAM), no reset by design
  always @(posedge clk) begin
    if (ke_we)
      ke_mem[key_addr] <= ke_wd;
  end

  // Key RAM odd bank (distributed RAM), no reset by design
  always @(posedge clk) begin
    if (ko_we)
      ko_mem[key_addr] <= ko_wd;
  end

  //---------------------------------------------------------------------------
  // Functions
  //---------------------------------------------------------------------------
  function [7:0] xtime;
    input [7:0] a;
    xtime = {a[6:0], 1'b0} ^ (a[7] ? 8'h1b : 8'h00);
  endfunction

  // bit b of the (Inv)MixColumns coefficient for tap k
  //   enc : {2, 3, 1, 1}   dec : {14, 11, 13, 9}
  function mc_cbit;
    input       e;
    input [1:0] b;
    input [1:0] k;
    case (b)
      2'd0    : mc_cbit = (k != 2'd0);
      2'd1    : mc_cbit = ~k[1];
      2'd2    : mc_cbit = ~e & ~k[0];
      default : mc_cbit = ~e;
    endcase
  endfunction

endmodule
