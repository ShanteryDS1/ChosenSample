//==============================================================================
// Module : fx2_slave_fifo_tx
// Desc   : Safe 16-bit Slave FIFO transmitter for Cypress CY7C68013A (FX2LP, U2).
//
// Features:
//   - Safe default: When tx_enable_i == 0, FD[15:0] is tri-stated (High-Z) and
//     all FX2LP control outputs (SLCS#, SLWR#, SLRD#, SLOE#, PKTEND#) are
//     deasserted HIGH so FX2LP is never disturbed if unconfigured.
//   - Toggle-handshake CDC from sys_clk (USB_CLKO) domain to usb_ifclk domain.
//   - Writes 16-bit words to EP6 IN FIFO (FIFOADR = 2'b10) whenever FLAGA
//     (USB_CTL0 = 1, FIFO not full) is asserted.
//   - Optional pktend_req_i pulse forces a short-packet commit via PKTEND#.
//==============================================================================
`timescale 1ns/1ps

module fx2_slave_fifo_tx (
    // System clock domain (USB_CLKO)
    input  wire        sys_clk,
    input  wire        sys_rst_n,
    input  wire        tx_enable_i,     // 1 = active Slave FIFO TX mode
    input  wire        word_valid_i,    // 1-clock strobe in sys_clk domain
    input  wire [15:0] word_data_i,     // 16-bit payload word
    input  wire        pktend_req_i,    // 1-clock pulse to commit short packet

    // FX2LP interface clock domain (USB_IFCLK)
    input  wire        usb_ifclk,
    input  wire        usb_rst_n,       // Async active-low reset (USB_RESET2)
    input  wire        usb_flaga_i,     // USB_CTL0 (1 = EP6 IN FIFO not full)

    output reg         usb_slcs_n,      // USB_PA7
    output reg         usb_slwr_n,      // USB_RDY1
    output wire        usb_slrd_n,      // USB_RDY0 (always inactive HIGH)
    output wire        usb_sloe_n,      // USB_PA2  (always inactive HIGH)
    output reg         usb_pktend_n,    // USB_PA6
    output wire [1:0]  usb_fifoadr,     // {USB_PA5, USB_PA4} = 2'b10 (EP6)
    output reg         usb_fd_oe,       // 1 = drive FD[15:0], 0 = High-Z
    output reg  [15:0] usb_fd_out,      // Output data for {USB_PD[7:0], USB_PB[7:0]}

    // Status (synchronized back to sys_clk)
    output reg         tx_active_o
);
    // Static control signals (TX-only interface -> EP6 IN FIFO)
    assign usb_slrd_n  = 1'b1;
    assign usb_sloe_n  = 1'b1;
    assign usb_fifoadr = 2'b10;

    //--------------------------------------------------------------------------
    // sys_clk domain: latch outgoing word and toggle CDC request signals
    //--------------------------------------------------------------------------
    reg [15:0] cdc_word_q;
    reg        cdc_req_tog;
    reg        cdc_pktend_tog;

    always @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            cdc_word_q     <= 16'd0;
            cdc_req_tog    <= 1'b0;
            cdc_pktend_tog <= 1'b0;
        end else begin
            if (tx_enable_i && word_valid_i) begin
                cdc_word_q  <= word_data_i;
                cdc_req_tog <= ~cdc_req_tog;
            end
            if (tx_enable_i && pktend_req_i) begin
                cdc_pktend_tog <= ~cdc_pktend_tog;
            end
        end
    end

    //--------------------------------------------------------------------------
    // usb_ifclk domain: reset sync + CDC synchronizers + Slave FIFO FSM
    //--------------------------------------------------------------------------
    wire ifclk_rst_n;
    rst_sync u_ifclk_rst (
        .clk         (usb_ifclk),
        .rst_n_async (usb_rst_n),
        .rst_n_sync  (ifclk_rst_n)
    );

    reg [1:0] en_sync;
    reg [2:0] req_sync;
    reg [2:0] pkt_sync;
    reg       flaga_sync;

    always @(posedge usb_ifclk or negedge ifclk_rst_n) begin
        if (!ifclk_rst_n) begin
            en_sync    <= 2'b00;
            req_sync   <= 3'b000;
            pkt_sync   <= 3'b000;
            flaga_sync <= 1'b0;
        end else begin
            en_sync    <= {en_sync[0], tx_enable_i};
            req_sync   <= {req_sync[1:0], cdc_req_tog};
            pkt_sync   <= {pkt_sync[1:0], cdc_pktend_tog};
            flaga_sync <= usb_flaga_i;
        end
    end

    wire en_ifclk   = en_sync[1];
    wire req_edge   = req_sync[2] ^ req_sync[1];
    wire pkt_edge   = pkt_sync[2] ^ pkt_sync[1];

    reg        word_pending;
    reg        pkt_pending;
    reg [15:0] tx_word_r;
    reg        tx_tog_ifclk;

    always @(posedge usb_ifclk or negedge ifclk_rst_n) begin
        if (!ifclk_rst_n) begin
            word_pending <= 1'b0;
            pkt_pending  <= 1'b0;
            tx_word_r    <= 16'd0;
            tx_tog_ifclk <= 1'b0;
            usb_slcs_n   <= 1'b1;
            usb_slwr_n   <= 1'b1;
            usb_pktend_n <= 1'b1;
            usb_fd_oe    <= 1'b0;
            usb_fd_out   <= 16'd0;
        end else if (!en_ifclk) begin
            // Safe idle state when not in USB stream mode
            word_pending <= 1'b0;
            pkt_pending  <= 1'b0;
            usb_slcs_n   <= 1'b1;
            usb_slwr_n   <= 1'b1;
            usb_pktend_n <= 1'b1;
            usb_fd_oe    <= 1'b0;
        end else begin
            // Default deassert strobes
            usb_slcs_n   <= 1'b0;
            usb_slwr_n   <= 1'b1;
            usb_pktend_n <= 1'b1;
            usb_fd_oe    <= 1'b1;

            // Capture incoming requests from sys_clk domain
            if (req_edge) begin
                tx_word_r    <= cdc_word_q;
                word_pending <= 1'b1;
            end
            if (pkt_edge) begin
                pkt_pending  <= 1'b1;
            end

            // Execute 1-cycle Slave FIFO write or PKTEND commit when FIFO ready
            if (word_pending && flaga_sync) begin
                usb_fd_out   <= tx_word_r;
                usb_slwr_n   <= 1'b0;
                word_pending <= 1'b0;
                tx_tog_ifclk <= ~tx_tog_ifclk;
            end else if (pkt_pending) begin
                usb_pktend_n <= 1'b0;
                pkt_pending  <= 1'b0;
            end
        end
    end

    // Synchronize TX activity toggle back to sys_clk for status display
    reg [1:0] act_sync;
    always @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            act_sync    <= 2'b00;
            tx_active_o <= 1'b0;
        end else begin
            act_sync    <= {act_sync[0], tx_tog_ifclk};
            tx_active_o <= act_sync[1];
        end
    end
endmodule
