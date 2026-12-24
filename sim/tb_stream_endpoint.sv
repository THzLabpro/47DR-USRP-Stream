`timescale 1ns/1ps
module tb_stream_endpoint;
    reg clk=0;always #1.6 clk=~clk;
    reg rst=1,arm=1,hvalid=0,valid=0,last=0,error=0;
    reg [31:0] source_ip=32'h7f000001,keep=32'hffffffff;
    reg [15:0] source_port=19102,length=32;
    reg [255:0] data=0;
    wire hready,ready,sv,sl;wire [255:0] sd;wire [31:0] sk;
    reg sr=1,credit_valid=0,rx_stream_valid=0;
    wire cr,rr,thv,tv,tl,active,force_credit,stop_request,tx_idle;
    wire [31:0] dest_ip,tk,malformed;wire [15:0] dest_port,tx_length;wire [255:0] td;
    reg thr=0,tr=0;
    stream_udp_endpoint dut(
        .clk(clk),.rst(rst),.arm(arm),.rx_data_enable(1'b1),.tx_idle(tx_idle),
        .rx_hdr_valid(hvalid),.rx_hdr_ready(hready),
        .rx_src_ip(source_ip),.rx_src_port(source_port),.rx_length(length),
        .rx_data(data),.rx_keep(keep),.rx_valid(valid),.rx_ready(ready),.rx_last(last),.rx_error(error),
        .tx_stream_data(sd),.tx_stream_keep(sk),.tx_stream_valid(sv),.tx_stream_ready(sr),.tx_stream_last(sl),
        .rx_stream_data(256'h2222),.rx_stream_keep(32'hffffffff),.rx_stream_valid(rx_stream_valid),
        .rx_stream_ready(rr),.rx_stream_last(1'b1),.credit_data(256'h3333),.credit_keep(32'hffff),
        .credit_valid(credit_valid),.credit_ready(cr),.credit_last(1'b1),
        .tx_hdr_valid(thv),.tx_hdr_ready(thr),.tx_dst_ip(dest_ip),.tx_dst_port(dest_port),.tx_length(tx_length),
        .tx_data(td),.tx_keep(tk),.tx_valid(tv),.tx_ready(tr),.tx_last(tl),
        .session_active(active),.force_credit(force_credit),.stop_request(stop_request),.malformed_cnt(malformed));
    integer forwarded=0,credits=0,stops=0;
    always @(posedge clk)if(!rst)begin
        if(sv&&sr)forwarded<=forwarded+1;
        if(force_credit)credits<=credits+1;
        if(stop_request)stops<=stops+1;
    end
    function [255:0] header(input [7:0] typ,input [15:0] samples);
        header={64'd1,64'd0,64'd0,samples,16'd0,typ,8'd1,16'h4753};
    endfunction
    task metadata(input [15:0] bytes);
        begin
            @(negedge clk);length=bytes;hvalid=1;
            do @(posedge clk);while(!hready);@(negedge clk);hvalid=0;
        end
    endtask
    task beat(input [255:0] value,input bit finish);
        begin
            @(negedge clk);data=value;last=finish;valid=1;
            do @(posedge clk);while(!ready);@(negedge clk);valid=0;
        end
    endtask
    initial begin
        repeat(5)@(negedge clk);rst=0;
        metadata(32);beat(header(4,0),1);repeat(2)@(negedge clk);
        if(!active||credits!=1)$fatal(1,"HELLO");
        metadata(64);beat(header(1,8),0);beat(256'h1234,1);
        if(forwarded!=2)$fatal(1,"TX forwarding");
        source_port=19103;metadata(32);beat(header(4,0),1);
        if(!active||credits!=1)$fatal(1,"peer ownership");
        source_port=19102;metadata(32);beat(header(4,0),1);repeat(2)@(negedge clk);
        if(credits!=2)$fatal(1,"idempotent HELLO");
        source_port=19103;metadata(32);beat(header(5,0),1);repeat(2)@(negedge clk);
        if(!active||stops!=0)$fatal(1,"foreign STOP cleared peer");
        source_port=19102;
        credit_valid=1;rx_stream_valid=1;wait(thv);
        repeat(4)begin @(negedge clk);if(!thv||tx_length!=48||dest_port!=19102||dest_ip!=32'h7f000001)$fatal(1,"credit header hold");end
        thr=1;@(negedge clk);thr=0;
        repeat(3)begin @(negedge clk);if(!tv||td!=256'h3333||cr||rr)$fatal(1,"payload hold");end
        tr=1;@(negedge clk);credit_valid=0;
        wait(thv);if(tx_length!=8192)$fatal(1,"RX arbitration");
        thr=1;@(negedge clk);thr=0;
        tr=1;@(negedge clk);rx_stream_valid=0;
        metadata(32);beat(header(5,0),1);repeat(3)@(negedge clk);
        if(active||stops!=1||malformed!=2||!tx_idle)$fatal(1,"STOP or malformed accounting");
        $display("ENDPOINT_TEST_PASS hello=2 foreign_peer_rejected=1 tx_beats=2 credit_fairness=1 stop=1");$finish;
    end
    initial begin #100000;$fatal(1,"endpoint timeout");end
endmodule
