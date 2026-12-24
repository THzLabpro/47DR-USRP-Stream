`timescale 1ns/1ps
`default_nettype none
module stream_reset_sync(input wire clk,input wire arst,output wire rst);
    // Model the explicit reset request from time zero. INIT_SYNC_FF=1 would
    // hold this reset inactive during glbl.GSR and create a second assertion
    // while the downstream XPM FIFO is still completing its startup reset.
    xpm_cdc_async_rst #(.DEST_SYNC_FF(4),.INIT_SYNC_FF(0),.RST_ACTIVE_HIGH(1)) reset_i(
        .src_arst(arst),.dest_clk(clk),.dest_arst(rst));
endmodule
`default_nettype wire
