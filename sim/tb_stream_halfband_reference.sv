`timescale 1ns/1ps
module halfband_reference_case #(parameter INTERPOLATE=0)(output reg done=0);
    reg clk=0,rst=1;always #3 clk=~clk;
    integer sent=0,received=0;
    reg [255:0] data;wire ready;wire [255:0] output_data;wire valid;
    reg sink_ready=0;reg [31:0] random_state=32'h47abc012;
    stream_halfband #(.INTERPOLATE(INTERPOLATE)) dut(.clk(clk),.rst(rst),
        .s_data(data),.s_valid(sent<64),.s_ready(ready),
        .m_data(output_data),.m_valid(valid),.m_ready(sink_ready));
    integer input_i[0:511],input_q[0:511],golden_i[0:1023],golden_q[0:1023];
    integer coeff[0:14];integer n,k,source_index,out_index;
    longint signed sum_i,sum_q;
    function integer quant(input longint signed value);
        longint signed scaled;
        begin
            scaled=(value+(INTERPOLATE?512:1024))>>>(INTERPOLATE?10:11);
            if(scaled>32764)quant=32764;
            else if(scaled< -32768)quant=-32768;
            else quant=(scaled>>>2)*4;
        end
    endfunction
    always @*begin
        data=0;
        if(sent<64)for(integer j=0;j<8;j=j+1)begin
            data[j*32+:16]=input_i[sent*8+j];data[j*32+16+:16]=input_q[sent*8+j];
        end
    end
    always @(negedge clk)begin
        random_state={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
        sink_ready=random_state[0]|random_state[2];
    end
    always @(posedge clk)if(!rst)begin
        if(sent<64&&ready)sent<=sent+1;
        if(valid&&sink_ready)begin
            for(integer j=0;j<8;j=j+1)begin
                if($signed(output_data[j*32+:16])!=golden_i[received*8+j]||
                   $signed(output_data[j*32+16+:16])!=golden_q[received*8+j])
                    $fatal(1,"halfband convolution mode=%0d sample=%0d",INTERPOLATE,received*8+j);
            end
            received<=received+1;
            if(received==(INTERPOLATE?127:31))done<=1;
        end
    end
    initial begin
        for(n=0;n<15;n=n+1)coeff[n]=0;
        coeff[0]=-3;coeff[2]=25;coeff[4]=-112;coeff[6]=602;coeff[7]=1024;
        coeff[8]=602;coeff[10]=-112;coeff[12]=25;coeff[14]=-3;
        for(n=0;n<512;n=n+1)begin
            input_i[n]=((n*37)%2048-1024)*4;input_q[n]=((n*73)%1024-512)*4;
        end
        out_index=0;
        for(n=0;n<(INTERPOLATE?1024:512);n=n+1)begin
            sum_i=0;sum_q=0;
            for(k=0;k<15;k=k+1)if(n>=k&&(!INTERPOLATE||(n-k)%2==0))begin
                source_index=INTERPOLATE?(n-k)/2:n-k;
                sum_i=sum_i+input_i[source_index]*coeff[k];sum_q=sum_q+input_q[source_index]*coeff[k];
            end
            if(INTERPOLATE||n%2==1)begin
                golden_i[out_index]=quant(sum_i);golden_q[out_index]=quant(sum_q);out_index=out_index+1;
            end
        end
        repeat(6)@(negedge clk);rst=0;
    end
endmodule
module tb_stream_halfband_reference;
    wire decimated,interpolated;
    halfband_reference_case #(.INTERPOLATE(0)) d(decimated);
    halfband_reference_case #(.INTERPOLATE(1)) i(interpolated);
    initial begin
        wait(decimated&&interpolated);
        $display("HALFBAND_REFERENCE_TEST_PASS input_samples_each=512 decimated=256 interpolated=1024 exact_fir=1 random_stalls=1");$finish;
    end
    initial begin #20000;$fatal(1,"halfband reference timeout");end
endmodule
