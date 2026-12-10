//==============================================================================
// Module : pwm_gen_4ch
// Desc   : 4-channel 8-bit PWM generator tailored for PC1 (TLP281-4)
//          photocoupler outputs (~976 Hz default @ 12 MHz USB_CLKO).
//          Duty 0 = always OFF, Duty 255 = nearly 100% ON (255/256).
//==============================================================================
`timescale 1ns/1ps

module pwm_gen_4ch #(
    parameter integer PRESCALE = 48  // 12 MHz / 48 / 256 = 976.6 Hz
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] duty0,
    input  wire [7:0] duty1,
    input  wire [7:0] duty2,
    input  wire [7:0] duty3,
    output reg  [3:0] pwm_out
);
    reg [7:0] pre_cnt;
    reg [7:0] pwm_cnt;

    wire pre_tick = (pre_cnt == PRESCALE - 1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pre_cnt <= 8'd0;
            pwm_cnt <= 8'd0;
            pwm_out <= 4'b0000;
        end else begin
            if (pre_tick) begin
                pre_cnt <= 8'd0;
                pwm_cnt <= pwm_cnt + 8'd1;
            end else begin
                pre_cnt <= pre_cnt + 8'd1;
            end

            pwm_out[0] <= (pwm_cnt < duty0);
            pwm_out[1] <= (pwm_cnt < duty1);
            pwm_out[2] <= (pwm_cnt < duty2);
            pwm_out[3] <= (pwm_cnt < duty3);
        end
    end
endmodule
