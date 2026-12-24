`timescale 1ns/1ps
`default_nettype none
// mode changes require reset while stopped. 0/1/2/3 select divide/multiply 1/2/4/8.
module stream_rate_chain #(parameter INTERPOLATE=0)(
    input wire clk,input wire rst,input wire [1:0] mode,
    input wire [255:0] s_data,input wire s_valid,output wire s_ready,
    output wire [255:0] m_data,output wire m_valid,input wire m_ready
);
    wire [255:0] data[0:3];wire valid[0:3],ready[0:3];
    assign data[0]=s_data;assign valid[0]=s_valid;
    assign s_ready=mode==0?m_ready:ready[0];
    assign m_data=data[mode];assign m_valid=valid[mode];
    genvar stage;
    generate for(stage=0;stage<3;stage=stage+1)begin:filter_stage
        stream_halfband #(.INTERPOLATE(INTERPOLATE)) filter_i(
            .clk(clk),.rst(rst),.s_data(data[stage]),.s_valid(valid[stage]&&(mode>stage)),
            .s_ready(ready[stage]),.m_data(data[stage+1]),.m_valid(valid[stage+1]),
            .m_ready(mode==stage+1?m_ready:ready[stage+1]));
    end endgenerate
    assign ready[3]=m_ready;
endmodule
`default_nettype wire
