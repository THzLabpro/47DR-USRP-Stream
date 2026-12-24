`timescale 1ns/1ps
`default_nettype none
// 128 slots x 8192 B = 1 MiB. Each slot holds 255 payload beats and one unused beat.
// Source cannot be paused. Capacity is reserved at packet start, entire packets drop.
module stream_rx_packet_fifo #(parameter PACKET_SLOTS=128)(
    input wire clk,input wire rst,
    input wire [255:0] s_data,input wire s_valid,input wire [2:0] status_flags,
    output wire [255:0] m_data,output wire [31:0] m_keep,
    output wire m_valid,input wire m_ready,output wire m_last,
    output reg [31:0] overflow_cnt=0,output wire [$clog2(PACKET_SLOTS):0] occupied_packets,
    output reg [63:0] source_samples=0
);
    localparam AW=$clog2(PACKET_SLOTS);
    (* ram_style="ultra" *) reg [255:0] memory[0:PACKET_SLOTS*256-1];
    (* ram_style="distributed" *) reg [63:0] sample_meta[0:PACKET_SLOTS-1];
    (* ram_style="distributed" *) reg [63:0] packet_meta[0:PACKET_SLOTS-1];
    reg [AW:0] committed=0,released=0;
    reg [7:0] write_beat=0,read_beat=0;
    reg dropping=0;
    reg [63:0] packet_seq=0;
    wire full=occupied_packets==PACKET_SLOTS;
    assign occupied_packets=committed-released;
    wire do_drop=write_beat==0?full:dropping;
    always @(posedge clk)begin
        if(rst)begin committed<=0;write_beat<=0;dropping<=0;packet_seq<=0;
            source_samples<=0;overflow_cnt<=0;end
        else if(s_valid)begin
            source_samples<=source_samples+8;
            if(write_beat==0)begin
                dropping<=full;
                if(full)overflow_cnt<=overflow_cnt+1'b1;
                else begin
                    sample_meta[committed[AW-1:0]]<=source_samples;
                    packet_meta[committed[AW-1:0]]<=packet_seq;
                end
            end
            if(!do_drop)memory[{committed[AW-1:0],write_beat}]<=s_data;
            if(write_beat==254)begin
                write_beat<=0;packet_seq<=packet_seq+1'b1;
                if(!dropping)committed<=committed+1'b1;
            end else write_beat<=write_beat+1'b1;
        end
    end
    localparam IDLE=0,HEADER=1,DATA=2,DRAIN=3;
    reg [1:0] state=IDLE;
    reg [255:0] data_reg=0,header_reg=0;
    reg valid_reg=0,last_reg=0;
    assign m_data=state==HEADER?header_reg:data_reg;
    assign m_valid=state==HEADER||valid_reg;
    assign m_keep=32'hffffffff;
    assign m_last=state!=HEADER&&last_reg;
    always @(posedge clk)begin
        if(rst)begin state<=IDLE;released<=0;read_beat<=0;valid_reg<=0;last_reg<=0;end
        else begin
            if(valid_reg&&m_ready)begin
                valid_reg<=0;
                if(last_reg)begin released<=released+1'b1;state<=IDLE;end
            end
            case(state)
                IDLE:if(committed!=released)begin
                    header_reg<={{53'd0,status_flags,8'd1},sample_meta[released[AW-1:0]],
                        packet_meta[released[AW-1:0]],16'd2040,16'd0,8'd2,8'd1,16'h4753};
                    state<=HEADER;read_beat<=0;
                end
                HEADER:if(m_ready)state<=DATA;
                DATA:if(!valid_reg||m_ready)begin
                    data_reg<=memory[{released[AW-1:0],read_beat}];
                    valid_reg<=1;last_reg<=read_beat==254;read_beat<=read_beat+1'b1;
                    if(read_beat==254)state<=DRAIN;
                end
                DRAIN:begin end
            endcase
        end
    end
endmodule
`default_nettype wire
