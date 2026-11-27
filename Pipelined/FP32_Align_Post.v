module FP32_ALIGN_SHIFT_STAGE(
    input wire clk,
    input wire rst,
    input wire valid_in,

    input wire [27:0] fraction_extended_in,
    input wire [27:0] acc_extended_in,

    input wire shift_acc_in,
    input wire [8:0] shift_amount_in,
    input wire signed [8:0] common_exponent_in,

    input wire fraction_sign_in,
    input wire acc_sign_in,
    input wire [2:0] product_class_in,
    input wire [2:0] acc_class_in,
    input wire [31:0] acc_value_in,

    output reg valid_out,

    output reg [27:0] aligned_fraction,
    output reg [27:0] aligned_acc,
    output reg signed [8:0] common_exponent,

    output reg fraction_sign_out,
    output reg acc_sign_out,
    output reg [2:0] product_class_out,
    output reg [2:0] acc_class_out,
    output reg [31:0] acc_value_out
);

    reg [27:0] aligned_fraction_comb;
    reg [27:0] aligned_acc_comb;

    // Right shift with sticky-bit preservation
    function [27:0] shift_right_sticky;
        input [27:0] value;
        input [8:0] shift_amount;

        reg [27:0] shifted_value;
        reg sticky_value;

        begin
            shifted_value = value;
            sticky_value = 1'b0;

            if (shift_amount >= 9'd28) begin
                shifted_value = 28'b0;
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

    // Sticky-shift alignment logic
    always @(*) begin
        aligned_fraction_comb = fraction_extended_in;
        aligned_acc_comb      = acc_extended_in;

        if (shift_acc_in) begin
            aligned_acc_comb =
                shift_right_sticky(
                    acc_extended_in,
                    shift_amount_in
                );
        end
        else begin
            aligned_fraction_comb =
                shift_right_sticky(
                    fraction_extended_in,
                    shift_amount_in
                );
        end
    end

    // Alignment-shift registers
    always @(posedge clk) begin
        if (rst) begin
            valid_out        <= 1'b0;

            aligned_fraction <= 28'b0;
            aligned_acc      <= 28'b0;
            common_exponent  <= 9'sd0;

            fraction_sign_out <= 1'b0;
            acc_sign_out      <= 1'b0;
            product_class_out <= 3'b000;
            acc_class_out     <= 3'b000;
            acc_value_out     <= 32'b0;
        end
        else begin
            valid_out <= valid_in;

            if (valid_in) begin
                aligned_fraction <= aligned_fraction_comb;
                aligned_acc      <= aligned_acc_comb;
                common_exponent  <= common_exponent_in;

                fraction_sign_out <= fraction_sign_in;
                acc_sign_out      <= acc_sign_in;
                product_class_out <= product_class_in;
                acc_class_out     <= acc_class_in;
                acc_value_out     <= acc_value_in;
            end
        end
    end

endmodule