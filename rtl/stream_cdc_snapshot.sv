`timescale 1ns/1ps
`default_nettype none
// Continuously refreshed, coherent snapshots. The source holds the entire bus
// through the XPM request/acknowledge transfer. No independent bit sampling.
module stream_cdc_snapshot #(parameter WIDTH=32)(
    input wire src_clk,input wire [WIDTH-1:0] src_data,
    input wire dest_clk,output reg [WIDTH-1:0] dest_data=0
);
    reg send=0;
    wire received,request;wire [WIDTH-1:0] value;
    always @(posedge src_clk)begin
        if(!send&&!received)send<=1;
        else if(send&&received)send<=0;
    end
    xpm_cdc_handshake #(.DEST_EXT_HSK(0),.DEST_SYNC_FF(3),.SRC_SYNC_FF(3),
        .WIDTH(WIDTH),.INIT_SYNC_FF(1),.SIM_ASSERT_CHK(1)) snapshot_i(
        .src_clk(src_clk),.src_in(src_data),.src_send(send),.src_rcv(received),
        .dest_clk(dest_clk),.dest_out(value),.dest_req(request),.dest_ack(1'b0));
    always @(posedge dest_clk)if(request)dest_data<=value;
endmodule
`default_nettype wire
