`timescale 1ns/1ps
`default_nettype none
// Input begins at the UDP payload. All fields and sample bytes are little-endian.
// sc16 payloads contain a multiple of eight samples per packet in RTL ABI v1.
module stream_ingress #(
    parameter [63:0] MAX_GAP_SAMPLES=64'd536870912
)(
    input wire clk,input wire rst,input wire stop_on_gap,
    input wire [255:0] s_data,input wire [31:0] s_keep,
    input wire s_valid,output wire s_ready,input wire s_last,
    output wire [255:0] m_data,output wire m_valid,input wire m_ready,output wire m_last,
    output reg [31:0] seq_err_cnt=0,output reg [31:0] malformed_cnt=0,
    output reg halted=0,output reg [63:0] expected_sample=0
);
    localparam HEADER=0,ZERO_FILL=1,PAYLOAD=2,DROP=3,HALT=4,CHECK_HEADER=5;
    reg [2:0] state=HEADER;
    reg [63:0] expected_packet=0,gap_remaining=0;
    reg [15:0] samples_left=0;
    // Keep the 64-bit sequence arithmetic off the MAC packet RAM read path.
    // Payload remains at the upstream interface while CHECK_HEADER holds ready low.
    reg [255:0] header_data=0;
    reg [31:0] header_keep=0;
    reg header_last=0;
    wire [63:0] packet_number=header_data[127:64];
    wire [63:0] sample_number=header_data[191:128];
    wire [15:0] sample_count=header_data[63:48];
    wire accepted_header=header_data[15:0]==16'h4753 && header_data[23:16]==1 &&
        header_data[31:24]==1 && header_data[47:32]==0 && sample_count!=0 &&
        sample_count<=2040 && sample_count[2:0]==0 && header_data[199:192]==1 &&
        header_keep==32'hffffffff && !header_last;
    assign s_ready=(state==HEADER||state==DROP)||(state==PAYLOAD&&m_ready);
    assign m_data=state==ZERO_FILL?256'd0:s_data;
    assign m_valid=(state==ZERO_FILL)||(state==PAYLOAD&&s_valid);
    assign m_last=state==PAYLOAD&&samples_left==8;
    always @(posedge clk) begin
        if(rst)begin state<=HEADER;expected_packet<=0;expected_sample<=0;
            seq_err_cnt<=0;malformed_cnt<=0;halted<=0;gap_remaining<=0;samples_left<=0;
            header_data<=0;header_keep<=0;header_last<=0;end
        else case(state)
            HEADER:if(s_valid)begin
                header_data<=s_data;header_keep<=s_keep;header_last<=s_last;state<=CHECK_HEADER;
            end
            CHECK_HEADER:begin
                if(!accepted_header)begin malformed_cnt<=malformed_cnt+1'b1;state<=header_last?HEADER:DROP;end
                else if(packet_number<expected_packet || sample_number<expected_sample)begin
                    seq_err_cnt<=seq_err_cnt+1'b1;state<=DROP;
                end else begin
                    expected_packet<=packet_number+1'b1;
                    expected_sample<=sample_number+sample_count;
                    samples_left<=sample_count;
                    if(packet_number!=expected_packet||sample_number!=expected_sample)begin
                        seq_err_cnt<=seq_err_cnt+((packet_number>expected_packet)?packet_number-expected_packet:1);
                        if(stop_on_gap || sample_number-expected_sample>MAX_GAP_SAMPLES ||
                           sample_number[2:0]!=expected_sample[2:0])begin state<=HALT;halted<=1;end
                        else if(sample_number!=expected_sample)begin
                            gap_remaining<=sample_number-expected_sample;state<=ZERO_FILL;
                        end else state<=PAYLOAD;
                    end else state<=PAYLOAD;
                end
            end
            ZERO_FILL:if(m_ready)begin
                gap_remaining<=gap_remaining-8;
                if(gap_remaining==8)state<=PAYLOAD;
            end
            PAYLOAD:if(s_valid&&m_ready)begin
                samples_left<=samples_left-8;
                if(s_keep!=32'hffffffff || s_last!=(samples_left==8))begin
                    malformed_cnt<=malformed_cnt+1'b1;halted<=1;state<=HALT;
                end else if(samples_left==8)state<=HEADER;
            end
            DROP:if(s_valid&&s_last)state<=HEADER;
            HALT:state<=HALT;
            default:state<=HALT;
        endcase
    end
endmodule
`default_nettype wire
