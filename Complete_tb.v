`timescale 1ns/1ps
module CONFIGURABLE_MAC_SYSTEM_TB;

    parameter real CLK_PERIOD = 3.5;  // Extra pipeline: 3.5; base: 5.5 ns.
    parameter integer MAX_WAIT = 32;
    parameter integer EXPECT_FP_LATENCY = 0; // 0: measure; or set to 4 / 6.

    reg clk;
    reg rst;
    reg en;
    reg [1:0] mode;
    reg [15:0] a;
    reg [15:0] b;
    wire [31:0] result;
    wire valid_out;
    wire signed [3:0] int4_out;
wire signed [7:0] int8_out;
    

    localparam [1:0] MODE_INT4 = 2'b00;
    localparam [1:0] MODE_INT8 = 2'b01;
    localparam [1:0] MODE_FP8  = 2'b10;
    localparam [1:0] MODE_FP16 = 2'b11;

    integer test_count;
    integer pass_count;
    integer cycle_count;
    integer fp8_latency;
    integer fp16_latency;

    CONFIGURABLE_MAC DUT (
        .clk(clk), .rst(rst), .en(en), .mode(mode),
        .a(a), .b(b), .result(result), .valid_out(valid_out),.int4_out(int4_out),
.int8_out(int8_out)
    );

    initial begin
        clk = 1'b0;
        forever #(CLK_PERIOD / 2.0) clk = ~clk;
    end

    always @(posedge clk)
        cycle_count = cycle_count + 1;

    //To clear previous acc results/pending operations
    task reset_dut;
        begin
        @(negedge clk); //Change reset/enable on falling edge of clock.
            rst = 1'b1;
            en = 1'b0;
            mode = MODE_INT4;
            a = 16'b0;
            b = 16'b0;

        @(posedge clk);// waits for rising edge of clk to sample reset
        #1;
        rst = 1'b0; // Deassert reset
        end
    endtask

    //Checks rtl results with expected result
    task check_result;
        input [31:0] expected;
        input [8*80-1:0] test_name;

        begin 
            test_count = test_count +1;

            if(result === expected) begin
                pass_count = pass_count + 1;
                $display("PASS: %0s | result = %h expected = %h", test_name, expected, result);
            end
            else begin
                $display("FAIL: %0s | result = %h expected = %h", test_name, result, expected);
            end
        end
        endtask


    task run_test;
        input [1:0] test_mode;
        input [15:0] test_a;
        input [15:0] test_b;
        input [31:0] expected;
        input [8*80-1:0] test_name;

        integer wait_count;

        begin
            @(negedge clk); //Change parameter away from rising edge
                mode = test_mode;
                a = test_a;
                b = test_b;
                en = 1'b1;

            @(posedge clk); //Samples at rising edge
                #1;

            if((test_mode == MODE_INT4)|| (test_mode == MODE_INT8))begin
                if(valid_out !== 1'b1) begin
                $display(1, "Integer valid_out not asserted");
                $finish;
                end
                    check_result(expected, test_name);

            end
            if (test_mode == MODE_INT4)
                $display("INT4: wide=%0d truncated=%0d bits=%b",
                $signed(result), int4_out, int4_out);

            else if (test_mode == MODE_INT8)
                $display("INT8: wide=%0d truncated=%0d bits=%b",
                $signed(result), int8_out, int8_out);

            @(negedge clk);
                en = 1'b0;
                a = 16'b0;
                b = 16'b0;

                if((test_mode == MODE_FP8) || (test_mode == MODE_FP16))
                begin
                    wait_count = 0;

                    while (((valid_out !==1'b1)) && (wait_count <8)) begin // Pipeline should take 6 cycles so, it waits atleast 7 cycles for valid_out
                        @(posedge clk);
                        #1;
                        wait_count = wait_count +1;
                        
                    end

                    if(valid_out !== 1'b1)
                    begin
                        $display("TIMEOUT: %0s", test_name);
                        $finish;
                    end
                    
                    check_result(expected, test_name);

                    $display("Latency = %0d cycles", wait_count+1);
                end
        end
        endtask

    //Check that accumulator holds previous value when enable is low
    task check_en_result;
        input [1:0] test_mode;
        input [31:0] expected;
        input [8*80-1:0] test_name;

        integer i;

        begin
            for(i=0; i<4; i=i+1) begin
                @(negedge clk);
                mode = test_mode;
                en = 1'b0;

                a = 16'h1234 + i;
                b = 16'h5678 + i;

                @(posedge clk);
                #1;
                check_result(expected, test_name);

                if(valid_out !== 1'b0) begin
                    $display("FAIL: valid_out asserted when enable is low %s", test_name);
                    $finish;
                end
            end
        end

        endtask

//Check that previous accumulator value is stored even when mode is changed
task check_saved_acc;
    input [1:0] test_mode;
    input [31:0] expected;
    input [8*80-1:0] test_name;

    begin
        @(negedge clk);
        en = 1'b0;
        mode = test_mode;

        #1;

        check_result(expected, test_name);
    end
    endtask


    initial begin
        rst = 1'b0;
        en = 1'b0;
        mode = MODE_INT4;
        a = 16'b0;
        b = 16'b0;
        
        test_count = 0;
        pass_count = 0;

        reset_dut();

        check_saved_acc(MODE_INT4, 32'b0,"Reset clears INT4");
        check_saved_acc(MODE_INT8, 32'b0,"Reset clears INT8");
        check_saved_acc(MODE_FP8, 32'b0,"Reset clears FP8");
        check_saved_acc(MODE_FP16, 32'b0,"Reset clears FP16");
        
        // INT4 Test

        reset_dut();
        run_test(MODE_INT4,4'h3,4'h2,32'd6,"INT4: 3 x 2");
        run_test(MODE_INT4,4'h1,4'h2,32'd8,"INT4: add 1 x 2");
        run_test(MODE_INT4,4'hF,4'h2,32'd6,"INT4: add -1 x 2");
        run_test(MODE_INT4,4'h0,4'h7,32'd6,"INT4: zero product preserves sum");
        check_en_result(MODE_INT4,32'd6,"INT4");

        reset_dut();
        run_test(MODE_INT4,4'h8,4'h8,32'd64,"INT4: -8 x -8");
        run_test(MODE_INT4,4'h7,4'h7,32'd113,"INT4: add 7 x 7");
        run_test(MODE_INT4,4'h8,4'h7,32'd57,"INT4: add -8 x 7");
        check_en_result(MODE_INT4,32'd57,"INT4");
        
        reset_dut();
        run_test(MODE_INT4,16'hFFF8,16'hABC7,-32'sd56,"INT4: upper input bits ignored");
        //INT8 Test
        reset_dut();
        run_test(MODE_INT8,8'h0A,8'h03,32'd30,"INT8: 10 x 3");
        run_test(MODE_INT8,8'h02,8'h04,32'd38,"INT8: add 2 x 4");
        run_test(MODE_INT8,8'hFA,8'h04,32'd14,"INT8: add -6 x 4");
        run_test(MODE_INT8,8'h00,8'h7F,32'd14,"INT8: zero product preserves sum");
        check_en_result(MODE_INT8,32'd14,"INT8");

        reset_dut();
        run_test(MODE_INT8,8'h80,8'h80,32'd16384,"INT8: -128 x -128");
        run_test(MODE_INT8,8'h7F,8'h7F,32'd32513,"INT8: add 127 x 127");
        run_test(MODE_INT8,8'h80,8'h7F,32'd16257,"INT8: add -128 x 127");
        check_en_result(MODE_INT8,32'd16257,"INT8");
        
        reset_dut();
        run_test(MODE_INT8,16'hAAFA,16'hBB04,-32'sd24,"INT8: upper input bits ignored");


        $display("Passed %0d of %0d tests", pass_count, test_count);
        $finish;
    end
    endmodule


        