module FP32_ALIGN_PRE_STAGE(
    input wire clk,
    input wire rst,
    input wire valid_in,

    input wire signed [7:0] normalized_exponent,
    input wire [21:0] normalized_fraction,
    input wire fraction_sign,
    input wire [2:0] product_class,
    input wire [31:0] acc_in_fp32,

    output reg valid_out,

    output reg [27:0] fraction_extended_out,
    output reg [27:0] acc_extended_out,

    output reg shift_acc_out,
    output reg [8:0] shift_amount_out,
    output reg signed [8:0] common_exponent_out,

    output reg fraction_sign_out,
    output reg acc_sign_out,
    output reg [2:0] product_class_out,
    output reg [2:0] acc_class_out,
    output reg [31:0] acc_value_out
);

    localparam [2:0] ZERO      = 3'b000;
    localparam [2:0] SUBNORMAL = 3'b001;
    localparam [2:0] NORMAL    = 3'b010;
    localparam [2:0] INFINITY  = 3'b011;
    localparam [2:0] NaN       = 3'b100;

    wire [7:0] acc_exponent;
    wire [22:0] acc_fraction;
    wire [2:0] acc_class;

    wire acc_is_zero;
    wire acc_is_normal;
    wire acc_is_subnormal;

    wire acc_sign;
    wire [23:0] acc_significand;

    wire signed [8:0] product_exponent;
    wire signed [8:0] acc_actual_exponent;

    wire [27:0] fraction_extended;
    wire [27:0] acc_extended;

    wire product_exponent_ge_acc;
    wire [8:0] exponent_difference;

    function [2:0] classification_fp32;
        input [7:0] exponent;
        input [22:0] fraction;

        begin
            if (exponent == 8'b0) begin
                if (fraction == 23'b0)
                    classification_fp32 = ZERO;
                else
                    classification_fp32 = SUBNORMAL;
            end
            else if (exponent == 8'hFF) begin
                if (fraction == 23'b0)
                    classification_fp32 = INFINITY;
                else
                    classification_fp32 = NaN;
            end
            else begin
                classification_fp32 = NORMAL;
            end
        end
    endfunction

    assign acc_exponent = acc_in_fp32[30:23];
    assign acc_fraction = acc_in_fp32[22:0];

    assign acc_class =
        classification_fp32(acc_exponent, acc_fraction);

    assign acc_is_zero =
        (acc_class == ZERO);

    assign acc_is_normal =
        (acc_class == NORMAL);

    assign acc_is_subnormal =
        (acc_class == SUBNORMAL);

    assign acc_sign =
        acc_is_zero ? 1'b0 : acc_in_fp32[31];

    assign acc_significand =
        acc_is_normal ? {1'b1, acc_fraction} :
        acc_is_subnormal ? {1'b0, acc_fraction} :
        24'b0;

    assign product_exponent =
        {{1{normalized_exponent[7]}}, normalized_exponent};

    assign acc_actual_exponent =
        acc_is_normal ?
            ($signed({1'b0, acc_exponent}) - 9'sd127) :
        acc_is_subnormal ?
            -9'sd126 :
            product_exponent;

    assign fraction_extended =
        {1'b0, normalized_fraction, 2'b00, 3'b000};

    assign acc_extended =
        {1'b0, acc_significand, 3'b000};

    assign product_exponent_ge_acc =
        (product_exponent >= acc_actual_exponent);

    assign exponent_difference =
        product_exponent_ge_acc ?
        (product_exponent - acc_actual_exponent) :
        (acc_actual_exponent - product_exponent);

    // Alignment-control registers
    always @(posedge clk) begin
        if (rst) begin
            valid_out            <= 1'b0;

            fraction_extended_out <= 28'b0;
            acc_extended_out      <= 28'b0;

            shift_acc_out         <= 1'b0;
            shift_amount_out      <= 9'b0;
            common_exponent_out   <= 9'sd0;

            fraction_sign_out     <= 1'b0;
            acc_sign_out          <= 1'b0;
            product_class_out     <= ZERO;
            acc_class_out         <= ZERO;
            acc_value_out         <= 32'b0;
        end
        else begin
            valid_out <= valid_in;

            if (valid_in) begin
                fraction_extended_out <= fraction_extended;
                acc_extended_out      <= acc_extended;

                shift_acc_out         <= product_exponent_ge_acc;
                shift_amount_out      <= exponent_difference;
                common_exponent_out   <= product_exponent_ge_acc ?
                                         product_exponent :
                                         acc_actual_exponent;

                fraction_sign_out     <= fraction_sign;
                acc_sign_out          <= acc_sign;
                product_class_out     <= product_class;
                acc_class_out         <= acc_class;
                acc_value_out         <= acc_in_fp32;
            end
        end
    end

endmodule