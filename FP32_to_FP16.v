module FP32_TO_FP16(
    input wire [31:0] fp32_in,
    output reg [15:0] fp16_out
);

    wire sign;
    wire [7:0] exponent;
    wire [22:0] fraction;

    reg [23:0] significand;
    reg [9:0] half_fraction;
    reg [9:0] sub_fraction;
    reg [10:0] rounded_fraction;
    reg [10:0] rounded_sub_fraction;

    reg guard_bit;
    reg sticky_bit;
    reg round_up;

    reg [63:0] significand_extended;
    reg [63:0] shifted_subnormal;

    integer unbiased_exponent;
    integer half_exponent;
    integer shift_amount;
    integer i;

    assign sign = fp32_in[31];
    assign exponent = fp32_in[30:23];
    assign fraction = fp32_in[22:0];

    always @(*) begin
        fp16_out = 16'b0;

        significand = {1'b1, fraction};
        significand_extended = {40'b0, significand};
        shifted_subnormal = 64'b0;

        half_fraction = 10'b0;
        sub_fraction = 10'b0;
        rounded_fraction = 11'b0;
        rounded_sub_fraction = 11'b0;

        guard_bit = 1'b0;
        sticky_bit = 1'b0;
        round_up = 1'b0;

        unbiased_exponent = 0;
        half_exponent = 0;
        shift_amount = 0;

        // Zero
        if ((exponent == 8'b0) && (fraction == 23'b0)) begin
            fp16_out = {sign, 15'b0};
        end

        // FP32 subnormal values are too small for FP16
        else if (exponent == 8'b0) begin
            fp16_out = {sign, 15'b0};
        end

        // Infinity or NaN
        else if (exponent == 8'hFF) begin
            if (fraction == 23'b0)
                fp16_out = {sign, 5'h1F, 10'b0};
            else
                fp16_out = {sign, 5'h1F, 10'h200};
        end

        else begin
            unbiased_exponent = exponent - 127;

            // FP16 normal result
            if (unbiased_exponent >= -14) begin

                half_exponent = unbiased_exponent + 15;
                half_fraction = fraction[22:13];

                guard_bit = fraction[12];
                sticky_bit = |fraction[11:0];

                // Round to nearest, ties to even
                round_up =
                    guard_bit &&
                    (sticky_bit || half_fraction[0]);

                rounded_fraction =
                    {1'b0, half_fraction} +
                    (round_up ? 11'd1 : 11'd0);

                if (rounded_fraction[10]) begin
                    half_exponent = half_exponent + 1;
                    half_fraction = 10'b0;
                end
                else begin
                    half_fraction = rounded_fraction[9:0];
                end

                // FP16 overflow
                if (half_exponent >= 31)
                    fp16_out = {sign, 5'h1F, 10'b0};
                else
                    fp16_out = {
                        sign,
                        half_exponent[4:0],
                        half_fraction
                    };
            end

            // FP16 subnormal result
            else begin
                shift_amount = -unbiased_exponent - 1;

                if (shift_amount < 64) begin
                    shifted_subnormal =
                        significand_extended >> shift_amount;

                    sub_fraction =
                        shifted_subnormal[9:0];

                    guard_bit =
                        significand_extended[shift_amount - 1];

                    sticky_bit = 1'b0;

                    for (i = 0; i < 64; i = i + 1) begin
                        if (i < (shift_amount - 1))
                            sticky_bit =
                                sticky_bit | significand_extended[i];
                    end

                    round_up =
                        guard_bit &&
                        (sticky_bit || sub_fraction[0]);

                    rounded_sub_fraction =
                        {1'b0, sub_fraction} +
                        (round_up ? 11'd1 : 11'd0);

                    // Rounding promoted subnormal to minimum normal
                    if (rounded_sub_fraction[10])
                        fp16_out = {sign, 5'h01, 10'b0};
                    else
                        fp16_out = {
                            sign,
                            5'b0,
                            rounded_sub_fraction[9:0]
                        };
                end
                else begin
                    fp16_out = {sign, 15'b0};
                end
            end
        end
    end

endmodule