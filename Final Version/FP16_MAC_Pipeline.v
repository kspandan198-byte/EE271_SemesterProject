module FP16_MAC_Pipeline(
    input wire clk,
    input wire rst,
    input wire en,
    input wire [15:0] a_fp16,
    input wire [15:0] b_fp16,

    output wire [31:0] acc_fp32,
    output wire [15:0] acc_fp16,
    output wire valid_out
);

    wire signed [7:0] normalized_exponent;
    wire [21:0] normalized_fraction;
    wire fraction_sign;
    wire [2:0] product_class;

    wire [31:0] acc_state;

    FP16_Multiply U1 (
        .a_fp16(a_fp16),
        .b_fp16(b_fp16),
        .normalized_exponent(normalized_exponent),
        .normalized_product(normalized_fraction),
        .product_sign(fraction_sign),
        .product_class(product_class)
    );

    FP32_ACC_Pipeline U2 (
        .clk(clk),
        .rst(rst),
        .en(en),

        .normalized_exponent(normalized_exponent),
        .normalized_fraction(normalized_fraction),
        .fraction_sign(fraction_sign),
        .product_class(product_class),

        .acc_in_fp32(acc_state),
        .acc_out_fp32(acc_state),
        .valid_out(valid_out)
    );

    assign acc_fp32 = acc_state;

    FP32_TO_FP16 U_CONVERTER (
        .fp32_in(acc_state),
        .fp16_out(acc_fp16)
    );

endmodule