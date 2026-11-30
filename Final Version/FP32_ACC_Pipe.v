module FP32_ACC_Pipeline(
    input wire clk,
    input wire rst,
    input wire en,

    input wire signed [7:0] normalized_exponent,
    input wire [21:0] normalized_fraction,
    input wire fraction_sign,
    input wire [2:0] product_class,

    input wire [31:0] acc_in_fp32,

    output reg [31:0] acc_out_fp32,
    output reg valid_out
);
localparam [2:0] ZERO      = 3'b000;
localparam [2:0] SUBNORMAL = 3'b001;
localparam [2:0] NORMAL    = 3'b010;
localparam [2:0] INFINITY  = 3'b011;
localparam [2:0] NaN       = 3'b100;
//Stage 1: Register Multiplier Output
//Captures previous accumulator value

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

    //Stage 2 Alignment

        //Stage 2: Alignment control

    reg valid_stage2;
    reg [27:0] fraction_extended_stage2;
    reg [27:0] acc_extended_stage2;

    reg shift_acc_stage2;
    reg [8:0] shift_amount_stage2;
    reg signed [8:0] common_exponent_stage2;

    reg fraction_sign_stage2;
    reg acc_sign_stage2;
    reg [2:0] product_class_stage2;
    reg [2:0] acc_class_stage2;
    reg [31:0] acc_value_stage2;

    //Unpack accumulator captured in Stage 1
    wire [7:0] acc_exponent;
    wire [22:0] acc_fraction;

    wire acc_exponent_zero;
    wire acc_exponent_special;
    wire acc_fraction_zero;

    wire acc_is_zero;
    wire acc_is_normal;
    wire alignment_needed;

    wire [2:0] acc_class;
    wire acc_sign;
    wire [23:0] acc_significand;

    assign acc_exponent = accumulator_stage1[30:23];
    assign acc_fraction = accumulator_stage1[22:0];

    assign acc_exponent_zero = ~(|acc_exponent);
    assign acc_exponent_special = &acc_exponent;
    assign acc_fraction_zero = ~(|acc_fraction);

    assign acc_is_zero =
        acc_exponent_zero && acc_fraction_zero;

    assign acc_is_normal =
        !acc_exponent_zero && !acc_exponent_special;

    //Zero, infinity, and NaN do not require exponent alignment
    assign alignment_needed =
        !acc_is_zero && !acc_exponent_special;

    //Classify accumulator directly
    assign acc_class =
        acc_exponent_special ?
            (acc_fraction_zero ? INFINITY : NaN) :
        acc_exponent_zero ?
            (acc_fraction_zero ? ZERO : SUBNORMAL) :
        NORMAL;

    assign acc_sign =
        acc_is_zero ? 1'b0 : accumulator_stage1[31];

    //Normal numbers include the hidden leading one
    //Infinity and NaN use zero significands for arithmetic
    assign acc_significand = {
        acc_is_normal,
        acc_fraction & {23{!acc_exponent_special}}
    };

    //Add three 9-bit operands
    //Compress three operands into two, then calculate carries in parallel
    function [8:0] add3_exponent;
        input [8:0] operand_a;
        input [8:0] operand_b;
        input [8:0] operand_c;

        reg [8:0] sum_bits;
        reg [8:0] carry_bits;

        reg [8:0] propagate_0;
        reg [8:0] generate_0;
        reg [8:0] propagate_1;
        reg [8:0] generate_1;
        reg [8:0] propagate_2;
        reg [8:0] generate_2;
        reg [8:0] generate_4;

        begin
            sum_bits = operand_a ^ operand_b ^ operand_c;

            carry_bits =
                ((operand_a & operand_b) |
                 (operand_a & operand_c) |
                 (operand_b & operand_c)) << 1;

            propagate_0 = sum_bits ^ carry_bits;
            generate_0 = sum_bits & carry_bits;

            generate_1 = generate_0 |
                (propagate_0 & {generate_0[7:0],1'b0});

            propagate_1 = propagate_0 &
                {propagate_0[7:0],1'b1};

            generate_2 = generate_1 |
                (propagate_1 & {generate_1[6:0],2'b0});

            propagate_2 = propagate_1 &
                {propagate_1[6:0],2'b11};

            generate_4 = generate_2 |
                (propagate_2 & {generate_2[4:0],4'b0});

            add3_exponent =
                propagate_0 ^ {generate_4[7:0],1'b0};
        end
    endfunction

    wire signed [8:0] product_exponent;

    wire [7:0] effective_acc_exponent;
    wire [8:0] biased_acc_exponent;
    wire signed [8:0] acc_actual_exponent;

    wire [8:0] product_minus_acc;
    wire [8:0] acc_minus_product;

    wire product_exponent_ge_acc;
    wire [8:0] exponent_difference;
    wire signed [8:0] common_exponent_comb;

    wire [27:0] fraction_extended;
    wire [27:0] acc_extended;

    //Sign-extend the registered product exponent
    assign product_exponent =
        {multiplier_exponent_stage1[7],multiplier_exponent_stage1};

    //Subnormal accumulator uses effective biased exponent 1
    assign effective_acc_exponent =
        acc_exponent_zero ? 8'd1 : acc_exponent;

    assign biased_acc_exponent =
        {1'b0,effective_acc_exponent};

    //Calculate independently from the exponent differences
    assign acc_actual_exponent =
        $signed(biased_acc_exponent) - 9'sd127;

    //Product exponent minus accumulator exponent
    //P - (E - 127) = P + ~E + 128
    assign product_minus_acc = add3_exponent(
        product_exponent,
        ~biased_acc_exponent,
        9'd128
    );

    //Accumulator exponent minus product exponent
    //(E - 127) - P = E + ~P - 126
    //-126 is represented as 386 in 9-bit arithmetic
    assign acc_minus_product = add3_exponent(
        biased_acc_exponent,
        ~product_exponent,
        9'd386
    );

    //The difference sign identifies the larger exponent
    assign product_exponent_ge_acc =
        !alignment_needed || !product_minus_acc[8];

    //Select the positive difference as the shift amount
    assign exponent_difference =
        !alignment_needed ? 9'd0 :
        product_minus_acc[8] ? acc_minus_product :
                              product_minus_acc;

    //Use the larger exponent for the aligned operands
    assign common_exponent_comb =
        product_exponent_ge_acc ?
            product_exponent : acc_actual_exponent;

    //Extend fractions for alignment and rounding
    assign fraction_extended =
        {1'b0,multiplier_fraction_stage1,2'b00,3'b000};

    assign acc_extended =
        {1'b0,acc_significand,3'b000};

    //Register alignment data and controls for Stage 3
    always @(posedge clk) begin
        if (rst) begin
            valid_stage2             <= 1'b0;
            fraction_extended_stage2 <= 28'b0;
            acc_extended_stage2      <= 28'b0;

            shift_acc_stage2       <= 1'b0;
            shift_amount_stage2    <= 9'b0;
            common_exponent_stage2 <= 9'sd0;

            fraction_sign_stage2 <= 1'b0;
            acc_sign_stage2      <= 1'b0;
            product_class_stage2 <= ZERO;
            acc_class_stage2     <= ZERO;
            acc_value_stage2     <= 32'b0;
        end
        else begin
            valid_stage2 <= valid_stage1;

            if (valid_stage1) begin
                fraction_extended_stage2 <= fraction_extended;
                acc_extended_stage2      <= acc_extended;

                shift_acc_stage2       <= product_exponent_ge_acc;
                shift_amount_stage2    <= exponent_difference;
                common_exponent_stage2 <= common_exponent_comb;

                fraction_sign_stage2 <= multiplier_sign_stage1;
                acc_sign_stage2      <= acc_sign;
                product_class_stage2 <= multiplier_class_stage1;
                acc_class_stage2     <= acc_class;
                acc_value_stage2     <= accumulator_stage1;
            end
        end
    end

    //Stage 3

    reg valid_stage3;

    reg [27:0] aligned_fraction_stage3;
    reg [27:0] aligned_acc_stage3;
    reg signed [8:0] common_exponent_stage3;

    reg fraction_sign_stage3;
    reg acc_sign_stage3;
    reg [2:0] product_class_stage3;
    reg [2:0] acc_class_stage3;
    reg [31:0] acc_value_stage3;

    reg [27:0] aligned_fraction_comb;
    reg [27:0] aligned_acc_comb;

    wire shift_all;
    reg [27:0] discarded_mask;
    wire [27:0] fraction_shifted;
    wire [27:0] acc_shifted;
    wire fraction_sticky;
    wire acc_sticky;

    assign shift_all = (|shift_amount_stage2[8:5])||(&shift_amount_stage2[4:2]);
    integer i;
    assign fraction_shifted = fraction_extended_stage2 >> shift_amount_stage2[4:0];

    assign acc_shifted = acc_extended_stage2 >> shift_amount_stage2[4:0];

    assign fraction_sticky = |(fraction_extended_stage2 & discarded_mask);

    assign acc_sticky = |(acc_extended_stage2 & discarded_mask);

    // Sticky-shift alignment logic
    always @(*) begin
        for(i = 0; i <28; i = i+1) begin
            discarded_mask[i] = shift_all||(shift_amount_stage2[4:0]>i[4:0]);
        end
        aligned_fraction_comb = fraction_extended_stage2;
        aligned_acc_comb      = acc_extended_stage2;

        if (shift_acc_stage2) begin
            aligned_acc_comb = {shift_all ? 27'b0: acc_shifted[27:1],
                                ((!shift_all)&&acc_shifted[0])|acc_sticky};
                
        end
        else begin
            aligned_fraction_comb ={shift_all ? 27'b0: fraction_shifted[27:1],
                                ((!shift_all) && fraction_shifted[0])|fraction_sticky};
                
        end
    end

    // Alignment-shift registers
    always @(posedge clk) begin
        if (rst) begin
            valid_stage3            <= 1'b0;
            aligned_fraction_stage3 <= 28'b0;
            aligned_acc_stage3      <= 28'b0;
            common_exponent_stage3  <= 9'sd0;
            fraction_sign_stage3    <= 1'b0;
            acc_sign_stage3         <= 1'b0;
            product_class_stage3    <= ZERO;
            acc_class_stage3        <= ZERO;
            acc_value_stage3        <= 32'b0;
        end
        else begin
            valid_stage3 <= valid_stage2;

            if (valid_stage2) begin
                aligned_fraction_stage3 <= aligned_fraction_comb;
                aligned_acc_stage3      <= aligned_acc_comb;
                common_exponent_stage3  <= common_exponent_stage2;
                fraction_sign_stage3    <= fraction_sign_stage2;
                acc_sign_stage3         <= acc_sign_stage2;
                product_class_stage3    <= product_class_stage2;
                acc_class_stage3        <= acc_class_stage2;
                acc_value_stage3        <= acc_value_stage2;
            end
        end
    end

    //Stage 4
    reg valid_stage4;

    reg [28:0] result_sum_stage4;
    reg result_sign_stage4;
    reg signed [8:0] common_exponent_stage4;

    reg fraction_sign_stage4;
    reg acc_sign_stage4;
    reg [2:0] product_class_stage4;
    reg [2:0] acc_class_stage4;
    reg [31:0] acc_value_stage4;

    reg [28:0] result_sum_comb;
    reg result_sign_comb;

    function [28:0] adder;
        input [27:0] operand_a;
        input [27:0] operand_b;
        input carry_in;

        reg [27:0] propagate_0;
        reg [27:0] generate_0;
        reg [27:0] propagate_1;
        reg [27:0] generate_1;
        reg [27:0] propagate_2;
        reg [27:0] generate_2;
        reg [27:0] propagate_4;
        reg [27:0] generate_4;
        reg [27:0] propagate_8;
        reg [27:0] generate_8;
        reg [27:0] propagate_16;
        reg [27:0] generate_16;
        reg [28:0] carry;

        begin
            
            propagate_0 = operand_a ^ operand_b;
            generate_0 = operand_a & operand_b;

            generate_1 = generate_0 | (propagate_0 & {generate_0[26:0],1'b0});
            propagate_1 = propagate_0 & {propagate_0[26:0],1'b1};

            generate_2 = generate_1 | (propagate_1 & {generate_1[25:0],2'b0});
            propagate_2 = propagate_1 & {propagate_1[25:0],2'b11};

            generate_4 = generate_2 | (propagate_2 & {generate_2[23:0],4'b0});
            propagate_4 = propagate_2 & {propagate_2[23:0],4'hF};

            generate_8 = generate_4 | (propagate_4 & {generate_4[19:0],8'b0});
            propagate_8 = propagate_4 & {propagate_4[19:0],8'hFF};

            generate_16 = generate_8 | (propagate_8 & {generate_8[11:0],16'b0});
            propagate_16 = propagate_8 & {propagate_8[11:0],16'hFFFF};

            carry[0] = carry_in;
            carry[28:1] = generate_16 | (propagate_16 & {28{carry_in}});

            adder = {carry[28],propagate_0 ^ carry[27:0]};
        end
    endfunction

    // Combinational add/subtract logic
    wire [28:0] magnitude_sum;
    wire [28:0] fraction_minus_acc;
    wire [28:0] acc_minus_fraction;

    //Calculate addition and both subtractions in parallel
    assign magnitude_sum =
        adder(aligned_fraction_stage3,aligned_acc_stage3,1'b0);

    //A - B = A + ~B + 1
    assign fraction_minus_acc =
        adder(aligned_fraction_stage3,~aligned_acc_stage3,1'b1);

    assign acc_minus_fraction =
        adder(aligned_acc_stage3,~aligned_fraction_stage3,1'b1);

    always @(*) begin
        if (fraction_sign_stage3 == acc_sign_stage3) begin
            //Same signs: add magnitudes
            result_sum_comb = magnitude_sum;
            result_sign_comb = fraction_sign_stage3;
        end
        else if (fraction_minus_acc[28]) begin
            //No borrow: product magnitude is larger or equal
            result_sum_comb = {1'b0,fraction_minus_acc[27:0]};
            result_sign_comb = fraction_sign_stage3;
        end
        else begin
            //Accumulator magnitude is larger
            result_sum_comb = {1'b0,acc_minus_fraction[27:0]};
            result_sign_comb = acc_sign_stage3;
        end
    end

    // Add-stage registers
    always @(posedge clk) begin
        if (rst) begin
            valid_stage4           <= 1'b0;
            result_sum_stage4      <= 29'b0;
            result_sign_stage4     <= 1'b0;
            common_exponent_stage4 <= 9'sd0;

            fraction_sign_stage4   <= 1'b0;
            acc_sign_stage4        <= 1'b0;
            product_class_stage4   <= ZERO;
            acc_class_stage4       <= ZERO;
            acc_value_stage4       <= 32'b0;
        end
        else begin
            valid_stage4 <= valid_stage3;

            if (valid_stage3) begin
                result_sum_stage4      <= result_sum_comb;
                result_sign_stage4     <= result_sign_comb;
                common_exponent_stage4 <= common_exponent_stage3;

                fraction_sign_stage4 <= fraction_sign_stage3;
                acc_sign_stage4      <= acc_sign_stage3;
                product_class_stage4 <= product_class_stage3;
                acc_class_stage4     <= acc_class_stage3;
                acc_value_stage4     <= acc_value_stage3;
            end
        end
    end
    
    //Stage 5
    reg valid_stage5;

    reg [28:0] normalized_fraction_stage5;
    reg signed [8:0] normalized_exponent_stage5;
    reg normalized_sign_stage5;

    reg fraction_sign_stage5;
    reg acc_sign_stage5;

    reg [2:0] product_class_stage5;
    reg [2:0] acc_class_stage5;
    reg [31:0] acc_value_stage5;

    reg [28:0] normalized_fraction_comb;
    reg signed [8:0] normalized_exponent_comb;

    reg [28:0] variable_fraction;
     reg [4:0] left_shift_count;

    wire signed [8:0] left_exponent;
    wire signed [8:0] right_exponent;

    //Subtract the total shift count once
    assign left_exponent =
        common_exponent_stage4 - $signed({4'b0000,left_shift_count});

    assign right_exponent =
        common_exponent_stage4 + 9'sd1;

    // Normalization logic
    always @(*) begin
        variable_fraction = result_sum_stage4;
        left_shift_count = 5'b0;

        //Shift until the leading bit reaches bit 26
        if (variable_fraction[26:11] == 16'b0) begin
            variable_fraction = variable_fraction << 16;
            left_shift_count[4] = 1'b1;
        end

        if (variable_fraction[26:19] == 8'b0) begin
            variable_fraction = variable_fraction << 8;
            left_shift_count[3] = 1'b1;
        end

        if (variable_fraction[26:23] == 4'b0) begin
            variable_fraction = variable_fraction << 4;
            left_shift_count[2] = 1'b1;
        end

        if (variable_fraction[26:25] == 2'b0) begin
            variable_fraction = variable_fraction << 2;
            left_shift_count[1] = 1'b1;
        end

        if (variable_fraction[26] == 1'b0) begin
            variable_fraction = variable_fraction << 1;
            left_shift_count[0] = 1'b1;
        end

        normalized_fraction_comb = variable_fraction;
        normalized_exponent_comb = left_exponent;

        if (result_sum_stage4 == 29'b0) begin
            //Zero result
            normalized_fraction_comb = 29'b0;
            normalized_exponent_comb = 9'sd0;
        end
        else if (result_sum_stage4[27]) begin
            //Addition overflow: shift right and preserve sticky bit
            normalized_fraction_comb = result_sum_stage4 >> 1;

            normalized_fraction_comb[0] =
                result_sum_stage4[1] | result_sum_stage4[0];

            normalized_exponent_comb = right_exponent;
        end
    end

    // Normalization-stage registers
    always @(posedge clk) begin
        if (rst) begin
            valid_stage5               <= 1'b0;
            normalized_fraction_stage5 <= 29'b0;
            normalized_exponent_stage5 <= 9'sd0;
            normalized_sign_stage5     <= 1'b0;

            fraction_sign_stage5 <= 1'b0;
            acc_sign_stage5      <= 1'b0;
            product_class_stage5 <= ZERO;
            acc_class_stage5     <= ZERO;
            acc_value_stage5     <= 32'b0;
        end
        else begin
            valid_stage5 <= valid_stage4;

            if (valid_stage4) begin
                normalized_fraction_stage5 <= normalized_fraction_comb;
                normalized_exponent_stage5 <= normalized_exponent_comb;
                normalized_sign_stage5     <= result_sign_stage4;

                fraction_sign_stage5 <= fraction_sign_stage4;
                acc_sign_stage5      <= acc_sign_stage4;
                product_class_stage5 <= product_class_stage4;
                acc_class_stage5     <= acc_class_stage4;
                acc_value_stage5     <= acc_value_stage4;
            end
        end
    end

    //Stage 6

    reg [31:0] packed_result_comb;

    wire acc_is_zero_stage6;
    wire acc_is_inf_stage6;
    wire acc_is_nan_stage6;

    assign acc_is_zero_stage6 = (acc_class_stage5 == ZERO);
    assign acc_is_inf_stage6  = (acc_class_stage5 == INFINITY);
    assign acc_is_nan_stage6  = (acc_class_stage5 == NaN);

        function [28:0] shift_right_sticky;
        input [28:0] value;
        input [8:0] shift_amount;

        reg [28:0] shifted_value;
        reg [28:0] discarded_mask;

        begin
            shifted_value = value >> shift_amount[4:0];
            discarded_mask = ~(29'h1FFFFFFF << shift_amount[4:0]);

            if (shift_amount >= 9'd29) begin
                shift_right_sticky = {28'b0,(|value)};
            end
            else begin
                shifted_value[0] =
                    shifted_value[0] | (|(value & discarded_mask));

                shift_right_sticky = shifted_value;
            end
        end
    endfunction

        //Increment fraction using parallel carry calculation
    function [23:0] increment23;
        input [22:0] value;

        reg [22:0] prefix_1;
        reg [22:0] prefix_2;
        reg [22:0] prefix_4;
        reg [22:0] prefix_8;
        reg [22:0] prefix_16;

        begin
            prefix_1 = value & {value[21:0],1'b1};
            prefix_2 = prefix_1 & {prefix_1[20:0],2'b11};
            prefix_4 = prefix_2 & {prefix_2[18:0],4'hF};
            prefix_8 = prefix_4 & {prefix_4[14:0],8'hFF};
            prefix_16 = prefix_8 & {prefix_8[6:0],16'hFFFF};

            increment23 = {
                prefix_16[22],
                value ^ {prefix_16[21:0],1'b1}
            };
        end
    endfunction
    function [31:0] pack_fp32;
        input result_sign;
        input signed [8:0] unbiased_exponent;
        input [28:0] fraction_value;

        reg normal_round_up;
        reg normal_carry;
        reg [23:0] normal_incremented;
        reg [22:0] normal_fraction;
        reg [7:0] normal_biased_exponent;
        reg [7:0] carry_biased_exponent;
        reg [31:0] normal_result;

        reg [8:0] subnormal_shift;
        reg [28:0] subnormal_fraction;
        reg subnormal_round_up;
        reg [23:0] subnormal_incremented;
        reg [23:0] subnormal_significand;
        reg [31:0] subnormal_result;

        begin
            //Calculate incremented fraction before the rounding decision
            normal_incremented = increment23(fraction_value[25:3]);

            normal_biased_exponent =
                unbiased_exponent[7:0] + 8'd127;

            carry_biased_exponent =
                unbiased_exponent[7:0] + 8'd128;

            //Round to nearest, ties to even
            normal_round_up =
                fraction_value[2] &&
                (fraction_value[1] ||
                 fraction_value[0] ||
                 fraction_value[3]);

            normal_carry =
                normal_round_up && normal_incremented[23];

            normal_fraction = normal_round_up ?
                normal_incremented[22:0] : fraction_value[25:3];

            //Check exponent overflow, including rounding carry
            if ((unbiased_exponent > 9'sd127) ||
                ((unbiased_exponent == 9'sd127) && normal_carry)) begin

                normal_result = {result_sign,8'hFF,23'b0};
            end
            else begin
                normal_result = {
                    result_sign,
                    normal_carry ?
                        carry_biased_exponent : normal_biased_exponent,
                    normal_fraction
                };
            end

            //Shift subnormal fraction and preserve sticky bit
            subnormal_shift = -9'sd126 - unbiased_exponent;

            subnormal_fraction =
                shift_right_sticky(fraction_value,subnormal_shift);

            //Calculate incremented subnormal before rounding decision
            subnormal_incremented =
                increment23(subnormal_fraction[25:3]);

            subnormal_round_up =
                subnormal_fraction[2] &&
                (subnormal_fraction[1] ||
                 subnormal_fraction[0] ||
                 subnormal_fraction[3]);

            subnormal_significand = subnormal_round_up ?
                subnormal_incremented :
                {1'b0,subnormal_fraction[25:3]};

            //Rounded subnormal may become the smallest normal
            if (subnormal_significand[23]) begin
                subnormal_result = {result_sign,8'h01,23'b0};
            end
            else begin
                subnormal_result = {
                    result_sign,8'h00,subnormal_significand[22:0]
                };
            end

            //Select zero, subnormal, or normal result
            if (fraction_value == 29'b0)
                pack_fp32 = 32'b0;
            else if (unbiased_exponent < -9'sd126)
                pack_fp32 = subnormal_result;
            else
                pack_fp32 = normal_result;
        end
    endfunction


    always @(*) begin
        packed_result_comb = 32'b0;

        // NaN propagation
        if (acc_is_nan_stage6 || (product_class_stage5 == NaN)) begin
            packed_result_comb = 32'h7FC00000;
        end

        // Existing accumulator is infinity
        else if (acc_is_inf_stage6) begin
            // Infinity plus opposite-signed infinity
            if ((product_class_stage5 == INFINITY) &&
                (acc_sign_stage5 != fraction_sign_stage5)) begin

                packed_result_comb = 32'h7FC00000;
            end
            else begin
                packed_result_comb = {
                    acc_sign_stage5,
                    8'hFF,
                    23'b0
                };
            end
        end

        // Product is infinity
        else if (product_class_stage5 == INFINITY) begin
            packed_result_comb = {
                fraction_sign_stage5,
                8'hFF,
                23'b0
            };
        end

        // Product is zero
        else if (product_class_stage5 == ZERO) begin
            if (acc_is_zero_stage6)
                packed_result_comb = 32'b0;
            else
                packed_result_comb = acc_value_stage5;
        end

        // Normal or subnormal finite result
        else begin
            packed_result_comb =
                pack_fp32(
                    normalized_sign_stage5,
                    normalized_exponent_stage5,
                    normalized_fraction_stage5
                );
        end
    end

 
    always @(posedge clk) begin
        if (rst) begin
            valid_out    <= 1'b0;
            acc_out_fp32 <= 32'b0;
        end
        else begin
            valid_out <= valid_stage5;

            if (valid_stage5)
                acc_out_fp32 <= packed_result_comb;
        end
    end

endmodule
