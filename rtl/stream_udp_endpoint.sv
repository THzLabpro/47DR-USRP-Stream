`timescale 1ns/1ps
`default_nettype none
// UDP payload endpoint, independent of the 64/256-bit transport implementation.
// HELLO is idempotent. A live peer owns the session until STOP or control reset.
module stream_udp_endpoint(
    input wire clk,input wire rst,input wire arm,
    input wire rx_data_enable=1'b1,
    input wire rx_hdr_valid,output wire rx_hdr_ready,
    input wire [31:0] rx_src_ip,input wire [15:0] rx_src_port,input wire [15:0] rx_length,
    input wire [255:0] rx_data,input wire [31:0] rx_keep,input wire rx_valid,
    output wire rx_ready,input wire rx_last,input wire rx_error,
    output wire [255:0] tx_stream_data,output wire [31:0] tx_stream_keep,
    output wire tx_stream_valid,input wire tx_stream_ready,output wire tx_stream_last,
    input wire [255:0] rx_stream_data,input wire [31:0] rx_stream_keep,
    input wire rx_stream_valid,output wire rx_stream_ready,input wire rx_stream_last,
    input wire [255:0] credit_data,input wire [31:0] credit_keep,
    input wire credit_valid,output wire credit_ready,input wire credit_last,
    output wire tx_hdr_valid,input wire tx_hdr_ready,
    output wire [31:0] tx_dst_ip,output wire [15:0] tx_dst_port,output wire [15:0] tx_length,
    output wire [255:0] tx_data,output wire [31:0] tx_keep,output wire tx_valid,
    input wire tx_ready,output wire tx_last,output wire tx_idle,
    output reg session_active=0,output reg force_credit=0,output reg stop_request=0,
    output reg [31:0] malformed_cnt=0
);
    localparam WAIT_META=0,FIRST=1,FORWARD=2,DROP=3,CHECK_FIRST=4,SEND_FIRST=5;
    reg [2:0] state=WAIT_META;
    reg [255:0] first_data=0;reg [31:0] first_keep=0;
    reg first_last=0,first_error=0;
    reg first_peer_ok=0;
    reg [31:0] source_ip=0,peer_ip=0;
    reg [15:0] source_port=0,source_length=0,peer_port=0;
    wire peer_match=session_active&&source_ip==peer_ip&&source_port==peer_port;
    wire common=first_data[15:0]==16'h4753&&first_data[23:16]==1&&first_data[47:32]==0;
    wire hello=common&&first_data[31:24]==4&&first_last&&first_keep==32'hffffffff&&source_length==32&&!first_error;
    wire stop=common&&first_data[31:24]==5&&first_last&&first_keep==32'hffffffff&&source_length==32&&!first_error;
    wire data_header=common&&first_data[31:24]==1&&!first_last&&first_keep==32'hffffffff&&
        first_data[63:48]!=0&&first_data[63:48]<=2040&&first_data[50:48]==0&&
        source_length==32+{first_data[63:48],2'b00}&&first_data[199:192]==1&&!first_error;
    assign rx_hdr_ready=state==WAIT_META;
    // Register the protocol header before validation. This removes the data-to-
    // ready combinational path back to the MAC packet memory read enable.
    assign tx_stream_data=state==SEND_FIRST?first_data:rx_data;
    assign tx_stream_keep=state==SEND_FIRST?first_keep:rx_keep;
    assign tx_stream_last=state==SEND_FIRST?first_last:rx_last;
    assign tx_stream_valid=first_peer_ok&&((state==SEND_FIRST)||(state==FORWARD&&rx_valid));
    assign rx_ready=state==FIRST||state==DROP||(state==FORWARD&&tx_stream_ready);
    always @(posedge clk)begin
        force_credit<=0;stop_request<=0;
        if(rst)begin state<=WAIT_META;session_active<=0;malformed_cnt<=0;
            peer_ip<=0;peer_port<=0;source_ip<=0;source_port<=0;source_length<=0;end
        else begin
            if(!arm)session_active<=0;
            case(state)
                WAIT_META:if(rx_hdr_valid)begin source_ip<=rx_src_ip;source_port<=rx_src_port;source_length<=rx_length;state<=FIRST;end
                FIRST:if(rx_valid)begin
                    first_data<=rx_data;first_keep<=rx_keep;first_last<=rx_last;first_error<=rx_error;
                    state<=CHECK_FIRST;
                end
                CHECK_FIRST:begin
                    first_peer_ok<=peer_match;
                    if(hello&&arm&&(!session_active||peer_match))begin
                        peer_ip<=source_ip;peer_port<=source_port;session_active<=1;force_credit<=1;
                    end else if(stop&&peer_match)begin session_active<=0;stop_request<=1;end
                    else if(data_header&&arm&&rx_data_enable&&peer_match)begin end
                    else malformed_cnt<=malformed_cnt+1'b1;
                    state<=data_header&&arm&&rx_data_enable&&peer_match?SEND_FIRST:(first_last?WAIT_META:DROP);
                end
                // Once admitted, complete the datagram across STOP so the
                // downstream packet parser receives its final beat.
                SEND_FIRST:if(tx_stream_ready)state<=FORWARD;
                FORWARD:if(rx_valid&&rx_ready&&rx_last)state<=WAIT_META;
                DROP:if(rx_valid&&rx_last)state<=WAIT_META;
            endcase
        end
    end
    // Round-robin packet arbitration prevents a continuous RX stream starving credit.
    localparam TX_IDLE=0,TX_HEADER=1,TX_PAYLOAD=2;
    reg [1:0] tx_state=TX_IDLE;
    reg select_credit=0,last_credit=0,pad_payload=0;
    reg [15:0] tx_bytes_left=0;
    reg [10:0] empty_cycles=0;
    reg [31:0] dest_ip=0;reg [15:0] dest_port=0;
    assign tx_hdr_valid=tx_state==TX_HEADER;
    assign tx_dst_ip=dest_ip;assign tx_dst_port=dest_port;
    assign tx_length=select_credit?16'd48:16'd8192;
    wire source_valid=select_credit?credit_valid:rx_stream_valid;
    wire source_last=select_credit?credit_last:rx_stream_last;
    wire [255:0] source_data=select_credit?credit_data:rx_stream_data;
    wire [31:0] source_keep=select_credit?credit_keep:rx_stream_keep;
    wire [5:0] tx_beat_bytes=tx_bytes_left>=32?6'd32:tx_bytes_left[5:0];
    assign tx_data=pad_payload?256'd0:source_data;
    assign tx_keep=pad_payload?(32'hffffffff>>(32-tx_beat_bytes)):source_keep;
    assign tx_valid=tx_state==TX_PAYLOAD&&(pad_payload||source_valid);
    assign tx_last=tx_state==TX_PAYLOAD&&tx_bytes_left<=32;
    assign credit_ready=tx_state==TX_PAYLOAD&&select_credit&&!pad_payload&&tx_ready;
    assign rx_stream_ready=tx_state==TX_PAYLOAD&&!select_credit&&!pad_payload&&tx_ready;
    assign tx_idle=tx_state==TX_IDLE;
    always @(posedge clk)begin
        if(rst)begin
            tx_state<=TX_IDLE;select_credit<=0;last_credit<=0;dest_ip<=0;dest_port<=0;
            pad_payload<=0;tx_bytes_left<=0;empty_cycles<=0;
        end
        else case(tx_state)
            TX_IDLE:if(arm&&session_active&&(credit_valid||rx_stream_valid))begin
                select_credit<=credit_valid&&(!rx_stream_valid||!last_credit);
                dest_ip<=peer_ip;dest_port<=peer_port;tx_state<=TX_HEADER;
                pad_payload<=0;empty_cycles<=0;
            end
            TX_HEADER:begin
                // A simultaneous ready is a handshake, so it wins shutdown.
                if(tx_hdr_ready)begin
                    tx_bytes_left<=select_credit?16'd48:16'd8192;
                    empty_cycles<=0;pad_payload<=0;tx_state<=TX_PAYLOAD;
                end else if(!session_active||!arm)tx_state<=TX_IDLE;
            end
            TX_PAYLOAD:begin
                if(!pad_payload&&tx_ready&&!source_valid)begin
                    if(empty_cycles==11'd1023)pad_payload<=1;
                    else empty_cycles<=empty_cycles+1'b1;
                end else if(tx_ready&&tx_valid)begin
                    empty_cycles<=0;
                    if(tx_bytes_left<=32)begin
                        last_credit<=select_credit;tx_state<=TX_IDLE;pad_payload<=0;tx_bytes_left<=0;
                    end else begin
                        tx_bytes_left<=tx_bytes_left-32;
                        if(!pad_payload&&source_last)pad_payload<=1;
                    end
                end
            end
            default:tx_state<=TX_IDLE;
        endcase
    end
endmodule
`default_nettype wire
