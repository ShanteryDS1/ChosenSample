//==============================================================================
// Module : sw_debounce
// Desc   : Synchronizer and debouncer for active-low pushbutton (SW2) and
//          4-bit active-low DIP switch (SW3).
//          Outputs active-high logic levels (1 = pressed / ON) and a 1-clock
//          rising-edge pulse on SW2 press.
//==============================================================================
`timescale 1ns/1ps

module sw_debounce #(
    parameter integer DEBOUNCE_MAX = 60000  // ~5 ms @ 12 MHz USB_CLKO
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       sw2_n_i,      // Active-low pushbutton (Pin 14)
    input  wire [3:0] dip_n_i,      // Active-low 4-bit DIP SW3 (Pins 19,21,22,23)
    output reg        sw2_pressed,  // Active-high debounced SW2 state
    output reg        sw2_pulse,    // 1-clock pulse on SW2 press
    output reg  [3:0] dip_sw        // Active-high debounced SW3 state (ON = 1)
);
    // 2-FF input synchronizers (convert active-low inputs to active-high)
    reg [4:0] sync_ff0;
    reg [4:0] sync_ff1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sync_ff0 <= 5'd0;
            sync_ff1 <= 5'd0;
        end else begin
            sync_ff0 <= {~dip_n_i, ~sw2_n_i};
            sync_ff1 <= sync_ff0;
        end
    end

    // Shared sample tick generator for compact LUT usage on LCMXO1200C
    reg [15:0] cnt;
    wire       sample_tick = (cnt == DEBOUNCE_MAX - 1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt <= 16'd0;
        end else if (sample_tick) begin
            cnt <= 16'd0;
        end else begin
            cnt <= cnt + 16'd1;
        end
    end

    // Require 2 consecutive matching samples to accept a new switch state
    reg [4:0] prev_sample;
    reg       sw2_prev;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            prev_sample <= 5'd0;
            sw2_pressed <= 1'b0;
            sw2_prev    <= 1'b0;
            sw2_pulse   <= 1'b0;
            dip_sw      <= 4'd0;
        end else begin
            sw2_prev  <= sw2_pressed;
            sw2_pulse <= sw2_pressed & ~sw2_prev;

            if (sample_tick) begin
                prev_sample <= sync_ff1;
                if (sync_ff1[0] == prev_sample[0]) sw2_pressed <= sync_ff1[0];
                if (sync_ff1[1] == prev_sample[1]) dip_sw[0]   <= sync_ff1[1];
                if (sync_ff1[2] == prev_sample[2]) dip_sw[1]   <= sync_ff1[2];
                if (sync_ff1[3] == prev_sample[3]) dip_sw[2]   <= sync_ff1[3];
                if (sync_ff1[4] == prev_sample[4]) dip_sw[3]   <= sync_ff1[4];
            end
        end
    end
endmodule
