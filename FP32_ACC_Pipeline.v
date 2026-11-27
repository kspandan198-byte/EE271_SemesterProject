module FP32_ACC_Pipeline(
    input wire clk,
    input wire rst,
    input wire en,
    input signed [7:0] normalized_exponent,
    input wire [21:0] normalized_fraction,
    input wire fraction_sign,
    input wire [2:0] product_class,
    input wire [31:0] acc_in_fp32,
    output reg [31:0] acc_out_fp32,
    output reg        valid_out);

    localparam  [2:0] ZERO      = 3'b000;
    localparam  [2:0] SUBNORMAL = 3'b001;
    localparam  [2:0] NORMAL    = 3'b010;
    localparam  [2:0] INFINITY  = 3'b011;
    localparam  [2:0] NaN       = 3'b100;

    localparam [31:0] QNAN = 32'h7FC00000;

    //========================================================================
    // Valid chain (only registers with reset)
    //========================================================================
    reg v1, v2, v3, v4;

    always @(posedge clk) begin
        if (rst) begin
            v1 <= 1'b0;
            v2 <= 1'b0;
            v3 <= 1'b0;
            v4 <= 1'b0;
        end
        else begin
            v1 <= en;
            v2 <= v1;
            v3 <= v2;
            v4 <= v3;
        end
    end

    //========================================================================
    // Functions
    //========================================================================

    // Right shift with sticky OR-ed into bit 0.
    // Sticky comes from a mask derived from the shift amount, so it is
    // computed in parallel with the shifter (not chained through its levels).
    function [27:0] shr_sticky;
        input [27:0] value;
        input [7:0]  shamt;
        reg   [27:0] mask;
        reg   [27:0] shifted;
        reg          sticky;
        begin
            if (|shamt[7:5]) begin
                shifted = 28'b0;
                sticky  = |value;
            end
            else begin
                mask    = ~(28'hFFFFFFF << shamt[4:0]);
                sticky  = |(value & mask);
                shifted = value >> shamt[4:0];
            end
            shifted[0] = shifted[0] | sticky;
            shr_sticky = shifted;
        end
    endfunction

    // Parallel leading-zero count of a 27-bit vector (result valid if v != 0).
    // Each stage looks at fixed slices of x and only the final select depends
    // on the earlier count bits, so there is no serial shift in the count.
    function [4:0] lzc27;
        input [26:0] v;
        reg   [31:0] x;
        reg   [4:0]  n;
        begin
            x    = {v, 5'b0};
            n[4] = ~|x[31:16];
            n[3] = ~|x[31 - 16*n[4]   -: 8];
            n[2] = ~|x[31 - 8*n[4:3]  -: 4];
            n[1] = ~|x[31 - 4*n[4:2]  -: 2];
            n[0] = ~ x[31 - 2*n[4:1]];
            lzc27 = n;
        end
    endfunction

    //========================================================================
    // Stage 1: unpack accumulator, exponent difference, swap, special cases
    //========================================================================
    wire        a_sign      = acc_in_fp32[31];
    wire [7:0]  a_exp       = acc_in_fp32[30:23];
    wire [22:0] a_frac      = acc_in_fp32[22:0];

    wire a_exp_zero  = (a_exp  == 8'h00);
    wire a_exp_ones  = (a_exp  == 8'hFF);
    wire a_frac_zero = (a_frac == 23'b0);

    wire a_is_zero = a_exp_zero & a_frac_zero;
    wire a_is_inf  = a_exp_ones & a_frac_zero;
    wire a_is_nan  = a_exp_ones & ~a_frac_zero;

    wire p_is_zero = (product_class == ZERO);
    wire p_is_inf  = (product_class == INFINITY);
    wire p_is_nan  = (product_class == NaN);

    // Unbiased exponents. Zero and subnormal accumulators both use -126, so
    // the common exponent is never below -126 (tiny products are denormalized
    // here, in the aligner).
    wire [23:0]       a_sig   = {~a_exp_zero, a_frac};
    wire signed [8:0] a_exp_u = a_exp_zero ? -9'sd126
                                           : ($signed({1'b0, a_exp}) - 9'sd127);
    wire signed [8:0] p_exp_u = {normalized_exponent[7], normalized_exponent};

    // Both subtractions in parallel; compare is just the sign of the first
    wire signed [8:0] d_pa = p_exp_u - a_exp_u;
    wire signed [8:0] d_ap = a_exp_u - p_exp_u;
    wire              p_ge = ~d_pa[8];

    // 28-bit significands: [27]=0, [26]=leading one, [25:3]=fraction, [2:0]=GRS
    wire [27:0] p_sig28 = {1'b0, normalized_fraction, 5'b0};
    wire [27:0] a_sig28 = {1'b0, a_sig, 3'b0};

    wire [27:0]       big_c        = p_ge ? p_sig28       : a_sig28;
    wire [27:0]       small_c      = p_ge ? a_sig28       : p_sig28;
    wire              big_sign_c   = p_ge ? fraction_sign : a_sign;
    wire              small_sign_c = p_ge ? a_sign        : fraction_sign;
    wire signed [8:0] exp_c        = p_ge ? p_exp_u       : a_exp_u;
    wire [7:0]        shamt_c      = p_ge ? d_pa[7:0]     : d_ap[7:0];

    // Special-case resolution
    reg         sp_flag_c;
    reg  [31:0] sp_res_c;

    always @(*) begin
        sp_flag_c = 1'b1;
        sp_res_c  = 32'b0;

        if (a_is_nan || p_is_nan) begin
            sp_res_c = QNAN;
        end
        else if (a_is_inf) begin
            if (p_is_inf && (a_sign != fraction_sign))
                sp_res_c = QNAN;
            else
                sp_res_c = {a_sign, 8'hFF, 23'b0};
        end
        else if (p_is_inf) begin
            sp_res_c = {fraction_sign, 8'hFF, 23'b0};
        end
        else if (p_is_zero) begin
            if (a_is_zero)
                sp_res_c = {fraction_sign & a_sign, 31'b0};
            else
                sp_res_c = acc_in_fp32;
        end
        else begin
            sp_flag_c = 1'b0;
        end
    end

    // Stage 1 registers
    reg [27:0]       s1_big, s1_small;
    reg              s1_big_sign, s1_small_sign;
    reg signed [8:0] s1_exp;
    reg [7:0]        s1_shamt;
    reg              s1_sp_flag;
    reg [31:0]       s1_sp_res;

    always @(posedge clk) begin
        s1_big        <= big_c;
        s1_small      <= small_c;
        s1_big_sign   <= big_sign_c;
        s1_small_sign <= small_sign_c;
        s1_exp        <= exp_c;
        s1_shamt      <= shamt_c;
        s1_sp_flag    <= sp_flag_c;
        s1_sp_res     <= sp_res_c;
    end

    //========================================================================
    // Stage 2: align the smaller operand
    //========================================================================
    reg [27:0]       s2_big, s2_small;
    reg              s2_big_sign, s2_small_sign;
    reg signed [8:0] s2_exp;
    reg              s2_sp_flag;
    reg [31:0]       s2_sp_res;

    always @(posedge clk) begin
        s2_big        <= s1_big;
        s2_small      <= shr_sticky(s1_small, s1_shamt);
        s2_big_sign   <= s1_big_sign;
        s2_small_sign <= s1_small_sign;
        s2_exp        <= s1_exp;
        s2_sp_flag    <= s1_sp_flag;
        s2_sp_res     <= s1_sp_res;
    end

    //========================================================================
    // Stage 3: add / subtract (all three results computed in parallel)
    //========================================================================
    wire        same_sign = (s2_big_sign == s2_small_sign);

    wire [28:0] sum_c  = {1'b0, s2_big}   + {1'b0, s2_small};
    wire [28:0] d_bs_c = {1'b0, s2_big}   - {1'b0, s2_small};
    wire [28:0] d_sb_c = {1'b0, s2_small} - {1'b0, s2_big};
    wire        neg_c  = d_bs_c[28];

    wire [27:0] res_c      = same_sign ? sum_c[27:0]
                                       : (neg_c ? d_sb_c[27:0] : d_bs_c[27:0]);
    wire        res_sign_c = same_sign ? s2_big_sign
                                       : (neg_c ? s2_small_sign : s2_big_sign);

    // Exponent-derived constants for S4 (computed in parallel with the adder).
    // s2_exp is in [-126, 127].
    wire [9:0] avail_full = {s2_exp[8], s2_exp} + 10'd126;        // 0..253
    wire [4:0] avail_c    = (avail_full >= 10'd31) ? 5'd31 : avail_full[4:0];
    wire [7:0] ebias_c    = s2_exp[7:0] + 8'd127;                 // E+127
    wire [7:0] ebias1_c   = s2_exp[7:0] + 8'd128;                 // E+128 (carry case)
    wire       emax_c     = (s2_exp == 9'sd127);

    reg [27:0] s3_sum;
    reg        s3_sign;
    reg [7:0]  s3_ebias, s3_ebias1;
    reg [4:0]  s3_avail;
    reg        s3_emax;
    reg        s3_sp_flag;
    reg [31:0] s3_sp_res;

    always @(posedge clk) begin
        s3_sum     <= res_c;
        s3_sign    <= res_sign_c;
        s3_ebias   <= ebias_c;
        s3_ebias1  <= ebias1_c;
        s3_avail   <= avail_c;
        s3_emax    <= emax_c;
        s3_sp_flag <= s2_sp_flag;
        s3_sp_res  <= s2_sp_res;
    end

    //========================================================================
    // Stage 4: normalize (LZC + one shift, clamped at the subnormal boundary)
    //========================================================================
    wire        carry    = s3_sum[27];
    wire        sum_zero = ~|s3_sum;

    wire [4:0]  lz       = lzc27(s3_sum[26:0]);
    wire        clamp    = (s3_avail < lz);          // result will be subnormal
    wire [4:0]  sh       = clamp ? s3_avail : lz;

    wire [27:0] shl      = s3_sum << sh;
    wire [25:0] frac_nc  = shl[25:0];
    wire [25:0] frac_c   = {s3_sum[26:2], s3_sum[1] | s3_sum[0]};

    // Biased exponent field: 0 for subnormal / zero
    wire [7:0]  expf_nc  = (clamp | sum_zero) ? 8'h00
                                              : (s3_ebias - {3'b000, sh});

    wire [25:0] n_frac_c = carry ? frac_c      : frac_nc;
    wire [7:0]  n_expf_c = carry ? s3_ebias1   : expf_nc;
    wire        n_ovf_c  = carry & s3_emax;
    wire        n_sign_c = sum_zero ? 1'b0 : s3_sign;   // exact cancel -> +0

    reg [25:0] s4_frac;
    reg [7:0]  s4_expf;
    reg        s4_sign;
    reg        s4_ovf;
    reg        s4_sp_flag;
    reg [31:0] s4_sp_res;

    always @(posedge clk) begin
        s4_frac    <= n_frac_c;
        s4_expf    <= n_expf_c;
        s4_sign    <= n_sign_c;
        s4_ovf     <= n_ovf_c;
        s4_sp_flag <= s3_sp_flag;
        s4_sp_res  <= s3_sp_res;
    end

    //========================================================================
    // Stage 5: round (nearest-even) + pack + output register
    //   {exp,frac} + round_up: a fraction carry ripples into the exponent,
    //   which gives subnormal->normal and max-normal->inf automatically.
    //========================================================================
    wire        lsb      = s4_frac[3];
    wire        guard    = s4_frac[2];
    wire        rs       = s4_frac[1] | s4_frac[0];
    wire        round_up = guard & (rs | lsb);

    wire [30:0] rounded  = {s4_expf, s4_frac[25:3]} + {30'b0, round_up};

    wire [31:0] packed_c = s4_ovf ? {s4_sign, 8'hFF, 23'b0}
                                  : {s4_sign, rounded};

    wire [31:0] result_c = s4_sp_flag ? s4_sp_res : packed_c;

    always @(posedge clk) begin
    if (rst) begin
        acc_out_fp32 <= 32'b0;
        valid_out    <= 1'b0;
    end
    else begin
        valid_out <= v4;

        if (v4)
            acc_out_fp32 <= result_c;
    end
end

endmodule