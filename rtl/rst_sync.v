//==============================================================================
// Module : rst_sync
// Desc   : Asynchronous-assert, synchronous-deassert active-low reset synchronizer
// Target : Lattice MachXO (LCMXO1200C-3T100C) - K01 Board
//==============================================================================
`timescale 1ns/1ps

module rst_sync (
    input  wire clk,
    input  wire rst_n_async,
    output wire rst_n_sync
);
    reg [1:0] sync_ff;

    always @(posedge clk or negedge rst_n_async) begin
        if (!rst_n_async) begin
            sync_ff <= 2'b00;
        end else begin
            sync_ff <= {sync_ff[0], 1'b1};
        end
    end

    assign rst_n_sync = sync_ff[1];
endmodule
