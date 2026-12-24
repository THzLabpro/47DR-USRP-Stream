`timescale 1ns/1ps
module tb_stream_halfband;
    reg clk=0;always #2 clk=~clk;reg rst=1;
    reg [255:0] data;reg valid=0;wire ready;
    wire [255:0] decimated,interpolated;wire dv,iv,dr;
    stream_halfband decimator(.clk(clk),.rst(rst),.s_data(data),.s_valid(valid),.s_ready(ready),
        .m_data(decimated),.m_valid(dv),.m_ready(dr));
    stream_halfband #(.INTERPOLATE(1)) interpolator(.clk(clk),.rst(rst),.s_data(decimated),
        .s_valid(dv),.s_ready(dr),.m_data(interpolated),.m_valid(iv),.m_ready(1'b1));
    integer dout=0,iout=0,lane;
    always @(posedge clk)if(!rst)begin
        if(dv&&dr)begin
            if(dout>3)for(integer j=0;j<8;j=j+1)begin
                if($signed(decimated[j*32+:16])!=4096||$signed(decimated[j*32+16+:16])!= -2048)$fatal(1,"decimator DC gain");
            end
            dout<=dout+1;
        end
        if(iv)begin
            if(iout>10)for(integer j=0;j<8;j=j+1)begin
                if($signed(interpolated[j*32+:16])!=4096||$signed(interpolated[j*32+16+:16])!= -2048)$fatal(1,"interpolator DC gain");
            end
            iout<=iout+1;
        end
    end
    integer sent;
    initial begin
        for(lane=0;lane<8;lane=lane+1)data[lane*32+:32]={16'hf800,16'h1000};
        repeat(4)@(negedge clk);rst=0;
        for(sent=0;sent<40;sent=sent+1)begin
            @(negedge clk);valid=1;@(posedge clk);while(!ready)@(posedge clk);
        end
        @(negedge clk);valid=0;repeat(20)@(posedge clk);
        if(dout!=20||iout!=40)$fatal(1,"halfband rate ratio dout=%d iout=%d",dout,iout);
        $display("HALFBAND_TEST_PASS input_beats=40 decimated_beats=20 interpolated_beats=40 dc_gain=1");$finish;
    end
    initial begin #10000;$fatal(1,"halfband timeout");end
endmodule
