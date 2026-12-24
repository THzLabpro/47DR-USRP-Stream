`timescale 1ns/1ps
`default_nettype none
// One AXI writer and one AXI reader. AXI INCR bursts never cross 4 KiB or ring end.
// Input and output share the MIG UI clock. CDC belongs outside this module.
module stream_axi_ring #(
    parameter ADDR_WIDTH=31,parameter FIFO_DEPTH=512,parameter BURST_BEATS=16
)(
    input wire clk,input wire rst,input wire enable,input wire calibrated,
    input wire [ADDR_WIDTH:0] start_watermark_bytes,
    input wire [255:0] s_data,input wire s_valid,output wire s_ready,input wire s_last,
    output wire [255:0] m_data,output wire m_valid,input wire m_ready,
    output reg running=0,output wire idle,output reg [31:0] axi_error_cnt=0,
    output wire [ADDR_WIDTH:0] level_bytes,output wire [ADDR_WIDTH:0] free_bytes,
    output reg [63:0] consumed_samples=0,
    output wire [ADDR_WIDTH-1:0] axi_awaddr,output wire [7:0] axi_awlen,
    output wire [2:0] axi_awsize,output wire [1:0] axi_awburst,
    output wire axi_awvalid,input wire axi_awready,
    output wire [255:0] axi_wdata,output wire [31:0] axi_wstrb,
    output wire axi_wlast,output wire axi_wvalid,input wire axi_wready,
    input wire [1:0] axi_bresp,input wire axi_bvalid,output wire axi_bready,
    output wire [ADDR_WIDTH-1:0] axi_araddr,output wire [7:0] axi_arlen,
    output wire [2:0] axi_arsize,output wire [1:0] axi_arburst,
    output wire axi_arvalid,input wire axi_arready,
    input wire [255:0] axi_rdata,input wire [1:0] axi_rresp,
    input wire axi_rlast,input wire axi_rvalid,output wire axi_rready
);
    localparam BEAT_BITS=ADDR_WIDTH-5;
    localparam [ADDR_WIDTH:0] CAPACITY={1'b1,{ADDR_WIDTH{1'b0}}};
    // One extra address bit distinguishes full from empty across a ring wrap.
    // Differences are taken modulo twice the capacity. Only the externally
    // reported consumed-sample total needs an unbounded 64-bit timeline.
    reg [ADDR_WIDTH:0] committed_bytes=0,read_reserved_bytes=0,retired_bytes=0;
    // Occupancy is bounded by one power-of-two ring. Its top beat-count bit is
    // the full flag, removing two wide subtractors from the input ready path.
    reg [ADDR_WIDTH-5:0] occupied_beats=0;
    wire [256:0] fifo_write_data;
    wire fifo_write_valid,fifo_write_ready,write_ready;
    reg [256:0] write_data=0;
    reg write_valid=0;
    wire [$clog2(FIFO_DEPTH+1):0] fifo_write_level;
    wire [$clog2(FIFO_DEPTH+1):0] write_level;
    wire [$clog2(FIFO_DEPTH+1):0] read_level;
    wire write_input_ready;
    wire accept=s_valid&&s_ready;
    wire retire=m_valid&&m_ready;
    assign level_bytes={occupied_beats,5'b0};
    assign free_bytes=CAPACITY-level_bytes;
    assign s_ready=enable&&calibrated&&write_input_ready&&!occupied_beats[ADDR_WIDTH-5];
    stream_fifo #(.WIDTH(257),.DEPTH(FIFO_DEPTH)) write_fifo(
        .clk(clk),.rst(rst),.s_data({s_last,s_data}),.s_valid(accept),.s_ready(write_input_ready),
        .m_data(fifo_write_data),.m_valid(fifo_write_valid),.m_ready(fifo_write_ready),.level(fifo_write_level));
    // An elastic output register separates block RAM from the MIG write mux.
    assign fifo_write_ready=!write_valid||write_ready;
    assign write_level=fifo_write_level+write_valid;
    always @(posedge clk)begin
        if(rst)write_valid<=0;
        else if(fifo_write_ready)begin
            write_valid<=fifo_write_valid;
            if(fifo_write_valid)write_data<=fifo_write_data;
        end
    end
    wire read_input_ready;
    stream_fifo #(.WIDTH(256),.DEPTH(FIFO_DEPTH)) read_fifo(
        .clk(clk),.rst(rst),.s_data(axi_rdata),.s_valid(axi_rvalid&&axi_rready),.s_ready(read_input_ready),
        .m_data(m_data),.m_valid(m_valid),.m_ready(m_ready),.level(read_level));
    reg [1:0] ws=0,rs=0;
    assign idle=ws==0&&rs==0;
    reg [7:0] wlength=0,windex=0,rlength=0,rindex=0;
    reg [31:0] packet_ends_in=0,packet_ends_out=0;
    reg write_fault=0,read_fault=0;
    wire [BEAT_BITS-1:0] write_beat=committed_bytes[ADDR_WIDTH-1:5];
    wire [BEAT_BITS-1:0] read_beat=read_reserved_bytes[ADDR_WIDTH-1:5];
    wire [ADDR_WIDTH:0] readable_bytes=committed_bytes-read_reserved_bytes;
    reg [ADDR_WIDTH-5:0] readable_beats=0;
    // Reservation is followed by AR and R states. By the next idle cycle this
    // snapshot includes the reservation, so its one-cycle delay can only
    // postpone a newly committed write and cannot reserve the same beat twice.
    reg [7:0] wchosen,rchosen;
    always @* begin
        wchosen=BURST_BEATS;
        if(write_level<wchosen)wchosen=write_level;
        if(128-write_beat[6:0]<wchosen)wchosen=128-write_beat[6:0];
        rchosen=BURST_BEATS;
        if(readable_beats<rchosen)rchosen=readable_beats;
        if(128-read_beat[6:0]<rchosen)rchosen=128-read_beat[6:0];
    end
    assign axi_awaddr=committed_bytes[ADDR_WIDTH-1:0];
    assign axi_awlen=wlength-1'b1;assign axi_awsize=5;assign axi_awburst=1;
    assign axi_awvalid=ws==1;
    assign axi_wdata=write_data[255:0];assign axi_wstrb=32'hffffffff;
    assign axi_wvalid=ws==2&&write_valid;assign axi_wlast=windex==wlength-1;
    assign write_ready=ws==2&&axi_wready;
    assign axi_bready=ws==3;
    assign axi_araddr=read_reserved_bytes[ADDR_WIDTH-1:0];
    assign axi_arlen=rlength-1'b1;assign axi_arsize=5;assign axi_arburst=1;
    assign axi_arvalid=rs==1;
    assign axi_rready=rs==2&&read_input_ready;
    always @(posedge clk)begin
        if(rst)begin
            occupied_beats<=0;committed_bytes<=0;read_reserved_bytes<=0;retired_bytes<=0;
            consumed_samples<=0;running<=0;ws<=0;rs<=0;wlength<=0;windex<=0;
            rlength<=0;rindex<=0;packet_ends_in<=0;packet_ends_out<=0;axi_error_cnt<=0;
            write_fault<=0;read_fault<=0;readable_beats<=0;
        end else begin
            readable_beats<=readable_bytes[ADDR_WIDTH:5];
            case({accept,retire})
                2'b10:occupied_beats<=occupied_beats+1'b1;
                2'b01:occupied_beats<=occupied_beats-1'b1;
                default:begin end
            endcase
            if(accept&&s_last)packet_ends_in<=packet_ends_in+1'b1;
            if(retire)begin retired_bytes<=retired_bytes+32;consumed_samples<=consumed_samples+8;end
            if(!enable)running<=0;
            else if(calibrated && committed_bytes-retired_bytes>=start_watermark_bytes)running<=1;
            if(write_fault||read_fault)axi_error_cnt<=axi_error_cnt+write_fault+read_fault;
            write_fault<=0;read_fault<=0;
            case(ws)
                0:if(enable&&calibrated&&wchosen>0&&(write_level>=BURST_BEATS||packet_ends_in!=packet_ends_out))begin
                    wlength<=wchosen;windex<=0;ws<=1;end
                1:if(axi_awready)ws<=2;
                2:if(write_valid&&axi_wready)begin
                    if(write_data[256])packet_ends_out<=packet_ends_out+1'b1;
                    windex<=windex+1'b1;if(axi_wlast)ws<=3;end
                3:if(axi_bvalid)begin
                    committed_bytes<=committed_bytes+wlength*32;
                    if(axi_bresp!=0)write_fault<=1;
                    ws<=0;
                end
            endcase
            case(rs)
                0:if(running&&rchosen>0&&read_level+BURST_BEATS<FIFO_DEPTH)begin
                    rlength<=rchosen;rindex<=0;rs<=1;end
                1:if(axi_arready)begin read_reserved_bytes<=read_reserved_bytes+rlength*32;rs<=2;end
                2:if(axi_rvalid&&axi_rready)begin
                    if(axi_rresp!=0 || axi_rlast!=(rindex==rlength-1))read_fault<=1;
                    rindex<=rindex+1'b1;if(rindex==rlength-1)rs<=0;
                end
                default:rs<=0;
            endcase
        end
    end
endmodule
`default_nettype wire
