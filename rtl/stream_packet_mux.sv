`timescale 1ns/1ps
`default_nettype none
module stream_packet_mux(
    input wire clk,input wire rst,
    input wire [255:0] a_data,input wire [31:0] a_keep,input wire a_valid,output wire a_ready,input wire a_last,a_error,
    input wire [255:0] b_data,input wire [31:0] b_keep,input wire b_valid,output wire b_ready,input wire b_last,b_error,
    output wire [255:0] m_data,output wire [31:0] m_keep,output wire m_valid,input wire m_ready,output wire m_last,m_error
);
    reg active=0,selection=0,last_selection=1;
    wire selected=active?selection:(b_valid&&(!a_valid||!last_selection));
    assign m_data=selected?b_data:a_data;assign m_keep=selected?b_keep:a_keep;
    assign m_valid=selected?b_valid:a_valid;assign m_last=selected?b_last:a_last;
    assign m_error=selected?b_error:a_error;
    assign a_ready=!selected&&m_ready;assign b_ready=selected&&m_ready;
    always @(posedge clk)begin
        if(rst)begin active<=0;selection<=0;last_selection<=1;end
        else if(m_valid)begin
            if(!active)begin selection<=selected;active<=1;end
            if(m_ready&&m_last)begin active<=0;last_selection<=selected;end
        end
    end
endmodule
`default_nettype wire
