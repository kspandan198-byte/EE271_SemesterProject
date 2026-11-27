module FP32_ADD_STAGE(
    input wire clk,
    input wire rst,

    input wire valid_in,

    input wire [27:0] aligned_fraction,
    input wire [27:0] aligned_acc,
    input wire signed [8:0] common_exponent_in,

    input wire fraction_sign_in,
    input wire acc_sign_in,

    input wire [2:0] product_class_in,
    input wire [2:0] acc_class_in,
    input wire [31:0] acc_value_in,

    output reg valid_out,

    output reg [28:0] result_sum,
    output reg result_sign,
    output reg signed [8:0] common_exponent_out,

    output reg fraction_sign_out,
    output reg acc_sign_out,

    output reg [2:0] product_class_out,
    output reg [2:0] acc_class_out,
    output reg [31:0] acc_value_out
);

    reg [28:0] result_sum_comb;
    reg result_sign_comb;

    // Combinational add/subtract logic
    always @(*) begin
        result_sum_comb  = 29'b0;
        result_sign_comb = 1'b0;

        if (fraction_sign_in == acc_sign_in) begin
            // Same signs: add magnitudes
            result_sum_comb =
                {1'b0, aligned_fraction} +
                {1'b0, aligned_acc};

            result_sign_comb = fraction_sign_in;
        end
        else if (aligned_fraction >= aligned_acc) begin
            // Product magnitude is larger
            result_sum_comb =
                {1'b0, aligned_fraction} -
                {1'b0, aligned_acc};

            result_sign_comb = fraction_sign_in;
        end
        else begin
            // Accumulator magnitude is larger
            result_sum_comb =
                {1'b0, aligned_acc} -
                {1'b0, aligned_fraction};

            result_sign_comb = acc_sign_in;
        end
    end

    // Add-stage registers
    always @(posedge clk) begin
        if (rst) begin
            valid_out          <= 1'b0;
            result_sum         <= 29'b0;
            result_sign        <= 1'b0;
            common_exponent_out <= 9'sd0;

            fraction_sign_out  <= 1'b0;
            acc_sign_out       <= 1'b0;
            product_class_out  <= 3'b000;
            acc_class_out      <= 3'b000;
            acc_value_out      <= 32'b0;
        end
        else begin
            valid_out <= valid_in;

            if (valid_in) begin
                result_sum          <= result_sum_comb;
                result_sign         <= result_sign_comb;
                common_exponent_out <= common_exponent_in;

                fraction_sign_out   <= fraction_sign_in;
                acc_sign_out        <= acc_sign_in;
                product_class_out   <= product_class_in;
                acc_class_out       <= acc_class_in;
                acc_value_out       <= acc_value_in;
            end
        end
    end

endmodule