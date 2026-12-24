`timescale 1ns/1ps
module tb_stream_iq_pair;
    reg clk=0,rst=1,enable=0,clear=0;always #4 clk=~clk;
    reg [127:0] id=0,qd=0;reg iv=0,qv=0;
    wire [255:0] data;wire valid,fault;wire [31:0] errors;
    stream_iq_pair dut(.clk(clk),.rst(rst),.enable(enable),.clear(clear),
        .i_data(id),.q_data(qd),.i_valid(iv),.q_valid(qv),
        .m_data(data),.m_valid(valid),.fault(fault),.errors(errors));
    function [127:0] vector(input integer token,input integer negative);
        integer j;reg signed [15:0] value;
        begin for(j=0;j<8;j=j+1)begin
            value=(token*8+j)*4;vector[j*16+:16]=negative?-value:value;
        end end
    endfunction
    integer count=0;
    always @(posedge clk)if(!rst&&valid)begin
        for(integer j=0;j<8;j=j+1)begin
            if($signed(data[j*32+:16])!=(count*8+j)*4||
               $signed(data[j*32+16+:16])!=-(count*8+j)*4)$fatal(1,"I/Q alignment token=%0d",count);
        end
        count<=count+1;
    end
    integer n;
    initial begin
        repeat(5)@(negedge clk);rst=0;enable=1;
        for(n=0;n<53;n=n+1)begin
            id=vector(n,0);qd=vector(n-3,1);iv=n<50;qv=n>=3;@(negedge clk);
        end
        iv=0;qv=0;repeat(10)@(negedge clk);
        if(count!=50||errors||fault)$fatal(1,"I/Q skew recovery");
        iv=1;repeat(30)@(negedge clk);iv=0;
        if(!fault||errors!=1)$fatal(1,"I/Q overflow must halt once");
        qv=1;repeat(25)@(negedge clk);qv=0;
        if(count!=50)$fatal(1,"I/Q fault leaked shifted data");
        enable=0;repeat(3)@(negedge clk);
        if(errors!=1)$fatal(1,"I/Q diagnostic lost on stop");
        clear=1;@(negedge clk);clear=0;enable=1;
        for(n=50;n<60;n=n+1)begin id=vector(n,0);qd=vector(n,1);iv=1;qv=1;@(negedge clk);end
        iv=0;qv=0;repeat(10)@(negedge clk);
        if(count!=60||fault||errors)$fatal(1,"I/Q clear recovery");
        $display("IQ_PAIR_TEST_PASS joined_vectors=60 skew_cycles=3 overflow_halt=1 clear_recovery=1");$finish;
    end
    initial begin #10000;$fatal(1,"I/Q timeout");end
endmodule
