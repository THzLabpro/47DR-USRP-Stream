`timescale 1ns/1ps
`default_nettype none
// Fixed IPv4 header, no fragmentation, legal zero UDP checksum for IPv4.
module stream_mac_udp256_tx #(
    parameter [47:0] LOCAL_MAC=48'h024741000002,
    parameter [31:0] LOCAL_IP=32'hc0a82a02
)(
    input wire clk,input wire rst,
    input wire peer_valid,input wire [31:0] peer_ip,input wire [47:0] peer_mac,
    input wire static_enable,input wire [31:0] static_ip,input wire [47:0] static_mac,
    input wire hdr_valid,output wire hdr_ready,input wire [31:0] dst_ip,
    input wire [15:0] dst_port,input wire [15:0] length,
    input wire [255:0] s_data,input wire [31:0] s_keep,input wire s_valid,
    output wire s_ready,input wire s_last,
    output wire [255:0] m_data,output wire [31:0] m_keep,output wire m_valid,
    input wire m_ready,output wire m_last,output wire m_error
);
    localparam IDLE=0,HEADER=1,FIRST=2,DATA=3,TAIL=4,CALC_SUM=5,CALC_CHECKSUM=6;
    reg [2:0] state=IDLE;reg [335:0] header=0;
    reg [79:0] saved=0;reg [9:0] saved_keep=0;
    reg [16:0] checksum_length=0,checksum_ip=0;
    reg [19:0] checksum_total=0;
    localparam [19:0] CHECKSUM_BASE=20'h4500+20'h4000+20'h4011+LOCAL_IP[31:16]+LOCAL_IP[15:0];
    wire static_match=static_enable&&dst_ip==static_ip;
    wire resolved=static_match||(peer_valid&&dst_ip==peer_ip);
    wire [47:0] destination=static_match?static_mac:peer_mac;
    wire [15:0] ip_length=length+28,udp_length=length+8;
    function automatic [15:0] checksum(input [19:0] total);
        reg [16:0] folded;
        begin
            folded={1'b0,total[15:0]}+total[19:16];checksum=~(folded[15:0]+folded[16]);
        end
    endfunction
    function automatic [15:0] swap16(input [15:0] value);swap16={value[7:0],value[15:8]};endfunction
    function automatic [31:0] swap32(input [31:0] value);swap32={value[7:0],value[15:8],value[23:16],value[31:24]};endfunction
    function automatic [47:0] swap48(input [47:0] value);swap48={value[7:0],value[15:8],value[23:16],value[31:24],value[39:32],value[47:40]};endfunction
    assign hdr_ready=state==IDLE&&resolved;
    assign m_valid=state==HEADER||state==TAIL||((state==FIRST||state==DATA)&&s_valid);
    assign m_data=state==HEADER?header[255:0]:state==FIRST?{s_data[175:0],header[335:256]}:
        state==TAIL?{176'd0,saved}:{s_data[175:0],saved};
    assign m_keep=state==HEADER?32'hffffffff:state==FIRST?{s_keep[21:0],10'h3ff}:
        state==TAIL?{22'd0,saved_keep}:{s_keep[21:0],saved_keep};
    assign m_last=state==TAIL||((state==DATA||state==FIRST)&&s_last&&s_keep[31:22]==0);
    assign m_error=0;
    assign s_ready=(state==FIRST||state==DATA)&&m_ready;
    always @(posedge clk)begin
        if(rst)begin state<=IDLE;saved<=0;saved_keep<=0;header<=0;end
        else case(state)
            IDLE:if(hdr_valid&&hdr_ready)begin
                header<={16'd0,swap16(udp_length),swap16(dst_port),swap16(16'd9102),swap32(dst_ip),swap32(LOCAL_IP),
                    16'd0,16'h1140,16'h0040,16'd0,swap16(ip_length),16'h0045,
                    16'h0008,swap48(LOCAL_MAC),swap48(destination)};
                checksum_length<={1'b0,ip_length};
                checksum_ip<={1'b0,dst_ip[31:16]}+dst_ip[15:0];
                state<=CALC_SUM;
            end
            CALC_SUM:begin
                checksum_total<=({3'd0,checksum_length}+checksum_ip)+CHECKSUM_BASE;
                state<=CALC_CHECKSUM;
            end
            CALC_CHECKSUM:begin header[207:192]<=swap16(checksum(checksum_total));state<=HEADER;end
            HEADER:if(m_ready)state<=FIRST;
            FIRST,DATA:if(s_valid&&m_ready)begin
                saved<=s_data[255:176];saved_keep<=s_keep[31:22];
                if(s_last)state<=s_keep[31:22]!=0?TAIL:IDLE;
                else state<=DATA;
            end
            TAIL:if(m_ready)state<=IDLE;
        endcase
    end
endmodule
`default_nettype wire
