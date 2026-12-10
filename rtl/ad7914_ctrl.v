//==============================================================================
// Module : ad7914_ctrl
// Desc   : Continuous 4-channel SPI controller for Analog Devices AD7914BRUZ
//          (10-bit, 4-ch SAR ADC, U5 on K01 board).
//
// Protocol details (AD7904/AD7914/AD7924 datasheet):
//   - SCLK idles HIGH (CPOL = 1). CS# is active-low.
//   - 16 SCLK cycles per conversion frame.
//   - DIN is clocked into AD7914 on first 12 SCLK falling edges:
//       Bit 15: WRITE  = 1
//       Bit 14: SEQ1   = 0 (manual channel select)
//       Bit 13: DONTC  = 0
//       Bit 12: DONTC  = 0
//       Bit 11: ADD1   = next_ch[1]
//       Bit 10: ADD0   = next_ch[0]
//       Bit  9: PM1    = 1 (Normal Mode)
//       Bit  8: PM0    = 1 (Normal Mode)
//       Bit  7: SEQ0   = 0
//       Bit  6: DONTC  = 0
//       Bit  5: RANGE  = 1 (0 to REFIN = 0..3.3V on K01)
//       Bit  4: CODING = 1 (Straight Binary)
//       Bits 3:0       = 4'b0000
//   - DOUT outputs 16 bits (MSB first), updated after each SCLK falling edge:
//       Bits 15:14 = 2'b00 (2 leading zeros)
//       Bits 13:12 = Channel address (0..3 -> VIN0..VIN3 / AN1..AN4)
//       Bits 11:2  = 10-bit straight binary conversion result
//       Bits  1:0  = 2'b00 (2 trailing zeros)
//   - Performs 2 power-up dummy conversions after reset before validating data.
//==============================================================================
`timescale 1ns/1ps

module ad7914_ctrl #(
    parameter integer SCLK_HALF_DIV = 6  // SCLK = clk / (2 * SCLK_HALF_DIV); 1 MHz @ 12 MHz
) (
    input  wire       clk,
    input  wire       rst_n,

    // SPI interface to U5 (AD7914BRUZ)
    output reg        adc_cs_n,
    output reg        adc_sclk,
    output reg        adc_din,
    input  wire       adc_dout,

    // Latest 10-bit straight-binary values per channel (VIN0..VIN3 = AN1..AN4)
    output reg  [9:0] ch0_data,
    output reg  [9:0] ch1_data,
    output reg  [9:0] ch2_data,
    output reg  [9:0] ch3_data,

    // Streaming sample notification (1-clock pulse per completed conversion)
    output reg        sample_valid,
    output reg  [1:0] sample_ch,
    output reg  [9:0] sample_data
);
    localparam [2:0] ST_IDLE      = 3'd0;
    localparam [2:0] ST_CS_SETUP  = 3'd1;
    localparam [2:0] ST_SCLK_LOW  = 3'd2;
    localparam [2:0] ST_SCLK_HIGH = 3'd3;
    localparam [2:0] ST_CS_HOLD   = 3'd4;

    reg [2:0]  state;
    reg [7:0]  div_cnt;
    reg [3:0]  bit_cnt;
    reg [1:0]  dummy_cnt;
    reg [1:0]  req_ch;
    reg [15:0] tx_shift;
    reg [15:0] rx_shift;

    // Build 16-bit DIN frame for AD7914 control register
    function [15:0] make_ctrl_word;
        input [1:0] ch;
        begin
            // WRITE=1, SEQ1=0, DONTC=00, ADD=ch, PM=11, SEQ0=0, DONTC=0, RANGE=1, CODING=1, PAD=0000
            make_ctrl_word = {1'b1, 1'b0, 2'b00, ch, 2'b11, 1'b0, 1'b0, 1'b1, 1'b1, 4'b0000};
        end
    endfunction

    wire div_done = (div_cnt == SCLK_HALF_DIV - 1);
    wire [15:0] next_tx_word = (dummy_cnt == 2'd2) ? 16'hFFFF : make_ctrl_word(req_ch);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= ST_IDLE;
            div_cnt      <= 8'd0;
            bit_cnt      <= 4'd0;
            dummy_cnt    <= 2'd2;
            req_ch       <= 2'd0;
            tx_shift     <= 16'hFFFF;
            rx_shift     <= 16'd0;
            adc_cs_n     <= 1'b1;
            adc_sclk     <= 1'b1;
            adc_din      <= 1'b1;
            ch0_data     <= 10'd0;
            ch1_data     <= 10'd0;
            ch2_data     <= 10'd0;
            ch3_data     <= 10'd0;
            sample_valid <= 1'b0;
            sample_ch    <= 2'd0;
            sample_data  <= 10'd0;
        end else begin
            sample_valid <= 1'b0;

            case (state)
                // Quiet time with CS# HIGH and SCLK HIGH
                ST_IDLE: begin
                    adc_cs_n <= 1'b1;
                    adc_sclk <= 1'b1;
                    adc_din  <= 1'b1;
                    if (div_done) begin
                        div_cnt  <= 8'd0;
                        tx_shift <= next_tx_word;
                        adc_din  <= next_tx_word[15];
                        adc_cs_n <= 1'b0;
                        bit_cnt  <= 4'd0;
                        state    <= ST_CS_SETUP;
                    end else begin
                        div_cnt <= div_cnt + 8'd1;
                    end
                end

                // CS# low setup before 1st SCLK falling edge; DOUT drives DB15
                ST_CS_SETUP: begin
                    if (div_done) begin
                        div_cnt  <= 8'd0;
                        rx_shift <= {rx_shift[14:0], adc_dout};
                        adc_sclk <= 1'b0;
                        state    <= ST_SCLK_LOW;
                    end else begin
                        div_cnt <= div_cnt + 8'd1;
                    end
                end

                // SCLK LOW half-period; AD7914 latches DIN on falling edge and updates DOUT
                ST_SCLK_LOW: begin
                    if (div_done) begin
                        div_cnt  <= 8'd0;
                        adc_sclk <= 1'b1;
                        tx_shift <= {tx_shift[14:0], 1'b0};
                        adc_din  <= tx_shift[14];
                        if (bit_cnt == 4'd15) begin
                            state <= ST_CS_HOLD;
                        end else begin
                            bit_cnt <= bit_cnt + 4'd1;
                            state   <= ST_SCLK_HIGH;
                        end
                    end else begin
                        div_cnt <= div_cnt + 8'd1;
                    end
                end

                // SCLK HIGH half-period; DIN is stable before next falling edge, sample DOUT
                ST_SCLK_HIGH: begin
                    if (div_done) begin
                        div_cnt  <= 8'd0;
                        rx_shift <= {rx_shift[14:0], adc_dout};
                        adc_sclk <= 1'b0;
                        state    <= ST_SCLK_LOW;
                    end else begin
                        div_cnt <= div_cnt + 8'd1;
                    end
                end

                // Hold CS# briefly after 16th SCLK rising edge, then latch result
                ST_CS_HOLD: begin
                    if (div_done) begin
                        div_cnt  <= 8'd0;
                        adc_cs_n <= 1'b1;
                        adc_din  <= 1'b1;
                        state    <= ST_IDLE;

                        if (dummy_cnt != 2'd0) begin
                            dummy_cnt <= dummy_cnt - 2'd1;
                            if (dummy_cnt == 2'd1) begin
                                // Frame just finished requested CH0; next frame requests CH1
                                req_ch <= 2'd1;
                            end
                        end else begin
                            // Store valid 10-bit conversion result using embedded channel tag
                            sample_valid <= 1'b1;
                            sample_ch    <= rx_shift[13:12];
                            sample_data  <= rx_shift[11:2];
                            case (rx_shift[13:12])
                                2'd0: ch0_data <= rx_shift[11:2];
                                2'd1: ch1_data <= rx_shift[11:2];
                                2'd2: ch2_data <= rx_shift[11:2];
                                2'd3: ch3_data <= rx_shift[11:2];
                            endcase
                            req_ch <= req_ch + 2'd1;
                        end
                    end else begin
                        div_cnt <= div_cnt + 8'd1;
                    end
                end

                default: begin
                    state <= ST_IDLE;
                end
            endcase
        end
    end
endmodule
