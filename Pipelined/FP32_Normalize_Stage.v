module FP32_NORMALIZE_STAGE(
    input wire clk,
    input wire rst,
    input wire valid_in,

    input wire [28:0] result_sum_in,
    input wire result_sign_in,
    input wire signed [8:0] common_exponent_in,

    input wire fraction_sign_in,
    input wire acc_sign_in,
    input wire [2:0] product_class_in,
    input wire [2:0] acc_class_in,
    input wire [31:0] acc_value_in,

    output reg valid_out,

    output reg [28:0] normalized_fraction,
    output reg signed [8:0] normalized_exponent,
    output reg normalized_sign,

    output reg fraction_sign_out,
    output reg acc_sign_out,
    output reg [2:0] product_class_out,
    output reg [2:0] acc_class_out,
    output reg [31:0] acc_value_out
);

    reg [28:0] normalized_fraction_comb;
    reg signed [8:0] normalized_exponent_comb;

    reg [28:0] variable_fraction;
    reg signed [8:0] variable_exponent;

    // Normalization logic
    always @(*) begin
        variable_fraction = result_sum_in;
        variable_exponent = common_exponent_in;

        if (result_sum_in == 29'b0) begin
            variable_fraction = 29'b0;
            variable_exponent = 9'sd0;
        end
        else if (result_sum_in[27]) begin
            // Addition overflow: shift right by one
            variable_fraction = result_sum_in >> 1;

            // Preserve sticky information
            variable_fraction[0] =
                result_sum_in[1] | result_sum_in[0];

            variable_exponent =
                common_exponent_in + 9'sd1;
        end
        else begin
            // Leading-zero detection and left normalization
            if (variable_fraction[26:11] == 16'b0) begin
                variable_fraction = variable_fraction << 16;
                variable_exponent = variable_exponent - 9'sd16;
            end

            if (variable_fraction[26:19] == 8'b0) begin
                variable_fraction = variable_fraction << 8;
                variable_exponent = variable_exponent - 9'sd8;
            end

            if (variable_fraction[26:23] == 4'b0) begin
                variable_fraction = variable_fraction << 4;
                variable_exponent = variable_exponent - 9'sd4;
            end

            if (variable_fraction[26:25] == 2'b0) begin
                variable_fraction = variable_fraction << 2;
                variable_exponent = variable_exponent - 9'sd2;
            end

            if (variable_fraction[26] == 1'b0) begin
                variable_fraction = variable_fraction << 1;
                variable_exponent = variable_exponent - 9'sd1;
            end
        end

        normalized_fraction_comb = variable_fraction;
        normalized_exponent_comb = variable_exponent;
    end

    // Normalization-stage registers
    always @(posedge clk) begin
        if (rst) begin
            valid_out           <= 1'b0;
            normalized_fraction <= 29'b0;
            normalized_exponent <= 9'sd0;
            normalized_sign     <= 1'b0;

            fraction_sign_out   <= 1'b0;
            acc_sign_out        <= 1'b0;
            product_class_out   <= 3'b000;
            acc_class_out       <= 3'b000;
            acc_value_out       <= 32'b0;
        end
        else begin
            valid_out <= valid_in;

            if (valid_in) begin
                normalized_fraction <= normalized_fraction_comb;
                normalized_exponent <= normalized_exponent_comb;
                normalized_sign     <= result_sign_in;

                fraction_sign_out   <= fraction_sign_in;
                acc_sign_out        <= acc_sign_in;
                product_class_out   <= product_class_in;
                acc_class_out       <= acc_class_in;
                acc_value_out       <= acc_value_in;
            end
        end
    end

endmodule