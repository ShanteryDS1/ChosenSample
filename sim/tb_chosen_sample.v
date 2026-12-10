//==============================================================================
// Testbench : tb_chosen_sample
// Desc      : Self-checking testbench for ChosenSample (K01 board top-level)
//             Includes behavioral models for U5 (AD7914BRUZ) and U2 (FX2LP).
//==============================================================================
`timescale 1ns/1ps

module tb_chosen_sample;
    // Fast simulation parameters
    localparam integer SIM_DEBOUNCE_MAX  = 8;
    localparam integer SIM_ADC_HALF_DIV  = 2;
    localparam integer SIM_PWM_PRESCALE  = 2;
    localparam integer SIM_HB_HALF       = 200;
    localparam integer SIM_CHASER_PERIOD = 80;

    // Asynchronous clocks: 12 MHz USB_CLKO (83.33 ns) and 30 MHz USB_IFCLK (33.33 ns)
    reg usb_clko  = 1'b0;
    reg usb_ifclk = 1'b0;
    always #41.667 usb_clko  = ~usb_clko;
    always #16.667 usb_ifclk = ~usb_ifclk;

    // DUT signals
    reg        usb_reset2_n;
    reg        sw2_n;
    reg  [3:0] dip_sw_n;
    wire       adc_sclk;
    wire       adc_din;
    reg        adc_dout;
    wire       adc_cs_n;
    wire [3:0] ch_out;
    wire [15:0] lpt_out;

    reg        usb_ctl0;
    wire       usb_rdy0;
    wire       usb_rdy1;
    wire       usb_pa2;
    wire       usb_pa4;
    wire       usb_pa5;
    wire       usb_pa6;
    wire       usb_pa7;
    wire [7:0] usb_pb;
    wire [7:0] usb_pd;

    // Instantiate DUT
    chosen_sample_top #(
        .DEBOUNCE_MAX      (SIM_DEBOUNCE_MAX),
        .ADC_SCLK_HALF_DIV (SIM_ADC_HALF_DIV),
        .PWM_PRESCALE      (SIM_PWM_PRESCALE),
        .HB_HALF_PERIOD    (SIM_HB_HALF),
        .CHASER_PERIOD     (SIM_CHASER_PERIOD)
    ) uut (
        .usb_clko     (usb_clko),
        .usb_ifclk    (usb_ifclk),
        .usb_reset2_n (usb_reset2_n),
        .sw2_n        (sw2_n),
        .dip_sw_n     (dip_sw_n),
        .adc_sclk     (adc_sclk),
        .adc_din      (adc_din),
        .adc_dout     (adc_dout),
        .adc_cs_n     (adc_cs_n),
        .ch_out       (ch_out),
        .lpt_out      (lpt_out),
        .usb_ctl0     (usb_ctl0),
        .usb_rdy0     (usb_rdy0),
        .usb_rdy1     (usb_rdy1),
        .usb_pa2      (usb_pa2),
        .usb_pa4      (usb_pa4),
        .usb_pa5      (usb_pa5),
        .usb_pa6      (usb_pa6),
        .usb_pa7      (usb_pa7),
        .usb_pb       (usb_pb),
        .usb_pd       (usb_pd)
    );

    //==========================================================================
    // Behavioral Model: AD7914BRUZ (10-bit 4-ch SPI SAR ADC)
    //==========================================================================
    reg [9:0]  adc_analog_ch [0:3];
    reg [1:0]  adc_cur_ch;
    reg [1:0]  adc_next_ch;
    reg [15:0] adc_out_frame;
    reg [11:0] adc_ctrl_rx;
    integer    adc_bit_idx;
    integer    adc_frame_cnt;
    integer    adc_ctrl_errors;

    initial begin
        adc_analog_ch[0] = 10'd200;  // < 512, < 256, > 128
        adc_analog_ch[1] = 10'd600;  // >= 512, < 768
        adc_analog_ch[2] = 10'd800;  // >= 768
        adc_analog_ch[3] = 10'd400;  // >= 256, < 512
        adc_cur_ch       = 2'd0;
        adc_next_ch      = 2'd0;
        adc_dout         = 1'bz;
        adc_bit_idx      = 0;
        adc_frame_cnt    = 0;
        adc_ctrl_errors  = 0;
    end

    // CS# falling edge initiates conversion & drives DB15 on DOUT
    always @(negedge adc_cs_n) begin
        adc_cur_ch    = adc_next_ch;
        adc_out_frame = {2'b00, adc_cur_ch, adc_analog_ch[adc_cur_ch], 2'b00};
        adc_bit_idx   = 0;
        adc_ctrl_rx   = 12'd0;
        #15;
        adc_dout      = adc_out_frame[15];
    end

    // SCLK falling edge latches DIN (bits 0..11) and shifts out next DOUT bit
    always @(negedge adc_sclk) begin
        if (!adc_cs_n) begin
            if (adc_bit_idx < 12) begin
                adc_ctrl_rx = {adc_ctrl_rx[10:0], adc_din};
            end
            adc_bit_idx = adc_bit_idx + 1;
            #15;
            if (adc_bit_idx < 16) begin
                adc_dout = adc_out_frame[15 - adc_bit_idx];
            end else begin
                adc_dout = 1'bz;
            end
        end
    end

    // CS# rising edge finalizes control register update
    always @(posedge adc_cs_n) begin
        #10;
        adc_dout = 1'bz;
        if (adc_bit_idx == 16) begin
            adc_frame_cnt = adc_frame_cnt + 1;
            // Frame 1 is dummy 16'hFFFF; subsequent frames program control register
            if (adc_frame_cnt >= 2 && adc_ctrl_rx[11] == 1'b1) begin
                adc_next_ch = adc_ctrl_rx[7:6];
                // Verify PM=11 (Normal), RANGE=1 (0..REFIN), CODING=1 (Straight Binary)
                if (adc_ctrl_rx[5:4] !== 2'b11 || adc_ctrl_rx[1:0] !== 2'b11) begin
                    $display("ERROR: AD7914 ctrl word unexpected: 0x%03h", adc_ctrl_rx);
                    adc_ctrl_errors = adc_ctrl_errors + 1;
                end
            end
        end
    end

    //==========================================================================
    // Behavioral Monitor: CY7C68013A FX2LP 16-bit Slave FIFO RX Capture
    //==========================================================================
    reg [15:0] fx2_rx_words [0:15];
    integer    fx2_rx_cnt;
    integer    fx2_pktend_cnt;
    integer    fx2_proto_errors;

    initial begin
        fx2_rx_cnt       = 0;
        fx2_pktend_cnt   = 0;
        fx2_proto_errors = 0;
    end

    always @(posedge usb_ifclk) begin
        if (usb_reset2_n) begin
            if (usb_rdy1 === 1'b0) begin
                if (usb_pa7 !== 1'b0 || {usb_pa5, usb_pa4} !== 2'b10 || usb_rdy0 !== 1'b1 || usb_pa2 !== 1'b1) begin
                    $display("ERROR: FX2LP Slave FIFO control mismatch during SLWR#!");
                    fx2_proto_errors = fx2_proto_errors + 1;
                end
                if (fx2_rx_cnt < 16) begin
                    fx2_rx_words[fx2_rx_cnt] = {usb_pd, usb_pb};
                end
                fx2_rx_cnt = fx2_rx_cnt + 1;
            end
            if (usb_pa6 === 1'b0) begin
                fx2_pktend_cnt = fx2_pktend_cnt + 1;
            end
        end
    end

    //==========================================================================
    // Helper Tasks
    //==========================================================================
    integer err_cnt;

    task wait_clks;
        input integer n;
        integer k;
        begin
            for (k = 0; k < n; k = k + 1) @(posedge usb_clko);
        end
    endtask

    task set_dip;
        input [3:0] active_high_val;
        begin
            dip_sw_n = ~active_high_val;
            // Wait > 3 debounce periods for clean stabilization
            wait_clks(SIM_DEBOUNCE_MAX * 4);
        end
    endtask

    task press_sw2;
        begin
            sw2_n = 1'b0;
            wait_clks(SIM_DEBOUNCE_MAX * 3);
            sw2_n = 1'b1;
            wait_clks(SIM_DEBOUNCE_MAX * 3);
        end
    endtask

    task check_eq;
        input [15:0] actual;
        input [15:0] expected;
        input [255:0] label;
        begin
            if (actual !== expected) begin
                $display("FAIL [%0s]: actual=0x%04h (%0d), expected=0x%04h (%0d) at t=%0t",
                         label, actual, actual, expected, expected, $time);
                err_cnt = err_cnt + 1;
            end else begin
                $display("PASS [%0s]: 0x%04h (%0d)", label, actual, actual);
            end
        end
    endtask

    //==========================================================================
    // Main Test Sequence
    //==========================================================================
    integer i;
    integer pwm_hi_ch0, pwm_hi_ch1, pwm_hi_ch2, pwm_hi_ch3;
    reg [3:0] ch_snap;
    reg [3:0] fx2_ch_seen;

    initial begin
        err_cnt      = 0;
        usb_reset2_n = 1'b0;
        sw2_n        = 1'b1;
        dip_sw_n     = 4'b1111; // All DIP switches OFF -> Mode 0, sel_ch=0
        usb_ctl0     = 1'b1;    // FLAGA = FIFO not full

        $display("========================================================");
        $display(" ChosenSample (K01 Board) Self-Checking Simulation");
        $display("========================================================");

        // Release reset
        wait_clks(10);
        usb_reset2_n = 1'b1;

        // Wait for 2 dummy frames + 4 channel conversions (each frame ~72 clks)
        wait_clks(650);

        //----------------------------------------------------------------------
        // TEST 1: Mode 0 - AD7914 4-ch Scan, Comparator -> CH0..CH3, LPT Display
        //----------------------------------------------------------------------
        $display("\n--- TEST 1: Mode 0 (ADC Comparator & LPT Monitor) ---");

        // Verify FX2LP bus is safely tri-stated in Mode 0
        if (usb_pb !== 8'hzz || usb_pd !== 8'hzz || usb_rdy1 !== 1'b1 || usb_pa7 !== 1'b1) begin
            $display("FAIL [Mode 0 FX2LP Tri-State]: pb=%b pd=%b slwr_n=%b slcs_n=%b",
                     usb_pb, usb_pd, usb_rdy1, usb_pa7);
            err_cnt = err_cnt + 1;
        end else begin
            $display("PASS [Mode 0 FX2LP Tri-State]: FD[15:0]=High-Z, control idle HIGH");
        end

        // Check all 4 channels via LPT[9:0] by selecting SW3[3:2] = 0..3
        set_dip(4'b00_00);
        check_eq(lpt_out[9:0],   10'd200, "Mode0 LPT CH0");
        check_eq(lpt_out[11:10], 2'd0,    "Mode0 LPT sel_ch=0");
        check_eq(ch_out,         4'b0110, "Mode0 Comparator thr=512");

        set_dip(4'b01_00);
        check_eq(lpt_out[9:0],   10'd600, "Mode0 LPT CH1");

        set_dip(4'b10_00);
        check_eq(lpt_out[9:0],   10'd800, "Mode0 LPT CH2");

        set_dip(4'b11_00);
        check_eq(lpt_out[9:0],   10'd400, "Mode0 LPT CH3");

        // Cycle comparator threshold using SW2: 512 -> 768 -> 256 -> 128
        press_sw2(); // thr = 768 -> only CH2 (800) >= 768
        check_eq(ch_out,         4'b0100, "Mode0 Comparator thr=768");
        check_eq(lpt_out[13:12], 2'd1,    "Mode0 LPT thresh_idx=1");

        press_sw2(); // thr = 256 -> CH1(600), CH2(800), CH3(400) >= 256
        check_eq(ch_out,         4'b1110, "Mode0 Comparator thr=256");

        press_sw2(); // thr = 128 -> all 4 channels >= 128
        check_eq(ch_out,         4'b1111, "Mode0 Comparator thr=128");

        //----------------------------------------------------------------------
        // TEST 2: Mode 1 - ADC -> 4-ch PWM Photocoupler Drive
        //----------------------------------------------------------------------
        $display("\n--- TEST 2: Mode 1 (4-ch PWM Drive on CH0..CH3) ---");
        set_dip(4'b00_01);

        // Measure PWM high cycles over 1 full PWM period (SIM_PWM_PRESCALE * 256 = 512 clks)
        // Expected high counts: (adc_val >> 2) * SIM_PWM_PRESCALE
        //   CH0: 200/4 = 50  -> 100 clks
        //   CH1: 600/4 = 150 -> 300 clks
        //   CH2: 800/4 = 200 -> 400 clks
        //   CH3: 400/4 = 100 -> 200 clks
        pwm_hi_ch0 = 0; pwm_hi_ch1 = 0; pwm_hi_ch2 = 0; pwm_hi_ch3 = 0;
        for (i = 0; i < (SIM_PWM_PRESCALE * 256); i = i + 1) begin
            @(posedge usb_clko);
            pwm_hi_ch0 = pwm_hi_ch0 + ch_out[0];
            pwm_hi_ch1 = pwm_hi_ch1 + ch_out[1];
            pwm_hi_ch2 = pwm_hi_ch2 + ch_out[2];
            pwm_hi_ch3 = pwm_hi_ch3 + ch_out[3];
        end
        check_eq(pwm_hi_ch0[15:0], 16'd100, "Mode1 PWM CH0 high clks");
        check_eq(pwm_hi_ch1[15:0], 16'd300, "Mode1 PWM CH1 high clks");
        check_eq(pwm_hi_ch2[15:0], 16'd400, "Mode1 PWM CH2 high clks");
        check_eq(pwm_hi_ch3[15:0], 16'd200, "Mode1 PWM CH3 high clks");

        // Test SW2 PWM hold toggle
        press_sw2();
        check_eq(lpt_out[12], 1'b1, "Mode1 PWM Hold Engaged");
        press_sw2();
        check_eq(lpt_out[12], 1'b0, "Mode1 PWM Hold Released");

        //----------------------------------------------------------------------
        // TEST 3: Mode 2 - Standalone Diagnostic Chaser & Manual Counter
        //----------------------------------------------------------------------
        $display("\n--- TEST 3: Mode 2 (Diagnostic Chaser & Manual Counter) ---");
        set_dip(4'b00_10); // Auto-chaser
        ch_snap = ch_out;
        wait_clks(SIM_CHASER_PERIOD + 5);
        if (ch_out === ch_snap || (ch_out !== 4'b0001 && ch_out !== 4'b0010 && ch_out !== 4'b0100 && ch_out !== 4'b1000)) begin
            $display("FAIL [Mode2 Chaser]: did not advance one-hot (prev=%b, cur=%b)", ch_snap, ch_out);
            err_cnt = err_cnt + 1;
        end else begin
            $display("PASS [Mode2 Chaser]: advanced one-hot %b -> %b", ch_snap, ch_out);
        end

        // Switch to Manual Counter (SW3[2] = 1)
        set_dip(4'b01_10);
        check_eq(ch_out, 4'd0, "Mode2 Manual Counter init=0");
        press_sw2();
        check_eq(ch_out, 4'd1, "Mode2 Manual Counter step=1");
        press_sw2();
        check_eq(ch_out, 4'd2, "Mode2 Manual Counter step=2");
        press_sw2();
        check_eq(ch_out, 4'd3, "Mode2 Manual Counter step=3");

        //----------------------------------------------------------------------
        // TEST 4: Mode 3 - FX2LP 16-bit Slave FIFO ADC Streamer
        //----------------------------------------------------------------------
        $display("\n--- TEST 4: Mode 3 (FX2LP 16-bit Slave FIFO Streamer) ---");
        fx2_rx_cnt     = 0;
        fx2_pktend_cnt = 0;
        set_dip(4'b00_11);

        // Wait for at least 4 ADC channels to stream over FX2LP Slave FIFO
        wait_clks(500);

        if (fx2_rx_cnt < 4) begin
            $display("FAIL [Mode3 FX2LP RX count]: got %0d words (expected >= 4)", fx2_rx_cnt);
            err_cnt = err_cnt + 1;
        end else begin
            $display("PASS [Mode3 FX2LP RX count]: received %0d words", fx2_rx_cnt);
        end

        // Verify payload format & values for all 4 channels
        fx2_ch_seen = 4'b0000;
        for (i = 0; i < fx2_rx_cnt && i < 16; i = i + 1) begin
            if (fx2_rx_words[i][15:14] !== 2'b10 || fx2_rx_words[i][11:10] !== 2'b00) begin
                $display("FAIL [Mode3 FX2LP Frame %0d]: bad header 0x%04h", i, fx2_rx_words[i]);
                err_cnt = err_cnt + 1;
            end else begin
                case (fx2_rx_words[i][13:12])
                    2'd0: begin
                        fx2_ch_seen[0] = 1'b1;
                        if (fx2_rx_words[i][9:0] !== 10'd200) err_cnt = err_cnt + 1;
                    end
                    2'd1: begin
                        fx2_ch_seen[1] = 1'b1;
                        if (fx2_rx_words[i][9:0] !== 10'd600) err_cnt = err_cnt + 1;
                    end
                    2'd2: begin
                        fx2_ch_seen[2] = 1'b1;
                        if (fx2_rx_words[i][9:0] !== 10'd800) err_cnt = err_cnt + 1;
                    end
                    2'd3: begin
                        fx2_ch_seen[3] = 1'b1;
                        if (fx2_rx_words[i][9:0] !== 10'd400) err_cnt = err_cnt + 1;
                    end
                endcase
            end
        end
        check_eq({12'd0, fx2_ch_seen}, 16'h000F, "Mode3 FX2LP All 4 Channels Seen");

        // Test SW2 -> PKTEND# strobe
        press_sw2();
        wait_clks(20);
        if (fx2_pktend_cnt >= 1) begin
            $display("PASS [Mode3 FX2LP PKTEND#]: observed %0d strobe(s)", fx2_pktend_cnt);
        end else begin
            $display("FAIL [Mode3 FX2LP PKTEND#]: no PKTEND# strobe observed");
            err_cnt = err_cnt + 1;
        end

        // Verify returning to Mode 0 cleanly tri-states FX2LP FD[15:0] again
        set_dip(4'b00_00);
        wait_clks(20);
        if (usb_pb !== 8'hzz || usb_pd !== 8'hzz || usb_pa7 !== 1'b1) begin
            $display("FAIL [Mode3->0 Tri-State]: FX2LP bus not released!");
            err_cnt = err_cnt + 1;
        end else begin
            $display("PASS [Mode3->0 Tri-State]: FX2LP bus safely released to High-Z");
        end

        // Final summary
        err_cnt = err_cnt + adc_ctrl_errors + fx2_proto_errors;
        $display("\n========================================================");
        if (err_cnt == 0) begin
            $display(" SIMULATION RESULT: ALL TESTS PASSED (0 errors)");
        end else begin
            $display(" SIMULATION RESULT: FAILED (%0d errors)", err_cnt);
        end
        $display("========================================================");
        $finish;
    end
endmodule
