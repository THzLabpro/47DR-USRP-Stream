`timescale 1ns/1ps
`default_nettype none
// Independent I/Q valid signals are joined in order. Overflow stops the pair
// until explicit clear, so a lost component never silently shifts all samples.
module stream_iq_pair(
    input wire clk,input wire rst,input wire enable,input wire clear,
    input wire [127:0] i_data,q_data,input wire i_valid,q_valid,
    output wire [255:0] m_data,output wire m_valid,
    output reg fault=0,output reg [31:0] errors=0
);
    wire i_ready,q_ready,iv,qv;wire [127:0] id,qd;
    wire flush=rst||!enable||clear||fault;
    stream_fifo #(.WIDTH(128),.DEPTH(16)) ififo(.clk(clk),.rst(flush),
        .s_data(i_data),.s_valid(i_valid&&enable&&!fault),.s_ready(i_ready),
        .m_data(id),.m_valid(iv),.m_ready(qv),.level());
    stream_fifo #(.WIDTH(128),.DEPTH(16)) qfifo(.clk(clk),.rst(flush),
        .s_data(q_data),.s_valid(q_valid&&enable&&!fault),.s_ready(q_ready),
        .m_data(qd),.m_valid(qv),.m_ready(iv),.level());
    assign m_valid=iv&&qv&&enable&&!fault;
    genvar n;
    generate for(n=0;n<8;n=n+1)begin
        assign m_data[n*32+:16]={id[n*16+2+:14],2'b00};
        assign m_data[n*32+16+:16]={qd[n*16+2+:14],2'b00};
    end endgenerate
    always @(posedge clk)begin
        if(rst||clear)begin fault<=0;errors<=0;end
        else if(enable&&!fault&&((i_valid&&!i_ready)||(q_valid&&!q_ready)))begin
            fault<=1;errors<=errors+1'b1;
        end
    end
endmodule
`default_nettype wire
