`timescale 1ns/1ps
module rate_reference_case #(parameter INTERPOLATE=0,parameter MODE=0)(output reg done=0);
    localparam INPUT_SAMPLES=1024,MAX_SAMPLES=8192;
    reg clk=0,rst=1;always #2 clk=~clk;
    reg [255:0] data=0;reg valid=0;wire ready;
    wire [255:0] result;wire result_valid;reg result_ready=0;
    stream_rate_chain #(.INTERPOLATE(INTERPOLATE)) dut(.clk(clk),.rst(rst),.mode(2'(MODE)),
        .s_data(data),.s_valid(valid),.s_ready(ready),.m_data(result),.m_valid(result_valid),.m_ready(result_ready));
    integer xi[0:INPUT_SAMPLES-1],xq[0:INPUT_SAMPLES-1];
    integer gi[0:MAX_SAMPLES-1],gq[0:MAX_SAMPLES-1],ni[0:MAX_SAMPLES-1],nq[0:MAX_SAMPLES-1];
    integer coeff[0:14];integer count=INPUT_SAMPLES,sent=0,received=0;
    reg [31:0] random_state=32'h47531199+MODE+INTERPOLATE*77;
    reg held_valid=0;reg [255:0] held;
    longint signed si,sq;
    function integer quant(input longint signed value);
        longint signed v;
        begin v=(value+(INTERPOLATE?512:1024))>>>(INTERPOLATE?10:11);
            if(v>32764)quant=32764;else if(v< -32768)quant=-32768;else quant=(v>>>2)*4;
        end
    endfunction
    always @*begin
        data=0;
        if(sent<128)for(integer j=0;j<8;j=j+1)begin
            data[j*32+:16]=xi[sent*8+j];data[j*32+16+:16]=xq[sent*8+j];
        end
    end
    always @(negedge clk)result_ready=random_state[0]|random_state[3];
    always @(posedge clk)begin
        random_state<={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
        if(!rst)begin
            if(valid&&ready)begin sent<=sent+1;valid<=0;end
            else if(!valid&&sent<128)valid<=random_state[5]|random_state[7];
            if(held_valid&&(!result_valid||result!==held))$fatal(1,"rate output unstable");
            held_valid<=result_valid&&!result_ready;held<=result;
            if(result_valid&&result_ready)begin
                if(received*8>=count)$fatal(1,"rate duplicate output");
                for(integer j=0;j<8;j=j+1)begin
                    if($signed(result[j*32+:16])!=gi[received*8+j]||$signed(result[j*32+16+:16])!=gq[received*8+j])
                        $fatal(1,"rate FIR dir=%0d mode=%0d sample=%0d",INTERPOLATE,MODE,received*8+j);
                end
                received<=received+1;
                if((received+1)*8==count)begin
                    $display("RATE_CASE_TEST_PASS interpolate=%0d mode=%0d exact_samples=%0d",INTERPOLATE,MODE,count);done<=1;
                end
            end
        end
    end
    initial begin
        for(integer k=0;k<15;k=k+1)coeff[k]=0;
        coeff[0]=-3;coeff[2]=25;coeff[4]=-112;coeff[6]=602;coeff[7]=1024;
        coeff[8]=602;coeff[10]=-112;coeff[12]=25;coeff[14]=-3;
        for(integer n=0;n<INPUT_SAMPLES;n=n+1)begin
            if(n%128<32)begin xi[n]=32764;xq[n]=-32768;end
            else if(n%128<64)begin xi[n]=-32768;xq[n]=32764;end
            else begin xi[n]=((n*811)%16384-8192)*4;xq[n]=((n*1003)%16384-8192)*4;end
            gi[n]=xi[n];gq[n]=xq[n];
        end
        for(integer stage=0;stage<MODE;stage=stage+1)begin
            for(integer n=0;n<(INTERPOLATE?count*2:count);n=n+1)begin
                si=0;sq=0;
                for(integer k=0;k<15;k=k+1)if(n>=k&&(!INTERPOLATE||(n-k)%2==0))begin
                    si=si+gi[INTERPOLATE?(n-k)/2:n-k]*coeff[k];
                    sq=sq+gq[INTERPOLATE?(n-k)/2:n-k]*coeff[k];
                end
                if(INTERPOLATE||n%2)begin
                    ni[INTERPOLATE?n:n/2]=quant(si);nq[INTERPOLATE?n:n/2]=quant(sq);
                end
            end
            count=INTERPOLATE?count*2:count/2;
            for(integer n=0;n<count;n=n+1)begin gi[n]=ni[n];gq[n]=nq[n];end
        end
        repeat(8)@(negedge clk);rst=0;
    end
endmodule
module tb_stream_rate_chain;
    wire [7:0] done;
    genvar i;
    generate for(i=0;i<4;i=i+1)begin:cases
        rate_reference_case #(.INTERPOLATE(0),.MODE(i)) d(done[i]);
        rate_reference_case #(.INTERPOLATE(1),.MODE(i)) u(done[i+4]);
    end endgenerate
    initial begin wait(&done);#40;$display("RATE_CHAIN_TEST_PASS modes=4 directions=2 exact_samples=17280 random_source_and_sink=1 saturation=1");$finish;end
    initial begin #500000;$fatal(1,"rate chain timeout");end
endmodule
