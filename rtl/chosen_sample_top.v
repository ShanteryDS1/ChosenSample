//==============================================================================
// Module : chosen_sample_top
// Project: ChosenSample (K01 "Chosen" Board Peripheral Sample)
// Target : Lattice MachXO LCMXO1200C-3T100C (Schematic OPN: LCMXO1200C-3TN100C)
//
// Hardware Peripherals Exercised:
//   - U2  (CY7C68013A-56PVXC) : USB_CLKO (12 MHz default sys_clk),
//                               USB_IFCLK + 16-bit Slave FIFO TX interface
//   - SW1 (B3FS-1000)         : USB_RESET2 active-low global reset (Pin 8 GSRN)
//   - SW2 (B3FS-1000)         : User pushbutton (Pin 14, active-low)
//   - SW3 (A6S-4104-H + RN1)  : 4-bit DIP switch (Pins 23, 22, 21, 19, active-low)
//   - U5  (AD7914BRUZ)        : 4-ch 10-bit SPI ADC (Pins 30, 31, 32, 37)
//                               fed by U4 (UPC451G2) op-amps from CN2 AN1..AN4
//   - PC1 (TLP281-4)          : 4-ch isolated photocoupler outputs CH0..CH3
//                               (Pins 13, 15, 16, 18, active-high) -> CN2 PC0..PC3
//   - CN2 (XG4A-4031)         : 16-bit digital diagnostic outputs LPT_1..LPT_16
//
// Operating Modes (selected by SW3[1:0], where switch ON = 1, OFF = 0):
//   Mode 0 (2'b00): ADC Threshold Comparator -> CH0..CH3
//                   - CH[i] = 1 when AN[i+1] >= threshold
//                   - SW2 press cycles threshold: 512 -> 768 -> 256 -> 128
//                   - SW3[3:2] selects channel displayed on LPT[9:0]
//   Mode 1 (2'b01): ADC -> 4-ch PWM Drive on CH0..CH3 (~976 Hz @ 12 MHz)
//                   - CH[i] PWM duty proportional to AN[i+1] (upper 8 bits)
//                   - SW2 press toggles hold/freeze of PWM duty values
//                   - SW3[3:2] selects channel displayed on LPT[9:0]
//   Mode 2 (2'b10): Standalone Diagnostic Mode (no analog input required)
//                   - SW3[2] = 0: Auto-chaser on CH0..CH3 (SW2 pauses/resumes)
//                   - SW3[2] = 1: Manual 4-bit counter on CH0..CH3 (SW2 steps)
//                   - LPT[15:0] outputs diagnostic status & test pattern
//   Mode 3 (2'b11): FX2LP 16-bit Slave FIFO ADC Streamer (EP6 IN)
//                   - Streams {2'b10, ch[1:0], 2'b00, adc_val[9:0]} to FX2LP
//                   - SW2 press sends PKTEND# short-packet commit strobe
//                   - CH[3:0] = {tx_active, usb_ctl0(FLAGA), adc_tog, heartbeat}
//                   - LPT[15:0] mirrors latest 16-bit stream word
//==============================================================================
`timescale 1ns/1ps

module chosen_sample_top #(
    parameter integer DEBOUNCE_MAX      = 60000,    // ~5 ms @ 12 MHz
    parameter integer ADC_SCLK_HALF_DIV = 6,        // 1 MHz SCLK @ 12 MHz
    parameter integer PWM_PRESCALE      = 48,       // ~976 Hz PWM @ 12 MHz
    parameter integer HB_HALF_PERIOD    = 6000000,  // 0.5 s @ 12 MHz (1 Hz blink)
    parameter integer CHASER_PERIOD     = 3000000   // 0.25 s @ 12 MHz (4 Hz step)
) (
    // Clock & Reset
    input  wire        usb_clko,       // Pin 24: CY7C68013A CLKOUT (12 MHz default)
    input  wire        usb_ifclk,      // Pin 25: CY7C68013A IFCLK (30/48 MHz)
    input  wire        usb_reset2_n,   // Pin  8: SW1 / RC power-on reset (active-low)

    // User Switches (active-low on hardware)
    input  wire        sw2_n,          // Pin 14: SW2 tact pushbutton
    input  wire [3:0]  dip_sw_n,       // Pins {19,21,22,23}: SW3[4:1] DIP switch

    // AD7914BRUZ 4-ch 10-bit SPI ADC (U5)
    output wire        adc_sclk,       // Pin 30: SCLK
    output wire        adc_din,        // Pin 31: DIN
    input  wire        adc_dout,       // Pin 32: DOUT
    output wire        adc_cs_n,       // Pin 37: CS#

    // TLP281-4 4-ch Photocoupler Outputs (PC1 -> CN2 PC0..PC3, active-high)
    output reg  [3:0]  ch_out,         // Pins {18,16,15,13}: CH3..CH0

    // 40-pin Extension Header Digital Outputs (CN2 LPT_1..LPT_16)
    output reg  [15:0] lpt_out,        // lpt_out[0]=LPT_1 .. lpt_out[15]=LPT_16

    // CY7C68013A FX2LP 16-bit Slave FIFO Interface (active in Mode 3 only)
    input  wire        usb_ctl0,       // Pin 77: CTL0/FLAGA (FIFO not full)
    output wire        usb_rdy0,       // Pin 52: RDY0/SLRD# (inactive HIGH)
    output wire        usb_rdy1,       // Pin 51: RDY1/SLWR#
    output wire        usb_pa2,        // Pin 71: PA2/SLOE#  (inactive HIGH)
    output wire        usb_pa4,        // Pin 68: PA4/FIFOADR0
    output wire        usb_pa5,        // Pin 67: PA5/FIFOADR1
    output wire        usb_pa6,        // Pin 65: PA6/PKTEND#
    output wire        usb_pa7,        // Pin 64: PA7/SLCS#
    inout  wire [7:0]  usb_pb,         // FD[7:0]
    inout  wire [7:0]  usb_pd          // FD[15:8]
);
    //--------------------------------------------------------------------------
    // 1. Reset Synchronizer (usb_clko domain)
    //--------------------------------------------------------------------------
    wire sys_rst_n;
    rst_sync u_sys_rst (
        .clk         (usb_clko),
        .rst_n_async (usb_reset2_n),
        .rst_n_sync  (sys_rst_n)
    );

    //--------------------------------------------------------------------------
    // 2. Switch Synchronizer & Debouncer (SW2 + SW3[3:0])
    //--------------------------------------------------------------------------
    wire       sw2_pressed;
    wire       sw2_pulse;
    wire [3:0] dip_sw;

    sw_debounce #(
        .DEBOUNCE_MAX (DEBOUNCE_MAX)
    ) u_sw_debounce (
        .clk         (usb_clko),
        .rst_n       (sys_rst_n),
        .sw2_n_i     (sw2_n),
        .dip_n_i     (dip_sw_n),
        .sw2_pressed (sw2_pressed),
        .sw2_pulse   (sw2_pulse),
        .dip_sw      (dip_sw)
    );

    wire [1:0] op_mode = dip_sw[1:0];
    wire [1:0] sel_ch  = dip_sw[3:2];

    //--------------------------------------------------------------------------
    // 3. AD7914 4-Channel 10-bit SPI ADC Controller
    //--------------------------------------------------------------------------
    wire [9:0] adc_ch0;
    wire [9:0] adc_ch1;
    wire [9:0] adc_ch2;
    wire [9:0] adc_ch3;
    wire       adc_sample_valid;
    wire [1:0] adc_sample_ch;
    wire [9:0] adc_sample_data;

    ad7914_ctrl #(
        .SCLK_HALF_DIV (ADC_SCLK_HALF_DIV)
    ) u_ad7914 (
        .clk          (usb_clko),
        .rst_n        (sys_rst_n),
        .adc_cs_n     (adc_cs_n),
        .adc_sclk     (adc_sclk),
        .adc_din      (adc_din),
        .adc_dout     (adc_dout),
        .ch0_data     (adc_ch0),
        .ch1_data     (adc_ch1),
        .ch2_data     (adc_ch2),
        .ch3_data     (adc_ch3),
        .sample_valid (adc_sample_valid),
        .sample_ch    (adc_sample_ch),
        .sample_data  (adc_sample_data)
    );

    // Selected channel 10-bit ADC value for LPT monitor
    reg [9:0] sel_adc_val;
    always @(*) begin
        case (sel_ch)
            2'd0: sel_adc_val = adc_ch0;
            2'd1: sel_adc_val = adc_ch1;
            2'd2: sel_adc_val = adc_ch2;
            2'd3: sel_adc_val = adc_ch3;
        endcase
    end

    //--------------------------------------------------------------------------
    // 4. Heartbeat, Chaser, Threshold & Mode State Registers
    //--------------------------------------------------------------------------
    reg [23:0] hb_cnt;
    reg        heartbeat;
    reg [23:0] chaser_cnt;
    reg [1:0]  chaser_idx;
    reg        chaser_pause;
    reg [3:0]  manual_cnt;
    reg [1:0]  thresh_idx;
    reg        pwm_hold;
    reg [7:0]  pwm_duty0, pwm_duty1, pwm_duty2, pwm_duty3;
    reg        adc_tog;
    reg [15:0] last_usb_word;

    always @(posedge usb_clko or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            hb_cnt        <= 24'd0;
            heartbeat     <= 1'b0;
            chaser_cnt    <= 24'd0;
            chaser_idx    <= 2'd0;
            chaser_pause  <= 1'b0;
            manual_cnt    <= 4'd0;
            thresh_idx    <= 2'd0;
            pwm_hold      <= 1'b0;
            pwm_duty0     <= 8'd0;
            pwm_duty1     <= 8'd0;
            pwm_duty2     <= 8'd0;
            pwm_duty3     <= 8'd0;
            adc_tog       <= 1'b0;
            last_usb_word <= 16'd0;
        end else begin
            // 1 Hz heartbeat timer
            if (hb_cnt == HB_HALF_PERIOD - 1) begin
                hb_cnt    <= 24'd0;
                heartbeat <= ~heartbeat;
            end else begin
                hb_cnt <= hb_cnt + 24'd1;
            end

            // Auto-chaser timer (for Mode 2)
            if (!chaser_pause) begin
                if (chaser_cnt == CHASER_PERIOD - 1) begin
                    chaser_cnt <= 24'd0;
                    chaser_idx <= chaser_idx + 2'd1;
                end else begin
                    chaser_cnt <= chaser_cnt + 24'd1;
                end
            end

            // ADC update indicator & latest USB stream word
            if (adc_sample_valid) begin
                adc_tog       <= ~adc_tog;
                last_usb_word <= {2'b10, adc_sample_ch, 2'b00, adc_sample_data};
            end

            // Update PWM duty registers unless held in Mode 1
            if (!pwm_hold) begin
                pwm_duty0 <= adc_ch0[9:2];
                pwm_duty1 <= adc_ch1[9:2];
                pwm_duty2 <= adc_ch2[9:2];
                pwm_duty3 <= adc_ch3[9:2];
            end

            // Mode-specific SW2 pushbutton action
            if (sw2_pulse) begin
                case (op_mode)
                    2'b00: thresh_idx <= thresh_idx + 2'd1;
                    2'b01: pwm_hold   <= ~pwm_hold;
                    2'b10: begin
                        if (dip_sw[2]) begin
                            manual_cnt <= manual_cnt + 4'd1;
                        end else begin
                            chaser_pause <= ~chaser_pause;
                        end
                    end
                    default: ; // Mode 3 uses sw2_pulse for FX2LP PKTEND#
                endcase
            end
        end
    end

    // Comparator threshold lookup for Mode 0
    reg [9:0] cmp_thresh;
    always @(*) begin
        case (thresh_idx)
            2'd0: cmp_thresh = 10'd512;  // 50.0% (~1.65 V)
            2'd1: cmp_thresh = 10'd768;  // 75.0% (~2.48 V)
            2'd2: cmp_thresh = 10'd256;  // 25.0% (~0.83 V)
            2'd3: cmp_thresh = 10'd128;  // 12.5% (~0.41 V)
        endcase
    end

    wire [3:0] cmp_out = {
        (adc_ch3 >= cmp_thresh),
        (adc_ch2 >= cmp_thresh),
        (adc_ch1 >= cmp_thresh),
        (adc_ch0 >= cmp_thresh)
    };

    //--------------------------------------------------------------------------
    // 5. 4-Channel PWM Generator (for Mode 1)
    //--------------------------------------------------------------------------
    wire [3:0] pwm_out;
    pwm_gen_4ch #(
        .PRESCALE (PWM_PRESCALE)
    ) u_pwm_gen (
        .clk     (usb_clko),
        .rst_n   (sys_rst_n),
        .duty0   (pwm_duty0),
        .duty1   (pwm_duty1),
        .duty2   (pwm_duty2),
        .duty3   (pwm_duty3),
        .pwm_out (pwm_out)
    );

    //--------------------------------------------------------------------------
    // 6. FX2LP 16-bit Slave FIFO Transmitter (active in Mode 3 only)
    //--------------------------------------------------------------------------
    wire        usb_mode_en = (op_mode == 2'b11);
    wire [15:0] usb_tx_word = {2'b10, adc_sample_ch, 2'b00, adc_sample_data};
    wire        usb_fd_oe;
    wire [15:0] usb_fd_out;
    wire        usb_tx_active;

    fx2_slave_fifo_tx u_fx2_tx (
        .sys_clk      (usb_clko),
        .sys_rst_n    (sys_rst_n),
        .tx_enable_i  (usb_mode_en),
        .word_valid_i (adc_sample_valid),
        .word_data_i  (usb_tx_word),
        .pktend_req_i (sw2_pulse),
        .usb_ifclk    (usb_ifclk),
        .usb_rst_n    (usb_reset2_n),
        .usb_flaga_i  (usb_ctl0),
        .usb_slcs_n   (usb_pa7),
        .usb_slwr_n   (usb_rdy1),
        .usb_slrd_n   (usb_rdy0),
        .usb_sloe_n   (usb_pa2),
        .usb_pktend_n (usb_pa6),
        .usb_fifoadr  ({usb_pa5, usb_pa4}),
        .usb_fd_oe    (usb_fd_oe),
        .usb_fd_out   (usb_fd_out),
        .tx_active_o  (usb_tx_active)
    );

    // Tri-state FX2LP FD[15:0] bus outside Mode 3 for zero contention risk
    assign usb_pb = usb_fd_oe ? usb_fd_out[7:0]  : 8'hzz;
    assign usb_pd = usb_fd_oe ? usb_fd_out[15:8] : 8'hzz;

    //--------------------------------------------------------------------------
    // 7. Output Multiplexer: Photocouplers (CH0..CH3) & CN2 (LPT_1..LPT_16)
    //--------------------------------------------------------------------------
    reg [3:0] chaser_onehot;
    always @(*) begin
        case (chaser_idx)
            2'd0: chaser_onehot = 4'b0001;
            2'd1: chaser_onehot = 4'b0010;
            2'd2: chaser_onehot = 4'b0100;
            2'd3: chaser_onehot = 4'b1000;
        endcase
    end

    // Synchronize usb_ctl0 for Mode 3 status display on CH2
    reg [1:0] ctl0_sync;
    always @(posedge usb_clko or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            ctl0_sync <= 2'b00;
        end else begin
            ctl0_sync <= {ctl0_sync[0], usb_ctl0};
        end
    end

    always @(posedge usb_clko or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            ch_out  <= 4'b0000;
            lpt_out <= 16'h0000;
        end else begin
            case (op_mode)
                // Mode 0: ADC comparator -> photocouplers, live ADC -> LPT
                2'b00: begin
                    ch_out  <= cmp_out;
                    lpt_out <= {heartbeat, sw2_pressed, thresh_idx, sel_ch, sel_adc_val};
                end

                // Mode 1: ADC 8-bit PWM -> photocouplers, live ADC -> LPT
                2'b01: begin
                    ch_out  <= pwm_out;
                    lpt_out <= {heartbeat, sw2_pressed, 1'b0, pwm_hold, sel_ch, sel_adc_val};
                end

                // Mode 2: Standalone chaser / manual diagnostic mode
                2'b10: begin
                    if (dip_sw[2]) begin
                        ch_out  <= manual_cnt;
                        lpt_out <= {heartbeat, sw2_pressed, dip_sw, 2'b10, manual_cnt, manual_cnt};
                    end else begin
                        ch_out  <= chaser_onehot;
                        lpt_out <= {heartbeat, sw2_pressed, dip_sw, chaser_pause, 1'b0, chaser_onehot, chaser_onehot};
                    end
                end

                // Mode 3: FX2LP Slave FIFO streamer
                2'b11: begin
                    ch_out  <= {usb_tx_active, ctl0_sync[1], adc_tog, heartbeat};
                    lpt_out <= last_usb_word;
                end
            endcase
        end
    end
endmodule
