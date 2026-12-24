`timescale 1ns/1ps
`default_nettype none
module stream_credit (
    input wire clk,input wire rst,input wire enable,input wire force_update,
    input wire [31:0] interval_cycles,input wire [31:0] packet_interval,
    input wire packet_event,input wire [31:0] low_watermark,high_watermark,
    input wire [63:0] consumed_samples,input wire [63:0] ddr_free_bytes,input wire [63:0] ddr_level_bytes,
    input wire [31:0] underflow_cnt,input wire [31:0] overflow_cnt,input wire [31:0] seq_err_cnt,
    output wire [255:0] m_data,output wire [31:0] m_keep,
    output wire m_valid,input wire m_ready,output wire m_last
);
    reg [31:0] cycles=0,snapshot=0;
    reg [1:0] state=0;
    reg pending=0;
    reg [383:0] packet=0;
    reg [31:0] packets=0;
    reg [1:0] previous_zone=0;
    reg [95:0] previous_errors=0;
    wire [1:0] zone={high_watermark!=0&&ddr_level_bytes>=high_watermark,
        low_watermark!=0&&ddr_level_bytes<=low_watermark};
    wire timer_due=interval_cycles!=0&&cycles>=interval_cycles-1'b1;
    wire packet_due=packet_event&&packet_interval!=0&&packets>=packet_interval-1'b1;
    wire changed=zone!=previous_zone||previous_errors!={underflow_cnt,overflow_cnt,seq_err_cnt};
    assign m_valid=state!=0;
    assign m_data=state==1?packet[255:0]:{128'd0,packet[383:256]};
    assign m_keep=state==1?32'hffffffff:32'h0000ffff;
    assign m_last=state==2;
    always @(posedge clk)begin
        if(rst)begin state<=0;pending<=0;cycles<=0;snapshot<=0;packets<=0;previous_zone<=0;previous_errors<=0;end
        else begin
            if(!enable||timer_due)cycles<=0;else cycles<=cycles+1'b1;
            if(!enable||packet_due)packets<=0;else if(packet_event)packets<=packets+1'b1;
            previous_zone<=zone;previous_errors<={underflow_cnt,overflow_cnt,seq_err_cnt};
            if(enable&&(timer_due||packet_due||changed||force_update))pending<=1;
            case(state)
                0:if(enable&&(pending||force_update||timer_due||packet_due||changed))begin
                    packet<={snapshot+32'd1,seq_err_cnt,overflow_cnt,underflow_cnt,
                        ddr_level_bytes,ddr_free_bytes,consumed_samples,16'd0,16'd0,8'd3,8'd1,16'h4753};
                    snapshot<=snapshot+1'b1;pending<=0;state<=1;
                end
                1:if(m_ready)state<=2;
                2:if(m_ready)state<=0;
                default:state<=0;
            endcase
        end
    end
endmodule
`default_nettype wire
