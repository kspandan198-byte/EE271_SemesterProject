module FP32_PACK_STAGE(
    input wire clk,
    input wire rst,
    input wire valid_in,

    input wire [28:0] normalized_fraction,
    input wire signed [8:0] normalized_exponent,
    input wire normalized_sign,

    input wire fraction_sign_in,
    input wire acc_sign_in,
    input wire [2:0] product_class_in,
    input wire [2:0] acc_class_in,
    input wire [31:0] acc_value_in,

    output reg valid_out,
    output reg [31:0] acc_out_fp32
);

    localparam [2:0] ZERO      = 3'b000;
    localparam [2:0] SUBNORMAL = 3'b001;
    localparam [2:0] NORMAL    = 3'b010;
    localparam [2:0] INFINITY  = 3'b011;
    localparam [2:0] NaN       = 3'b100;

    reg [31:0] packed_result_comb;

    wire acc_is_zero;
    wire acc_is_inf;
    wire acc_is_nan;

    assign acc_is_zero = (acc_class_in == ZERO);
    assign acc_is_inf  = (acc_class_in == INFINITY);
    assign acc_is_nan  = (acc_class_in == NaN);

    //====================================================
    // Right shift with sticky-bit preservation
    //====================================================

    function [28:0] shift_right_sticky;
        input [28:0] value;
        input [8:0] shift_amount;

        reg [28:0] shifted_value;
        reg sticky_value;

        begin
            shifted_value = value;
            sticky_value = 1'b0;

            if (shift_amount >= 9'd28) begin
                shifted_value = 29'b0;
                sticky_value = |value;
            end
            else begin
                if (shift_amount[0]) begin
                    sticky_value = sticky_value | shifted_value[0];
                    shifted_value = shifted_value >> 1;
                end

                if (shift_amount[1]) begin
                    sticky_value = sticky_value | (|shifted_value[1:0]);
                    shifted_value = shifted_value >> 2;
                end

                if (shift_amount[2]) begin
                    sticky_value = sticky_value | (|shifted_value[3:0]);
                    shifted_value = shifted_value >> 4;
                end

                if (shift_amount[3]) begin
                    sticky_value = sticky_value | (|shifted_value[7:0]);
                    shifted_value = shifted_value >> 8;
                end

                if (shift_amount[4]) begin
                    sticky_value = sticky_value | (|shifted_value[15:0]);
                    shifted_value = shifted_value >> 16;
                end
            end

            shifted_value[0] = shifted_value[0] | sticky_value;
            shift_right_sticky = shifted_value;
        end
    endfunction

    //====================================================
    // Round and pack finite FP32 result
    //====================================================

    function [31:0] pack_fp32;
        input result_sign;
        input signed [8:0] unbiased_exponent;
        input [28:0] fraction_value;

        reg [23:0] significand;
        reg round_up;
        reg fraction_carry;
        reg [22:0] rounded_fraction;

        reg [28:0] subnormal_fraction;
        reg [23:0] subnormal_significand;
        reg signed [8:0] subnormal_shift;

        reg signed [8:0] final_exponent;
        reg [7:0] biased_exponent;

        begin
            if (fraction_value == 29'b0) begin
                pack_fp32 = 32'b0;
            end

            //================================================
            // Subnormal result
            //================================================
            else if (unbiased_exponent < -9'sd126) begin
                subnormal_shift =
                    -9'sd126 - unbiased_exponent;

                subnormal_fraction =
                    shift_right_sticky(
                        fraction_value,
                        subnormal_shift[8:0]
                    );

                subnormal_significand =
                    {1'b0, subnormal_fraction[25:3]};

                // Round to nearest, ties to even
                if (subnormal_fraction[2] &&
                    (subnormal_fraction[1] ||
                     subnormal_fraction[0] ||
                     subnormal_fraction[3])) begin

                    subnormal_significand =
                        subnormal_significand + 24'd1;
                end

                // Rounded subnormal becomes minimum normal
                if (subnormal_significand[23]) begin
                    pack_fp32 = {
                        result_sign,
                        8'h01,
                        23'b0
                    };
                end
                else begin
                    pack_fp32 = {
                        result_sign,
                        8'h00,
                        subnormal_significand[22:0]
                    };
                end
            end

            //================================================
            // Normal result
            //================================================
            else begin
                significand = fraction_value[26:3];

                // Round to nearest, ties to even
                round_up =
                    fraction_value[2] &&
                    (fraction_value[1] ||
                     fraction_value[0] ||
                     fraction_value[3]);

                // Detect carry separately instead of using
                // a full 25-bit incrementer
                fraction_carry =
                    round_up && (&significand[22:0]);

                if (fraction_carry) begin
                    rounded_fraction = 23'b0;
                    final_exponent =
                        unbiased_exponent + 9'sd1;
                end
                else begin
                    rounded_fraction =
                        significand[22:0] +
                        {{22{1'b0}}, round_up};

                    final_exponent = unbiased_exponent;
                end

                // Exponent overflow
                if (final_exponent > 9'sd127) begin
                    pack_fp32 = {
                        result_sign,
                        8'hFF,
                        23'b0
                    };
                end
                else begin
                    biased_exponent =
                        final_exponent + 9'sd127;

                    pack_fp32 = {
                        result_sign,
                        biased_exponent,
                        rounded_fraction
                    };
                end
            end
        end
    endfunction

    //====================================================
    // Special-case selection
    //====================================================

    always @(*) begin
        packed_result_comb = 32'b0;

        // NaN propagation
        if (acc_is_nan || (product_class_in == NaN)) begin
            packed_result_comb = 32'h7FC00000;
        end

        // Existing accumulator is infinity
        else if (acc_is_inf) begin
            // Infinity plus opposite-signed infinity
            if ((product_class_in == INFINITY) &&
                (acc_sign_in != fraction_sign_in)) begin

                packed_result_comb = 32'h7FC00000;
            end
            else begin
                packed_result_comb = {
                    acc_sign_in,
                    8'hFF,
                    23'b0
                };
            end
        end

        // Product is infinity
        else if (product_class_in == INFINITY) begin
            packed_result_comb = {
                fraction_sign_in,
                8'hFF,
                23'b0
            };
        end

        // Product is zero
        else if (product_class_in == ZERO) begin
            if (acc_is_zero)
                packed_result_comb = 32'b0;
            else
                packed_result_comb = acc_value_in;
        end

        // Normal or subnormal finite result
        else begin
            packed_result_comb =
                pack_fp32(
                    normalized_sign,
                    normalized_exponent,
                    normalized_fraction
                );
        end
    end

    //====================================================
    // Final output register
    //====================================================

    always @(posedge clk) begin
        if (rst) begin
            valid_out    <= 1'b0;
            acc_out_fp32 <= 32'b0;
        end
        else begin
            valid_out <= valid_in;

            if (valid_in)
                acc_out_fp32 <= packed_result_comb;
        end
    end

endmodule