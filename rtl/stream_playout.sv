`timescale 1ns/1ps
`default_nettype none
// One vector per DAC AXIS handshake. Empty input emits a zero vector.
module stream_playout(
    input wire clk,input wire rst,input wire running,
    input wire [255:0] s_data,input wire s_valid,output wire s_ready,
    output reg [255:0] m_data=0,output reg m_valid=0,input wire m_ready,
    output reg [63:0] sample_seq=0,output reg [31:0] underflow_cnt=0,
    output reg [63:0] zero_samples=0
);
    reg starved=0,active=0,data_zero=0;
    assign s_ready=running&&(!m_valid||m_ready);
    always @(posedge clk)begin
        if(rst)begin m_data<=0;m_valid<=0;sample_seq<=0;underflow_cnt<=0;zero_samples<=0;starved<=0;active<=0;data_zero<=0;end
        else begin
            if(!running)active<=0;
            else if(s_valid&&s_ready)active<=1;
            if(m_valid&&m_ready)begin
                sample_seq<=sample_seq+8;
                if(data_zero)begin
                    if(!starved)underflow_cnt<=underflow_cnt+1'b1;
                    zero_samples<=zero_samples+8;
                end
                starved<=data_zero;
            end
            if(!m_valid||m_ready)begin
                m_valid<=running&&(active||s_valid);
                if(running&&(active||s_valid))begin
                    m_data<=s_valid?s_data:256'd0;
                    data_zero<=!s_valid;
                end else m_data<=0;
            end
        end
    end
endmodule
`default_nettype wire
