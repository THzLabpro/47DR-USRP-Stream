`timescale 1ns / 1ps
// PS word registers, byte-addressed by up_axi. COMMIT is a one-cycle strobe.
module user_control_v22(
input               mb_busy,
input [31:0]        mb_req_cmd, mb_req_arg0, mb_req_arg1,
output reg          mb_alive,
output reg [31:0]   mb_commit, mb_resp0, mb_resp1,
//global
input               axi_gp_clk,
input               axi_rst,
  // AXI Lite Master Interface connections
input               up_wreq,
input  [15:0]       up_waddr,
input  [31:0]       up_wdata,
output reg          up_wack,
 
input               up_rreq,
input  [15:0]       up_raddr,
output reg  [31:0]  up_rdata,
output reg          up_rack,
//register out
output reg          mtime_start,
output reg [1:0]    pps_select,
output reg [31:0]   clock_1pps,
output reg [11:0]   phase,
output reg [3:0]    rf_mode,
output reg          config_done,
output reg [7:0]    adc_freeze,
output reg [7:0]    adc_clear_ov,
//register in
input  [31:0]       sdr_info,
input  [31:0]       fw_ver,
input [7:0]         adc_over_volt,
input               dev_clk_locked
    );
reg [15:0] last_commit_seq;
wire mb_busy_visible = mb_busy && (mb_req_cmd[31:16] != last_commit_seq);
// Register Interface
always @(posedge axi_gp_clk) begin
  if (axi_rst == 1'b1) begin
    up_wack <= 1'b0;
  end else begin
    up_wack <= up_wreq;
  end
end    
     
always @(posedge axi_gp_clk) begin
  if (axi_rst == 1'b1) begin
    up_rack <= 'd0;
  end else begin
    up_rack <= up_rreq;
  end
end

always @(posedge axi_gp_clk) begin
    mb_commit <= 32'd0;
    if (axi_rst) begin
        mb_alive <= 1'b0; mb_resp0 <= 0; mb_resp1 <= 0; last_commit_seq <= 0;
    end else if (up_wreq) begin
        case (up_waddr[15:2])
            14'd20: mb_resp0 <= up_wdata;
            14'd21: mb_resp1 <= up_wdata;
            14'd22: begin
                mb_commit <= up_wdata;
                if (up_wdata[0]) last_commit_seq <= up_wdata[31:16];
            end
            14'd23: mb_alive <= up_wdata[0];
        endcase
    end
end

//write register
always @ (posedge axi_gp_clk)
if(axi_rst) begin
    mtime_start<=1'b0;
    pps_select<=2'd0;
    clock_1pps<=32'd30720000;
    phase<=12'd16;
    rf_mode<=4'd0;
    config_done<=1'b0;
    adc_freeze<=8'd0;
    adc_clear_ov<=8'd0;
end else if(up_wreq) begin
    case(up_waddr[15:2])
      7'd1 :mtime_start   <=up_wdata[0];
      7'd2 :pps_select    <=up_wdata[1:0];
      7'd4 :clock_1pps    <=up_wdata;
      7'd5 :phase         <=up_wdata[11:0];
      7'd6 :rf_mode       <=up_wdata[3:0];
      7'd7 :config_done   <=up_wdata[0];
      7'd8 :adc_freeze    <=up_wdata[7:0];
      7'd9 :adc_clear_ov  <=up_wdata[7:0];
    endcase
end else
  begin end
  
//read register
always @ (posedge axi_gp_clk)
if(axi_rst) begin
    up_rdata<=32'd0;
end else begin
    case(up_raddr[15:2])
      7'd0    :up_rdata<=sdr_info        ;
      7'd1    :up_rdata<=mtime_start     ;
      7'd2    :up_rdata<=pps_select      ;
      7'd4    :up_rdata<=clock_1pps      ;
      7'd5    :up_rdata<=phase           ;
      7'd6    :up_rdata<=rf_mode         ;
      7'd7    :up_rdata<=config_done     ;
      7'd8    :up_rdata<=adc_freeze      ;
      7'd9    :up_rdata<=adc_over_volt   ;
      14'd15  :up_rdata<=32'h4d42_5831;
      14'd16  :up_rdata<=mb_req_cmd;
      14'd17  :up_rdata<=mb_req_arg0;
      14'd18  :up_rdata<=mb_req_arg1;
       14'd19  :up_rdata<={31'd0,mb_busy_visible};
      14'd20  :up_rdata<=mb_resp0;
      14'd21  :up_rdata<=mb_resp1;
      14'd23  :up_rdata<={31'd0,mb_alive};
      7'd64   :up_rdata<=fw_ver          ;
      default :up_rdata<=32'haabbccdd    ;
    endcase
end    
        
endmodule
