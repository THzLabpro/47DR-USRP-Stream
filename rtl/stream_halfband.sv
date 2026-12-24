`timescale 1ns/1ps
`default_nettype none
// Four globally enabled stages: symmetric preadd, multiply, balanced sum,
// quantize/pack. History advances only on an accepted input micro-vector.
module stream_halfband #(parameter INTERPOLATE=0)(
    input wire clk,input wire rst,input wire [255:0] s_data,
    input wire s_valid,output wire s_ready,
    output reg [255:0] m_data=0,output reg m_valid=0,input wire m_ready
);
    localparam LANES=INTERPOLATE?8:4;
    reg signed [15:0] history_i[0:13],history_q[0:13];
    reg signed [15:0] window_i[0:21],window_q[0:21];
    reg [255:0] saved_input=0;
    reg phase=0,pack_phase=0;
    reg [127:0] half_data=0;
    reg [2:0] valid_pipe=0;
    wire advance=!m_valid||m_ready;
    wire micro_valid=INTERPOLATE?(phase||s_valid):s_valid;
    assign s_ready=advance&&(!INTERPOLATE||!phase);
    integer k;
    always @*begin
        for(integer j=0;j<14;j=j+1)begin
            window_i[j]=history_i[13-j];window_q[j]=history_q[13-j];
        end
        for(integer j=0;j<8;j=j+1)begin
            if(INTERPOLATE)begin
                if(j%2)begin window_i[14+j]=0;window_q[14+j]=0;end
                else if(phase)begin
                    window_i[14+j]=saved_input[(j/2+4)*32+:16];
                    window_q[14+j]=saved_input[(j/2+4)*32+16+:16];
                end else begin
                    window_i[14+j]=s_data[j/2*32+:16];
                    window_q[14+j]=s_data[j/2*32+16+:16];
                end
            end else begin
                window_i[14+j]=s_data[j*32+:16];window_q[14+j]=s_data[j*32+16+:16];
            end
        end
    end
    function automatic [15:0] quantize(input signed [39:0] value);
        reg signed [39:0] scaled;
        begin
            scaled=(value+(INTERPOLATE?512:1024))>>>(INTERPOLATE?10:11);
            if(scaled>32764)quantize=16'h7ffc;
            else if(scaled< -32768)quantize=16'h8000;
            else quantize={scaled[15:2],2'b0};
        end
    endfunction
    wire [LANES*32-1:0] quantized;
    genvar l,t;
    generate for(l=0;l<LANES;l=l+1)begin:lane_pipe
        localparam N=INTERPOLATE?l:2*l+1;
        reg signed [39:0] center_i=0,center_q=0,center_i1=0,center_q1=0;
        reg signed [39:0] total_i=0,total_q=0;
        if(!INTERPOLATE||l%2==0)begin:fir_phase
            reg signed [16:0] pair_i[0:3],pair_q[0:3];
            // The four fixed, small coefficients are cheaper as fabric arithmetic
            // and avoid unpipelined DSP input/output diagnostics.
            (* use_dsp="no" *) reg signed [32:0] product_i[0:3],product_q[0:3];
            for(t=0;t<4;t=t+1)begin:tap_pipe
                localparam signed [15:0] C=t==0?-3:t==1?25:t==2?-112:602;
                always @(posedge clk)if(advance)begin
                    pair_i[t]<=$signed({window_i[14+N-2*t][15],window_i[14+N-2*t]})+
                               $signed({window_i[N+2*t][15],window_i[N+2*t]});
                    pair_q[t]<=$signed({window_q[14+N-2*t][15],window_q[14+N-2*t]})+
                               $signed({window_q[N+2*t][15],window_q[N+2*t]});
                    product_i[t]<=pair_i[t]*C;product_q[t]<=pair_q[t]*C;
                end
            end
            always @(posedge clk)if(advance)begin
                center_i<=($signed({{24{window_i[7+N][15]}},window_i[7+N]}) <<< 10);
                center_q<=($signed({{24{window_q[7+N][15]}},window_q[7+N]}) <<< 10);
                center_i1<=center_i;center_q1<=center_q;
                total_i<=($signed(product_i[0])+$signed(product_i[1]))+
                         ($signed(product_i[2])+$signed(product_i[3]))+center_i1;
                total_q<=($signed(product_q[0])+$signed(product_q[1]))+
                         ($signed(product_q[2])+$signed(product_q[3]))+center_q1;
            end
        end else begin:center_phase
            // Odd interpolation phase contains only the center delay tap.
            always @(posedge clk)if(advance)begin
                center_i<=($signed({{24{window_i[7+N][15]}},window_i[7+N]}) <<< 10);
                center_q<=($signed({{24{window_q[7+N][15]}},window_q[7+N]}) <<< 10);
                center_i1<=center_i;center_q1<=center_q;
                total_i<=center_i1;total_q<=center_q1;
            end
        end
        assign quantized[l*32+:16]=quantize(total_i);
        assign quantized[l*32+16+:16]=quantize(total_q);
    end endgenerate
    always @(posedge clk)begin
        if(rst)begin
            for(k=0;k<14;k=k+1)begin history_i[k]<=0;history_q[k]<=0;end
            phase<=0;pack_phase<=0;valid_pipe<=0;m_valid<=0;m_data<=0;half_data<=0;saved_input<=0;
        end else if(advance)begin
            valid_pipe<={valid_pipe[1:0],micro_valid};
            if(micro_valid)begin
                for(k=0;k<14;k=k+1)begin history_i[k]<=window_i[21-k];history_q[k]<=window_q[21-k];end
                if(INTERPOLATE)begin phase<=!phase;if(!phase)saved_input<=s_data;end
            end
            m_valid<=0;
            if(valid_pipe[2])begin
                if(INTERPOLATE)begin m_data<=quantized;m_valid<=1;end
                else begin
                    pack_phase<=!pack_phase;
                    if(!pack_phase)half_data<=quantized;
                    else begin m_data<={quantized,half_data};m_valid<=1;end
                end
            end
        end
    end
endmodule
`default_nettype wire
