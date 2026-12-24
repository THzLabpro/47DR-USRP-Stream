`timescale 1ns/1ps
`default_nettype none
// 128 slots x 8192 B = 1 MiB. Each slot holds 255 payload beats and one unused beat.
// Source cannot be paused. Capacity is reserved at packet start, entire packets drop.
module stream_rx_packet_fifo #(parameter PACKET_SLOTS=128)(
    input wire clk,input wire rst,
    input wire [255:0] s_data,input wire s_valid,input wire [2:0] status_flags,
    output wire [255:0] m_data,output wire [31:0] m_keep,
    output wire m_valid,input wire m_ready,output wire m_last,
    output reg [31:0] overflow_cnt=0,output wire [$clog2(PACKET_SLOTS):0] occupied_packets,
    output reg [63:0] source_samples=0
);
    localparam AW=$clog2(PACKET_SLOTS);

    (* ram_style="distributed" *) reg [63:0] sample_meta[0:PACKET_SLOTS-1];
    (* ram_style="distributed" *) reg [63:0] packet_meta[0:PACKET_SLOTS-1];
    reg [AW:0] reserved=0,committed=0,released=0;
    reg [7:0] write_beat=0;
    reg dropping=0;
    reg [63:0] packet_seq=0;
    reg uram_we=1'b0,uram_commit=1'b0;
    reg [AW+7:0] uram_waddr={(AW+8){1'b0}};
    reg [255:0] uram_wdata=256'd0;
    wire [AW:0] reserved_packets=reserved-released;
    wire full=reserved_packets==PACKET_SLOTS;
    assign occupied_packets=committed-released;
    wire do_drop=write_beat==0?full:dropping;
    always @(posedge clk)begin
        if(rst)begin reserved<=0;committed<=0;write_beat<=0;dropping<=0;packet_seq<=0;
            source_samples<=0;overflow_cnt<=0;
            uram_we<=1'b0;uram_commit<=1'b0;uram_waddr<=0;uram_wdata<=0;end
        else begin
            uram_we<=s_valid&&!do_drop;
            uram_commit<=s_valid&&!dropping&&(write_beat==8'd254);
            if(s_valid)begin
                uram_waddr<={reserved[AW-1:0],write_beat};
                uram_wdata<=s_data;
                source_samples<=source_samples+8;
                if(write_beat==0)begin
                    dropping<=full;
                    if(full)overflow_cnt<=overflow_cnt+1'b1;
                    else begin
                        sample_meta[reserved[AW-1:0]]<=source_samples;
                        packet_meta[reserved[AW-1:0]]<=packet_seq;
                    end
                end

                if(write_beat==254)begin
                    write_beat<=0;packet_seq<=packet_seq+1'b1;
                    if(!dropping)reserved<=reserved+1'b1;
                end else write_beat<=write_beat+1'b1;
            end
            if(uram_commit)committed<=committed+1'b1;
        end
    end
    // The URAM read port runs continuously. A tagged two-cycle read pipeline
    // feeds an eight-word elastic queue. Neither URAM enable depends on m_ready.
    wire [255:0] ram_data;
    reg active=0,header_pending=0;
    reg [8:0] read_beat=0;
    reg [255:0] header_reg=0;
    reg [1:0] read_pending=0;
    reg [255:0] queue[0:7];
    reg [2:0] qp=0,qr=0;
    reg [3:0] queued=0;
    reg [7:0] delivered=0;
    wire issue=active&&(read_beat<255)&&(queued+read_pending[0]+read_pending[1]<8);
    wire pop=active&&!header_pending&&(queued!=0)&&m_ready;
    assign m_data=header_pending?header_reg:queue[qr];
    assign m_valid=active&&(header_pending||(queued!=0));
    assign m_keep=32'hffffffff;
    assign m_last=active&&!header_pending&&(delivered==254);
    xpm_memory_sdpram #(.ADDR_WIDTH_A(AW+8),.ADDR_WIDTH_B(AW+8),
        .MEMORY_SIZE(PACKET_SLOTS*256*256),.MEMORY_PRIMITIVE("ultra"),
        .CASCADE_HEIGHT(4),.CLOCKING_MODE("common_clock"),
        .WRITE_DATA_WIDTH_A(256),.BYTE_WRITE_WIDTH_A(256),.READ_DATA_WIDTH_B(256),
        .READ_LATENCY_B(2),.WRITE_MODE_B("read_first"),.USE_MEM_INIT(0),
        .ECC_MODE("no_ecc"),.SIM_ASSERT_CHK(1)) payload_memory(
        .clka(clk),.clkb(clk),.ena(1'b1),.enb(1'b1),.regceb(1'b1),
        .wea(uram_we),.addra(uram_waddr),
        .dina(uram_wdata),.addrb({released[AW-1:0],read_beat[7:0]}),.doutb(ram_data),
        .rstb(1'b0),.sleep(1'b0),.injectsbiterra(1'b0),.injectdbiterra(1'b0));
    always @(posedge clk)begin
        if(rst)begin
            active<=0;header_pending<=0;released<=0;read_beat<=0;
            read_pending<=0;qp<=0;qr<=0;queued<=0;delivered<=0;
        end else begin
            read_pending<={read_pending[0],issue};
            if(issue)read_beat<=read_beat+1'b1;
            if(read_pending[1])begin queue[qp]<=ram_data;qp<=qp+1'b1;end
            if(pop)begin
                qr<=qr+1'b1;delivered<=delivered+1'b1;
                if(delivered==254)begin active<=0;released<=released+1'b1;end
            end
            case({read_pending[1],pop})
                2'b10:queued<=queued+1'b1;
                2'b01:queued<=queued-1'b1;
                default:begin end
            endcase
            if(header_pending&&m_ready)header_pending<=0;
            if(!active&&committed!=released)begin
                active<=1;header_pending<=1;read_beat<=0;delivered<=0;
                header_reg<={{53'd0,status_flags,8'd1},sample_meta[released[AW-1:0]],
                    packet_meta[released[AW-1:0]],16'd2040,16'd0,8'd2,8'd1,16'h4753};
            end
        end
    end
endmodule
`default_nettype wire
