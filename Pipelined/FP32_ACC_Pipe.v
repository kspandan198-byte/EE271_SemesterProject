module FP32_ACC_Pipeline(
    input wire clk,
    input wire rst,
    input wire en,

    input wire signed [7:0] normalized_exponent,
    input wire [21:0] normalized_fraction,
    input wire fraction_sign,
    input wire [2:0] product_class,

    input wire [31:0] acc_in_fp32,

    output wire [31:0] acc_out_fp32,
    output wire valid_out
);

    //====================================================
    // Stage 1: Register multiplier output
    //====================================================

    reg signed [7:0] multiplier_exponent_stage1;
    reg [21:0] multiplier_fraction_stage1;
    reg multiplier_sign_stage1;
    reg [2:0] multiplier_class_stage1;
    reg [31:0] accumulator_stage1;
    reg valid_stage1;

    always @(posedge clk) begin
        if (rst) begin
            multiplier_exponent_stage1 <= 8'sd0;
            multiplier_fraction_stage1 <= 22'b0;
            multiplier_sign_stage1     <= 1'b0;
            multiplier_class_stage1    <= 3'b000;
            accumulator_stage1         <= 32'b0;
            valid_stage1               <= 1'b0;
        end
        else begin
            valid_stage1 <= en;

            if (en) begin
                multiplier_exponent_stage1 <= normalized_exponent;
                multiplier_fraction_stage1 <= normalized_fraction;
                multiplier_sign_stage1     <= fraction_sign;
                multiplier_class_stage1    <= product_class;
                accumulator_stage1         <= acc_in_fp32;
            end
        end
    end

    //====================================================
    // Stage 2: Alignment
    //====================================================

       //====================================================
    // Stage 2: Alignment control
    //====================================================

    wire align_pre_valid;

    wire [27:0] align_fraction_extended_pre;
    wire [27:0] align_acc_extended_pre;

    wire align_shift_acc_pre;
    wire [8:0] align_shift_amount_pre;
    wire signed [8:0] align_common_exponent_pre;

    wire align_fraction_sign_pre;
    wire align_acc_sign_pre;
    wire [2:0] align_product_class_pre;
    wire [2:0] align_acc_class_pre;
    wire [31:0] align_acc_value_pre;

    FP32_ALIGN_PRE_STAGE U_ALIGN_PRE (
        .clk(clk),
        .rst(rst),
        .valid_in(valid_stage1),

        .normalized_exponent(multiplier_exponent_stage1),
        .normalized_fraction(multiplier_fraction_stage1),
        .fraction_sign(multiplier_sign_stage1),
        .product_class(multiplier_class_stage1),
        .acc_in_fp32(accumulator_stage1),

        .valid_out(align_pre_valid),

        .fraction_extended_out(align_fraction_extended_pre),
        .acc_extended_out(align_acc_extended_pre),

        .shift_acc_out(align_shift_acc_pre),
        .shift_amount_out(align_shift_amount_pre),
        .common_exponent_out(align_common_exponent_pre),

        .fraction_sign_out(align_fraction_sign_pre),
        .acc_sign_out(align_acc_sign_pre),
        .product_class_out(align_product_class_pre),
        .acc_class_out(align_acc_class_pre),
        .acc_value_out(align_acc_value_pre)
    );

    //====================================================
    // Stage 3: Sticky-shift alignment
    //====================================================

    wire align_valid;
    wire [27:0] align_fraction;
    wire [27:0] align_acc;
    wire signed [8:0] align_common_exponent;

    wire align_fraction_sign;
    wire align_acc_sign;
    wire [2:0] align_product_class;
    wire [2:0] align_acc_class;
    wire [31:0] align_acc_value;

    FP32_ALIGN_SHIFT_STAGE U_ALIGN_SHIFT (
        .clk(clk),
        .rst(rst),
        .valid_in(align_pre_valid),

        .fraction_extended_in(align_fraction_extended_pre),
        .acc_extended_in(align_acc_extended_pre),

        .shift_acc_in(align_shift_acc_pre),
        .shift_amount_in(align_shift_amount_pre),
        .common_exponent_in(align_common_exponent_pre),

        .fraction_sign_in(align_fraction_sign_pre),
        .acc_sign_in(align_acc_sign_pre),
        .product_class_in(align_product_class_pre),
        .acc_class_in(align_acc_class_pre),
        .acc_value_in(align_acc_value_pre),

        .valid_out(align_valid),

        .aligned_fraction(align_fraction),
        .aligned_acc(align_acc),
        .common_exponent(align_common_exponent),

        .fraction_sign_out(align_fraction_sign),
        .acc_sign_out(align_acc_sign),
        .product_class_out(align_product_class),
        .acc_class_out(align_acc_class),
        .acc_value_out(align_acc_value)
    );

    //====================================================
    // Stage 3: Add/Subtract
    //====================================================

    wire add_valid;
    wire [28:0] add_result_sum;
    wire add_result_sign;
    wire signed [8:0] add_common_exponent;
    wire add_fraction_sign;
    wire add_acc_sign;
    wire [2:0] add_product_class;
    wire [2:0] add_acc_class;
    wire [31:0] add_acc_value;

    FP32_ADD_STAGE U_ADD (
        .clk(clk),
        .rst(rst),
        .valid_in(align_valid),

        .aligned_fraction(align_fraction),
        .aligned_acc(align_acc),
        .common_exponent_in(align_common_exponent),

        .fraction_sign_in(align_fraction_sign),
        .acc_sign_in(align_acc_sign),

        .product_class_in(align_product_class),
        .acc_class_in(align_acc_class),
        .acc_value_in(align_acc_value),

        .valid_out(add_valid),

        .result_sum(add_result_sum),
        .result_sign(add_result_sign),
        .common_exponent_out(add_common_exponent),

        .fraction_sign_out(add_fraction_sign),
        .acc_sign_out(add_acc_sign),
        .product_class_out(add_product_class),
        .acc_class_out(add_acc_class),
        .acc_value_out(add_acc_value)
    );

    //====================================================
    // Stage 4: Normalize
    //====================================================

    wire normalize_valid;
    wire [28:0] normalize_fraction;
    wire signed [8:0] normalize_exponent;
    wire normalize_sign;
    wire normalize_fraction_sign;
    wire normalize_acc_sign;
    wire [2:0] normalize_product_class;
    wire [2:0] normalize_acc_class;
    wire [31:0] normalize_acc_value;

    FP32_NORMALIZE_STAGE U_NORMALIZE (
        .clk(clk),
        .rst(rst),
        .valid_in(add_valid),

        .result_sum_in(add_result_sum),
        .result_sign_in(add_result_sign),
        .common_exponent_in(add_common_exponent),

        .fraction_sign_in(add_fraction_sign),
        .acc_sign_in(add_acc_sign),
        .product_class_in(add_product_class),
        .acc_class_in(add_acc_class),
        .acc_value_in(add_acc_value),

        .valid_out(normalize_valid),

        .normalized_fraction(normalize_fraction),
        .normalized_exponent(normalize_exponent),
        .normalized_sign(normalize_sign),

        .fraction_sign_out(normalize_fraction_sign),
        .acc_sign_out(normalize_acc_sign),
        .product_class_out(normalize_product_class),
        .acc_class_out(normalize_acc_class),
        .acc_value_out(normalize_acc_value)
    );

    //====================================================
    // Stage 5: Round, special cases, and pack
    //====================================================

    FP32_PACK_STAGE U_PACK (
        .clk(clk),
        .rst(rst),
        .valid_in(normalize_valid),

        .normalized_fraction(normalize_fraction),
        .normalized_exponent(normalize_exponent),
        .normalized_sign(normalize_sign),

        .fraction_sign_in(normalize_fraction_sign),
        .acc_sign_in(normalize_acc_sign),
        .product_class_in(normalize_product_class),
        .acc_class_in(normalize_acc_class),
        .acc_value_in(normalize_acc_value),

        .valid_out(valid_out),
        .acc_out_fp32(acc_out_fp32)
    );

endmodule