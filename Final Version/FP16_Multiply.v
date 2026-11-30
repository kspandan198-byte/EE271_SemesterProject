module FP16_Multiply(
    input wire [15:0] a_fp16,
    input wire [15:0] b_fp16,

    output wire signed [7:0] normalized_exponent,
    output wire [21:0] normalized_product,
    output wire product_sign,
    output wire [2:0] product_class
);

    localparam [2:0] ZERO     = 3'b000;
    localparam [2:0] NORMAL   = 3'b010;
    localparam [2:0] INFINITY = 3'b011;
    localparam [2:0] NaN      = 3'b100;


    wire [4:0] exponent_a;
    wire [4:0] exponent_b;
    wire [9:0] fraction_a;
    wire [9:0] fraction_b;

    wire exponent_zero_a;
    wire exponent_zero_b;
    wire exponent_special_a;
    wire exponent_special_b;
    wire fraction_zero_a;
    wire fraction_zero_b;

    wire is_zero_a;
    wire is_zero_b;
    wire is_inf_a;
    wire is_inf_b;
    wire is_nan_a;
    wire is_nan_b;
    wire product_is_finite_nonzero;

    assign exponent_a = a_fp16[14:10];
    assign exponent_b = b_fp16[14:10];

    assign fraction_a = a_fp16[9:0];
    assign fraction_b = b_fp16[9:0];

    assign product_sign = a_fp16[15] ^ b_fp16[15];

    assign exponent_zero_a = ~(|exponent_a);
    assign exponent_zero_b = ~(|exponent_b);

    assign exponent_special_a = &exponent_a;
    assign exponent_special_b = &exponent_b;

    assign fraction_zero_a = ~(|fraction_a);
    assign fraction_zero_b = ~(|fraction_b);

    assign is_zero_a =
        exponent_zero_a && fraction_zero_a;

    assign is_zero_b =
        exponent_zero_b && fraction_zero_b;

    assign is_inf_a =
        exponent_special_a && fraction_zero_a;

    assign is_inf_b =
        exponent_special_b && fraction_zero_b;

    assign is_nan_a =
        exponent_special_a && !fraction_zero_a;

    assign is_nan_b =
        exponent_special_b && !fraction_zero_b;

    assign product_class =
        (is_nan_a || is_nan_b ||
         (is_inf_a && is_zero_b) ||
         (is_inf_b && is_zero_a)) ? NaN :

        (is_zero_a || is_zero_b) ? ZERO :

        (is_inf_a || is_inf_b) ? INFINITY :

        NORMAL;

    assign product_is_finite_nonzero =
        !exponent_special_a &&
        !exponent_special_b &&
        !is_zero_a &&
        !is_zero_b;

  
    function [14:0] normalize_operand;
        input [9:0] fraction_value;

        reg [10:0] variable_significand;
        reg [3:0] shift_count;

        begin
            variable_significand = {1'b0, fraction_value};
            shift_count = 4'd0;

            if (fraction_value != 10'b0) begin

                if (variable_significand[10:3] == 8'b0) begin
                    variable_significand =
                        variable_significand << 8;

                    shift_count = shift_count + 4'd8;
                end

                if (variable_significand[10:7] == 4'b0) begin
                    variable_significand =
                        variable_significand << 4;

                    shift_count = shift_count + 4'd4;
                end

                if (variable_significand[10:9] == 2'b0) begin
                    variable_significand =
                        variable_significand << 2;

                    shift_count = shift_count + 4'd2;
                end

                if (variable_significand[10] == 1'b0) begin
                    variable_significand =
                        variable_significand << 1;

                    shift_count = shift_count + 4'd1;
                end

            end

            normalize_operand = {
                shift_count,
                variable_significand
            };
        end
    endfunction

    wire [14:0] subnormal_a;
    wire [14:0] subnormal_b;

    wire [10:0] significand_a;
    wire [10:0] significand_b;

    wire [3:0] left_shift_a;
    wire [3:0] left_shift_b;

    wire [4:0] effective_exponent_a;
    wire [4:0] effective_exponent_b;

    assign subnormal_a = normalize_operand(fraction_a);
    assign subnormal_b = normalize_operand(fraction_b);

    assign significand_a =
        exponent_zero_a ?
        subnormal_a[10:0] :
        {1'b1, fraction_a};

    assign significand_b =
        exponent_zero_b ?
        subnormal_b[10:0] :
        {1'b1, fraction_b};

    assign left_shift_a =
        exponent_zero_a ?
        subnormal_a[14:11] :
        4'd0;

    assign left_shift_b =
        exponent_zero_b ?
        subnormal_b[14:11] :
        4'd0;

    assign effective_exponent_a =
        exponent_zero_a ? 5'd1 : exponent_a;

    assign effective_exponent_b =
        exponent_zero_b ? 5'd1 : exponent_b;


    wire [21:0] raw_product;

    wire signed [7:0] exponent_base;
    wire signed [7:0] exponent_with_carry;
    wire signed [7:0] finite_exponent;

    wire [21:0] finite_product;

    assign raw_product =
        significand_a * significand_b;

    assign exponent_base =
        $signed({3'b000, effective_exponent_a})
      + $signed({3'b000, effective_exponent_b})
      - 8'sd30
      - $signed({4'b0000, left_shift_a})
      - $signed({4'b0000, left_shift_b});

    assign exponent_with_carry =
        exponent_base + 8'sd1;


    assign finite_product =
        raw_product[21] ?
        raw_product :
        {raw_product[20:0], 1'b0};

    assign finite_exponent =
        raw_product[21] ?
        exponent_with_carry :
        exponent_base;

    assign normalized_product =
        product_is_finite_nonzero ?
        finite_product :
        22'b0;

    assign normalized_exponent =
        product_is_finite_nonzero ?
        finite_exponent :
        8'sd0;

endmodule