`timescale 1ns/1ps
`default_nettype none
// Register bus is byte addressed. One write and one read may be outstanding.
// Configuration changes are accepted only while stopped.
module stream_control(
    input wire clk,input wire rst,
    input wire [31:0] s_awaddr,input wire s_awvalid,output wire s_awready,
    input wire [31:0] s_wdata,input wire [3:0] s_wstrb,input wire s_wvalid,output wire s_wready,
    output reg [1:0] s_bresp=0,output reg s_bvalid=0,input wire s_bready,
    input wire [31:0] s_araddr,input wire s_arvalid,output wire s_arready,
    output reg [31:0] s_rdata=0,output reg [1:0] s_rresp=0,output reg s_rvalid=0,input wire s_rready,
    input wire ps_ready,input wire calibrated,input wire running,input wire halted,
    input wire [31:0] underflow_cnt,input wire [31:0] overflow_cnt,input wire [31:0] seq_err_cnt,
    input wire [31:0] axi_error_cnt,input wire [31:0] level_bytes,input wire [31:0] free_bytes,
    input wire [63:0] consumed_samples,input wire [31:0] adc_pair_errors,
    input wire [31:0] wide_rx_malformed_cnt,endpoint_malformed_cnt,ingress_malformed_cnt,
    input wire [31:0] mac_rx_overflow_cnt,
    output reg enable=0,output reg digital_loopback=0,output reg stop_on_gap=0,
    output reg disable_tx=0,output reg disable_rx=0,
    output wire tx_enable,output wire rx_enable,
    output reg [1:0] rate_mode=0,output reg [31:0] start_watermark=32'd67108864,
    output reg static_arp_enable=0,output reg [31:0] static_peer_ip=0,
    output reg [47:0] static_peer_mac=0,output reg clear_stream=0,
    output reg [31:0] credit_interval=625000,credit_packets=64,
    output reg [31:0] credit_low_watermark=33554432,credit_high_watermark=134217728,
    output reg mb_busy=0,output reg [31:0] mb_req_cmd=0,mb_req_arg0=0,mb_req_arg1=0,
    input wire mb_alive,input wire [31:0] mb_commit,mb_resp0,mb_resp1,
    output reg wide_mode=0,output reg bist_enable=0,output reg [1:0] bist_mode=0,output reg bist_clear=0,
    input wire bist_busy,input wire [63:0] bist_written_bytes,bist_read_bytes,bist_cycles,
    input wire [63:0] bist_window_written,bist_window_read,input wire [31:0] bist_compare_errors,bist_axi_errors
);
    reg aw_pending=0,w_pending=0;reg [31:0] awaddr=0,wdata=0;reg [3:0] wstrb=0;
    reg [31:0] mb_arg0=0,mb_arg1=0,mb_result0=0,mb_result1=0;
    reg [15:0] mb_done=0;reg [7:0] mb_error=0;
    reg [63:0] consumed_snapshot=0;
    reg [383:0] bist_snapshot=0;
    wire [31:0] malformed_total=wide_rx_malformed_cnt+endpoint_malformed_cnt+ingress_malformed_cnt;
    assign tx_enable=!disable_tx;
    assign rx_enable=!disable_rx;
    assign s_awready=!aw_pending&&!s_bvalid;
    assign s_wready=!w_pending&&!s_bvalid;
    assign s_arready=!s_rvalid;
    function automatic [31:0] merge_bytes(input [31:0] old_value,input [31:0] new_value,input [3:0] mask);
        integer b;begin
            for(b=0;b<4;b=b+1)merge_bytes[b*8+:8]=mask[b]?new_value[b*8+:8]:old_value[b*8+:8];
        end
    endfunction
    always @(posedge clk)begin
        clear_stream<=0;bist_clear<=0;
        if(rst)begin
            aw_pending<=0;w_pending<=0;s_bvalid<=0;s_rvalid<=0;s_bresp<=0;s_rresp<=0;s_rdata<=0;
            enable<=0;digital_loopback<=0;stop_on_gap<=0;disable_tx<=0;disable_rx<=0;
            rate_mode<=0;start_watermark<=67108864;
            static_arp_enable<=0;static_peer_ip<=0;static_peer_mac<=0;
            wide_mode<=0;bist_enable<=0;bist_mode<=0;bist_snapshot<=0;
            credit_interval<=625000;credit_packets<=64;credit_low_watermark<=33554432;credit_high_watermark<=134217728;
            mb_busy<=0;mb_req_cmd<=0;mb_req_arg0<=0;mb_req_arg1<=0;
            mb_arg0<=0;mb_arg1<=0;mb_result0<=0;mb_result1<=0;mb_done<=0;mb_error<=0;consumed_snapshot<=0;
        end else begin
            if(s_bvalid&&s_bready)s_bvalid<=0;
            if(s_rvalid&&s_rready)s_rvalid<=0;
            if(s_awvalid&&s_awready)begin awaddr<=s_awaddr;aw_pending<=1;end
            if(s_wvalid&&s_wready)begin wdata<=s_wdata;wstrb<=s_wstrb;w_pending<=1;end
            if(mb_busy&&mb_commit[0]&&mb_commit[31:16]==mb_req_cmd[31:16])begin
                mb_done<=mb_commit[31:16];mb_error<=mb_commit[15:8];mb_busy<=0;
                mb_result0<=mb_resp0;mb_result1<=mb_resp1;
            end
            if(aw_pending&&w_pending&&!s_bvalid)begin
                aw_pending<=0;w_pending<=0;s_bvalid<=1;s_bresp<=0;
                if(awaddr[1:0]!=0)s_bresp<=2;
                else case(awaddr[15:0])
                    16'h000c:if(wstrb[0])begin
                        if(!enable&&!running)begin
                            digital_loopback<=wdata[1];stop_on_gap<=wdata[2];clear_stream<=wdata[3];
                            disable_tx<=wdata[4];disable_rx<=wdata[5];
                            if(wdata[0]&&wdata[4]&&wdata[5])s_bresp<=2;
                            else if(wdata[0]&&!wdata[3]&&ps_ready&&calibrated&&!bist_enable&&!bist_busy)enable<=1;
                            else if(wdata[0])s_bresp<=2;
                        end else if(!wdata[0])enable<=0;
                        else s_bresp<=2;
                    end
                    16'h0010:if(!enable&&!running&&wstrb==15&&wdata<=3)rate_mode<=wdata[1:0];else s_bresp<=2;
                    16'h0014:if(!enable&&!running&&wstrb==15&&wdata>=32&&wdata<=32'h80000000&&wdata[4:0]==0)
                        start_watermark<=wdata;else s_bresp<=2;
                    16'h0018:if(!enable&&!running&&wstrb[0])static_arp_enable<=wdata[0];else s_bresp<=2;
                    16'h001c:if(!enable&&!running)static_peer_ip<=merge_bytes(static_peer_ip,wdata,wstrb);else s_bresp<=2;
                    16'h0020:if(!enable&&!running)static_peer_mac[31:0]<=merge_bytes(static_peer_mac[31:0],wdata,wstrb);else s_bresp<=2;
                    16'h0024:if(!enable&&!running)static_peer_mac[47:32]<=merge_bytes({16'd0,static_peer_mac[47:32]},wdata,wstrb);else s_bresp<=2;
                    16'h0028:if(!enable&&!running&&wstrb[0])wide_mode<=wdata[0];else s_bresp<=2;
                    16'h002c:if(!enable&&!running&&wstrb==15)credit_interval<=wdata;else s_bresp<=2;
                    16'h0054:if(!enable&&!running&&wstrb==15)credit_packets<=wdata;else s_bresp<=2;
                    16'h0058:if(!enable&&!running&&wstrb==15)credit_low_watermark<=wdata;else s_bresp<=2;
                    16'h005c:if(!enable&&!running&&wstrb==15)credit_high_watermark<=wdata;else s_bresp<=2;
                    16'h0070:if(!mb_busy)mb_arg0<=merge_bytes(mb_arg0,wdata,wstrb);else s_bresp<=2;
                    16'h0074:if(!mb_busy)mb_arg1<=merge_bytes(mb_arg1,wdata,wstrb);else s_bresp<=2;
                    16'h0078:if(ps_ready&&mb_alive&&!mb_busy&&wstrb==15&&wdata[15:0]!=0&&wdata[31:16]!=0&&wdata[31:16]!=mb_done)begin
                        mb_req_cmd<=wdata;mb_req_arg0<=mb_arg0;mb_req_arg1<=mb_arg1;mb_busy<=1;
                    end else s_bresp<=2;
                    16'h0090:if(!enable&&!running&&wstrb[0])begin
                        if(!wdata[0])begin
                            bist_enable<=0;
                            if(!bist_busy)begin bist_mode<=wdata[2:1];bist_clear<=wdata[3];end
                        end else if(!bist_busy&&!bist_enable&&wdata[2:1]!=0&&!wdata[3]&&calibrated&&ps_ready)begin
                            bist_mode<=wdata[2:1];bist_enable<=1;
                        end else s_bresp<=2;
                    end else s_bresp<=2;
                    default:s_bresp<=2;
                endcase
            end
            if(s_arvalid&&s_arready)begin
                s_rvalid<=1;s_rresp<=0;
                if(s_araddr[1:0]!=0)begin s_rdata<=0;s_rresp<=2;end
                else case(s_araddr[15:0])
                    16'h0000:s_rdata<=32'h47535431;
                    16'h0004:s_rdata<=32'h00010000;
                    16'h0008:s_rdata<={28'd0,halted,calibrated,running,ps_ready};
                    16'h000c:s_rdata<={26'd0,disable_rx,disable_tx,1'b0,stop_on_gap,digital_loopback,enable};
                    16'h0010:s_rdata<={30'd0,rate_mode};
                    16'h0014:s_rdata<=start_watermark;
                    16'h0018:s_rdata<={31'd0,static_arp_enable};
                    16'h001c:s_rdata<=static_peer_ip;
                    16'h0020:s_rdata<=static_peer_mac[31:0];
                    16'h0024:s_rdata<={16'd0,static_peer_mac[47:32]};
                    16'h0028:s_rdata<={31'd0,wide_mode};
                    16'h002c:s_rdata<=credit_interval;
                    16'h0030:s_rdata<=underflow_cnt;
                    16'h0034:s_rdata<=overflow_cnt;
                    16'h0038:s_rdata<=seq_err_cnt;
                    16'h003c:s_rdata<=axi_error_cnt;
                    16'h0040:s_rdata<=level_bytes;
                    16'h0044:s_rdata<=free_bytes;
                    16'h0048:begin consumed_snapshot<=consumed_samples;s_rdata<=consumed_samples[31:0];end
                    16'h004c:s_rdata<=consumed_snapshot[63:32];
                    16'h0050:s_rdata<=adc_pair_errors;
                    16'h0054:s_rdata<=credit_packets;
                    16'h0058:s_rdata<=credit_low_watermark;
                    16'h005c:s_rdata<=credit_high_watermark;
                    16'h0060:s_rdata<=malformed_total;
                    16'h0064:s_rdata<=mac_rx_overflow_cnt;
                    16'h0070:s_rdata<=mb_arg0;
                    16'h0074:s_rdata<=mb_arg1;
                    16'h0078:s_rdata<=mb_req_cmd;
                    16'h007c:s_rdata<={mb_done,mb_error,6'd0,mb_alive,mb_busy};
                    16'h0080:s_rdata<=mb_result0;
                    16'h0084:s_rdata<=mb_result1;
                    16'h0090:s_rdata<={28'd0,bist_busy,bist_mode,bist_enable};
                    16'h00a0:begin
                        bist_snapshot<={bist_axi_errors,bist_compare_errors,bist_window_read,bist_window_written,bist_cycles,bist_read_bytes,bist_written_bytes};
                        s_rdata<=bist_written_bytes[31:0];
                    end
                    16'h00a4,16'h00a8,16'h00ac,16'h00b0,16'h00b4,16'h00b8,16'h00bc,16'h00c0,16'h00c4,16'h00c8,16'h00cc:
                        s_rdata<=bist_snapshot[((s_araddr[7:0]-8'ha0)>>2)*32+:32];
                    default:begin s_rdata<=0;s_rresp<=2;end
                endcase
            end
        end
    end
endmodule
`default_nettype wire
