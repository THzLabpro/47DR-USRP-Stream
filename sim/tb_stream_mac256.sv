`timescale 1ns/1ps
module tb_stream_mac256;
    reg clk=0,rst=1;always #1.6 clk=~clk;
    reg hdr_valid=0;wire hdr_ready;reg [15:0] port=9102,length=32;
    reg [255:0] data=0;reg [31:0] keep=32'hffffffff;reg valid=0,last=0;wire ready;
    wire [255:0] frame_data;wire [31:0] frame_keep;wire frame_valid,frame_ready,frame_last,frame_error;
    reg [2:0] fault=0;integer frame_beat=0;
    wire [255:0] corrupted=frame_data^((fault==1&&frame_beat==0)?(256'd1<<176):
        (fault==2&&frame_beat==1)?(256'd1<<64):(fault==3&&frame_beat==1)?(256'd1<<48):
        (fault==4&&frame_beat==0)?(256'd1<<160):
        (fault==5&&frame_beat==1)?(256'he18d<<64):256'd0);
    always @(posedge clk)if(rst)frame_beat<=0;else if(frame_valid&&frame_ready)
        frame_beat<=frame_last?0:frame_beat+1;
    stream_mac_udp256_tx tx(.clk(clk),.rst(rst),.peer_valid(1'b1),.peer_ip(32'hc0a82a02),.peer_mac(48'h024741000002),
        .static_enable(1'b0),.static_ip(32'd0),.static_mac(48'd0),.hdr_valid(hdr_valid),.hdr_ready(hdr_ready),
        .dst_ip(32'hc0a82a02),.dst_port(port),.length(length),.s_data(data),.s_keep(keep),.s_valid(valid),.s_ready(ready),.s_last(last),
        .m_data(frame_data),.m_keep(frame_keep),.m_valid(frame_valid),.m_ready(frame_ready),.m_last(frame_last),.m_error(frame_error));
    wire meta_valid,meta_ready;wire [31:0] src_ip;wire [15:0] src_port,rx_length;
    wire [255:0] payload,legacy_data;wire [31:0] payload_keep,legacy_keep;
    wire payload_valid,payload_last,payload_error,legacy_valid,legacy_last,legacy_error;
    reg output_ready=0,legacy_stall=0;wire peer_valid;wire [31:0] peer_ip,malformed;wire [47:0] peer_mac;
    stream_mac_udp256_rx rx(.clk(clk),.rst(rst),.clear_peer(1'b0),.fast_enable(1'b1),.s_data(corrupted),.s_keep(frame_keep),
        .s_valid(frame_valid),.s_ready(frame_ready),.s_last(frame_last),.s_error(frame_error),
        .legacy_data(legacy_data),.legacy_keep(legacy_keep),.legacy_valid(legacy_valid),.legacy_ready(output_ready&&!legacy_stall),.legacy_last(legacy_last),.legacy_error(legacy_error),
        .hdr_valid(meta_valid),.hdr_ready(meta_ready),.src_ip(src_ip),.src_port(src_port),.length(rx_length),
        .m_data(payload),.m_keep(payload_keep),.m_valid(payload_valid),.m_ready(output_ready),.m_last(payload_last),.m_error(payload_error),
        .peer_valid(peer_valid),.peer_ip(peer_ip),.peer_mac(peer_mac),.malformed_cnt(malformed));
    assign meta_ready=output_ready;
    reg [31:0] random_state=32'h47abc202;
    always @(negedge clk)begin
        random_state={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
        output_ready=random_state[0]|random_state[2];
    end
    function [255:0] pattern(input integer beat);
        integer lane;begin for(lane=0;lane<4;lane=lane+1)pattern[lane*64+:64]=beat*4+lane;end
    endfunction
    function [255:0] byte_mask(input [31:0] enables);
        integer lane;begin for(lane=0;lane<32;lane=lane+1)byte_mask[lane*8+:8]={8{enables[lane]}};end
    endfunction
    integer packets=0,beats=0,current=0,expected_beats=1,legacy_packets=0,legacy_beats=0,tx_accept_count=0;
    integer expected_length=32;reg [31:0] expected_last_keep=32'hffffffff;
    reg [255:0] expected_first=0;
    reg [255:0] raw_reference[0:511];reg [31:0] raw_keeps[0:511];integer saved_raw=0;
    always @(posedge clk)begin
        if(!rst&&valid&&ready)tx_accept_count<=tx_accept_count+1;
        if(!rst&&frame_valid&&frame_ready&&port==9100)begin raw_reference[saved_raw]<=corrupted;raw_keeps[saved_raw]<=frame_keep;saved_raw<=saved_raw+1;end
        if(!rst&&meta_valid&&meta_ready)begin
            if(src_ip!=32'hc0a82a02||src_port!=9102||rx_length!=expected_length)$fatal(1,"wide metadata");
            current<=0;
        end
        if(!rst&&payload_valid&&output_ready)begin
            if(payload_keep!=(current==expected_beats-1?expected_last_keep:32'hffffffff)||payload_error||
                (payload&byte_mask(payload_keep))!==((current==0?expected_first:pattern(current))&byte_mask(payload_keep)))
                $fatal(1,"wide payload mismatch beat=%0d",current);
            if(payload_last!=(current==expected_beats-1))$fatal(1,"wide final beat");
            current<=current+1;beats<=beats+1;if(payload_last)packets<=packets+1;
        end
        if(!rst&&legacy_valid&&output_ready&&!legacy_stall)begin
            if(legacy_data!==raw_reference[legacy_beats]||legacy_keep!=raw_keeps[legacy_beats]||legacy_error)$fatal(1,"legacy frame modified");
            legacy_beats<=legacy_beats+1;if(legacy_last)legacy_packets<=legacy_packets+1;
        end
    end
    task send(input integer n,input [7:0] typ,input [2:0] inject,input [15:0] destination,input integer tail_bytes=32);
        integer i;reg [255:0] first;integer accept_before;
        begin
            fault=inject;port=destination;length=(n-1)*32+tail_bytes;
            first=0;first[15:0]=16'h4753;first[23:16]=1;first[31:24]=typ;first[63:48]=typ==3?0:(n-1)*8;first[199:192]=1;
            expected_first=first;expected_beats=n;expected_length=length;
            expected_last_keep=32'hffffffff>>(32-tail_bytes);
            hdr_valid=1;@(posedge clk);while(!hdr_ready)@(posedge clk);@(negedge clk);hdr_valid=0;
            for(i=0;i<n;i=i+1)begin
                data=i==0?first:pattern(i);valid=1;last=i==n-1;keep=last?expected_last_keep:32'hffffffff;
                accept_before=tx_accept_count;
                while(tx_accept_count==accept_before)@(negedge clk);
                valid=0;
            end
            wait(frame_beat==0);repeat(20)@(negedge clk);keep=32'hffffffff;
        end
    endtask
    initial begin
        repeat(64)@(negedge clk);rst=0;
        send(1,4,0,9102);wait(packets==1);
        if(!peer_valid||peer_ip!=32'hc0a82a02||peer_mac!=48'h024741000002)$fatal(1,"peer learning");
        send(256,1,0,9102);wait(packets==2);
        send(1,4,1,9102);send(1,4,2,9102);send(1,4,3,9102);send(1,4,4,9102);
        if(malformed!=4||packets!=2)$fatal(1,"wide fault rejection count=%0d",malformed);
        legacy_stall=1;send(3,1,0,9100);send(2,1,0,9102);wait(packets==3);
        legacy_stall=0;wait(legacy_packets==1);
        if(legacy_beats!=5)$fatal(1,"legacy byte preservation");
        send(2,4,5,9102);wait(malformed==5);
        if(malformed!=5||packets!=3)$fatal(1,"nonzero UDP checksum was not rejected");
        send(2,3,0,9102,16);wait(packets==4);
        if(malformed!=5)$fatal(1,"48-byte credit rejected");
        send(289,1,0,9102);
        wait(malformed==6);
        if(malformed!=6||packets!=4)$fatal(1,"289-beat frame was not rejected");
        $display("MAC256_TEST_PASS fast_packets=4 payload_bytes=8304 legacy_frames=1 invalid_nonzero_udp_checksum=1 partial_credit_48=1 malformed_rejected=6");$finish;
    end
    initial begin #1000000;$fatal(1,"MAC256 timeout packets=%0d malformed=%0d",packets,malformed);end
endmodule
