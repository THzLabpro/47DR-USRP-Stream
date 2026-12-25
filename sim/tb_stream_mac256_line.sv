`timescale 1ns/1ps
// No ready feedback to the line. 40 Gb/s = 16 bytes per 312.5 MHz cycle.
// 8234 frame bytes + 8 preamble + 4 FCS + 12 IFG = 8258 bytes.
module tb_stream_mac256_line;
    localparam N=96;
    reg clk=0,rst=1,valid=0,last=0;
    always #1.6 clk=~clk;
    reg [255:0] data;
    reg [31:0] keep;
    wire [255:0] raw,payload;
    wire [31:0] raw_keep,payload_keep,bad;
    wire raw_valid,raw_ready,raw_last,raw_error,overflow,bad_frame,good_frame;
    wire hdr,legacy,pvalid,plast,perror;
    wire [31:0] src;wire [15:0] port_no,length;
    axis_fifo #(.DEPTH(131072),.DATA_WIDTH(256),.KEEP_ENABLE(1),.KEEP_WIDTH(32),
        .LAST_ENABLE(1),.ID_ENABLE(0),.DEST_ENABLE(0),.USER_ENABLE(1),.USER_WIDTH(1),
        .FRAME_FIFO(1),.DROP_OVERSIZE_FRAME(1),.DROP_BAD_FRAME(1),.DROP_WHEN_FULL(1)) fifo(
        .clk(clk),.rst(rst),.s_axis_tdata(data),.s_axis_tkeep(keep),.s_axis_tvalid(valid),
        .s_axis_tlast(last),.s_axis_tid(8'd0),.s_axis_tdest(8'd0),.s_axis_tuser(1'b0),
        .m_axis_tdata(raw),.m_axis_tkeep(raw_keep),.m_axis_tvalid(raw_valid),.m_axis_tready(raw_ready),
        .m_axis_tlast(raw_last),.m_axis_tuser(raw_error),.pause_req(1'b0),
        .status_overflow(overflow),.status_bad_frame(bad_frame),.status_good_frame(good_frame));
    stream_mac_udp256_rx rx(.clk(clk),.rst(rst),.clear_peer(1'b0),.fast_enable(1'b1),
        .s_data(raw),.s_keep(raw_keep),.s_valid(raw_valid),.s_ready(raw_ready),.s_last(raw_last),.s_error(raw_error),
        .legacy_valid(legacy),.legacy_ready(1'b1),.hdr_valid(hdr),.hdr_ready(1'b1),
        .src_ip(src),.src_port(port_no),.length(length),.m_data(payload),.m_keep(payload_keep),
        .m_valid(pvalid),.m_ready(1'b1),.m_last(plast),.m_error(perror),.malformed_cnt(bad));
    function automatic [255:0] pattern(input integer pkt,input integer beat);
        integer k;
        begin
            for(k=0;k<8;k=k+1)pattern[32*k+:32]=pkt*2048+beat*8+k;
            if(beat==0)pattern={64'd1,64'(pkt*2040),64'(pkt),16'd2040,16'd0,32'h01014753};
        end
    endfunction
    integer accepted=0,headers=0,packets=0,beat=0;
    always @(posedge clk)if(!rst)begin
        if(overflow||bad_frame||bad||legacy||perror)$fatal(1,"frame lost or misclassified");
        if(good_frame)accepted<=accepted+1;
        if(hdr)begin
            if(headers!=packets||src!==32'hc0a82a01||port_no!==9102||length!==8192)$fatal(1,"metadata");
            headers<=headers+1;
        end
        if(pvalid)begin
            if(headers!=packets+1||payload!==pattern(packets,beat)||payload_keep!==32'hffffffff||plast!==(beat==255))
                $fatal(1,"packet %0d beat %0d",packets,beat);
            if(plast)begin packets<=packets+1;beat<=0;end else beat<=beat+1;
        end
    end
    integer i,j;reg [255:0] prev_word,next_word;
    initial begin
        repeat(64)@(negedge clk);rst=0;
        for(i=0;i<N;i=i+1)begin
            // Bytes in network order, low byte first. IPv4 checksum 0x457d.
            prev_word=80'h000008208e238e23022a;
            for(j=0;j<258;j=j+1)begin
                next_word=pattern(i,j-1);
                data=j==0?256'ha8c0012aa8c07d451140004000001c2000450008010000414702020000414702:
                    {next_word[175:0],prev_word[79:0]};
                if(j>0)prev_word=next_word>>176;
                valid=1;last=j==257;keep=last?32'h3ff:32'hffffffff;
                @(negedge clk);valid=0;@(negedge clk);
            end
            if(i%8==7)@(negedge clk);
        end
        wait(packets==N);repeat(600)@(negedge clk);
        if(accepted!=N||packets!=N||headers!=N||beat!=0)$fatal(1,"frame accounting");
        $display("MAC256_LINE_TEST_PASS frames=%0d bytes_per_payload=8192 line_Gbps=40 overflow=0 malformed=0",packets);
        $finish;
    end
    initial begin #250000;$fatal(1,"line timeout accepted=%0d out=%0d",accepted,packets);end
endmodule
