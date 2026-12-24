`timescale 1ns/1ps
`default_nettype none
// Fifteen-tap linear-phase halfband. Coefficients sum to 2048 (Q11).
// Each beat contains eight sc16 I/Q samples. Histories freeze on backpressure.
module stream_halfband #(parameter INTERPOLATE=0)(
    input wire clk,input wire rst,input wire [255:0] s_data,
    input wire s_valid,output wire s_ready,
    output reg [255:0] m_data=0,output reg m_valid=0,input wire m_ready
);
    reg signed [15:0] history_i[0:13],history_q[0:13];
    reg signed [15:0] work_i[0:14],work_q[0:14];
    reg [127:0] half_data=0;
    reg phase=0;
    reg [255:0] saved_input=0;
    reg [255:0] filtered;
    reg [127:0] decimated;
    reg signed [39:0] sum_i,sum_q;
    integer lane,tap;
    wire advance=!m_valid||m_ready;
    assign s_ready=advance&&(!INTERPOLATE||!phase);
    function automatic signed [15:0] coefficient(input integer index);
        begin case(index)
            0,14:coefficient=-3;
            2,12:coefficient=25;
            4,10:coefficient=-112;
            6,8:coefficient=602;
            7:coefficient=1024;
            default:coefficient=0;
        endcase end
    endfunction
    function automatic [15:0] quantize(input signed [39:0] value);
        reg signed [39:0] scaled;
        begin
            scaled=(value+(INTERPOLATE?512:1024))>>>(INTERPOLATE?10:11);
            if(scaled>32764)quantize=16'h7ffc;
            else if(scaled< -32768)quantize=16'h8000;
            else quantize={scaled[15:2],2'b0};
        end
    endfunction
    always @* begin
        for(tap=0;tap<14;tap=tap+1)begin work_i[tap]=history_i[tap];work_q[tap]=history_q[tap];end
        work_i[14]=0;work_q[14]=0;filtered=0;decimated=0;sum_i=0;sum_q=0;
        for(lane=0;lane<8;lane=lane+1)begin
            for(tap=14;tap>0;tap=tap-1)begin work_i[tap]=work_i[tap-1];work_q[tap]=work_q[tap-1];end
            if(INTERPOLATE)begin
                if(lane%2==1)begin work_i[0]=0;work_q[0]=0;end
                else if(phase)begin work_i[0]=saved_input[(lane/2+4)*32+:16];work_q[0]=saved_input[(lane/2+4)*32+16+:16];end
                else begin work_i[0]=s_data[(lane/2)*32+:16];work_q[0]=s_data[(lane/2)*32+16+:16];end
            end else begin work_i[0]=s_data[lane*32+:16];work_q[0]=s_data[lane*32+16+:16];end
            sum_i=0;sum_q=0;
            for(tap=0;tap<15;tap=tap+1)begin
                sum_i=sum_i+work_i[tap]*coefficient(tap);sum_q=sum_q+work_q[tap]*coefficient(tap);
            end
            filtered[lane*32+:16]=quantize(sum_i);filtered[lane*32+16+:16]=quantize(sum_q);
            if(lane%2==1)decimated[(lane/2)*32+:32]=filtered[lane*32+:32];
        end
    end
    integer k;
    always @(posedge clk)begin
        if(rst)begin
            for(k=0;k<14;k=k+1)begin history_i[k]<=0;history_q[k]<=0;end
            phase<=0;m_valid<=0;m_data<=0;half_data<=0;saved_input<=0;
        end else if(advance)begin
            m_valid<=0;
            if(s_valid||(INTERPOLATE&&phase))begin
                for(k=0;k<14;k=k+1)begin history_i[k]<=work_i[k];history_q[k]<=work_q[k];end
                phase<=!phase;
                if(INTERPOLATE)begin
                    if(!phase)saved_input<=s_data;
                    m_data<=filtered;m_valid<=1;
                end else if(!phase)half_data<=decimated;
                else begin m_data<={decimated,half_data};m_valid<=1;end
            end
        end
    end
endmodule
`default_nettype wire
