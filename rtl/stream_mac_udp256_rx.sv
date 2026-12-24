`timescale 1ns/1ps
`default_nettype none
// Store-and-forward Ethernet/IPv4/UDP classifier. Raw frames for the existing
// ARP/control stack retain every byte. Fast UDP payloads are aligned to byte 0.
// IPv4 options, fragments and malformed fast packets are rejected atomically.
module stream_mac_udp256_rx #(
    parameter [47:0] LOCAL_MAC=48'h024741000002,
    parameter [31:0] LOCAL_IP=32'hc0a82a02,
    parameter SLOTS=4
)(
    input wire clk,input wire rst,input wire clear_peer,input wire fast_enable,
    input wire [255:0] s_data,input wire [31:0] s_keep,input wire s_valid,
    output wire s_ready,input wire s_last,input wire s_error,
    output wire [255:0] legacy_data,output wire [31:0] legacy_keep,
    output wire legacy_valid,input wire legacy_ready,output wire legacy_last,output wire legacy_error,
    output wire hdr_valid,input wire hdr_ready,output wire [31:0] src_ip,
    output wire [15:0] src_port,output wire [15:0] length,
    output wire [255:0] m_data,output wire [31:0] m_keep,output wire m_valid,
    input wire m_ready,output wire m_last,output wire m_error,
    output reg peer_valid=0,output reg [31:0] peer_ip=0,output reg [15:0] peer_port=0,
    output reg [47:0] peer_mac=0,
    output reg [31:0] malformed_cnt=0
);
    localparam AW=$clog2(SLOTS);
    // One explicit 256-bit simple-dual-port BRAM stores the original frame
    // beats. Its two-cycle read port is independent of either output ready.
    reg [15:0] frame_length[0:SLOTS-1],udp_payload_length[0:SLOTS-1],source_port[0:SLOTS-1];
    reg [31:0] source_ip[0:SLOTS-1];reg fast_frame[0:SLOTS-1];
    reg [AW:0] committed=0,released=0;
    reg [AW-1:0] active_slot=0;
    reg [8:0] wr_beat=0;
    reg bad=0,ip_basic_ok=0,local_dest=0;
    reg [15:0] ip_total=0,udp_length=0,udp_checksum=0,udp_dest=0,udp_source=0;
    reg [15:0] dst_ip_high=0;reg [31:0] packet_src_ip=0,packet_dst_ip=0;
    reg [47:0] packet_src_mac=0;reg [31:0] ip_sum=0,udp_sum=0;
    reg [7:0] packet_type=0;reg stream_magic_ok=0;
    reg [2:0] end_pending=0;
    reg pending_candidate=0,pending_bad=0,frame_ok=0,checksum_ok=0;
    reg [15:0] final_frame_bytes=0;
    reg [31:0] checksum_merged=0,pseudo_sum=0;
    reg [16:0] pseudo_a=0,pseudo_b=0,pseudo_c=0;
    reg [17:0] udp_groups[0:3];
    reg [17:0] ip_head_a=0,ip_head_b=0,ip_head_c=0;
    reg [15:0] ip_tail=0;
    reg [31:0] ip_final_sum=0;
    reg ip_head_valid=0;
    reg [19:0] udp_partial_sum=0;
    reg udp_valid_1=0,udp_valid_2=0,udp_first_1=0,udp_first_2=0;
    function automatic [15:0] n16(input [255:0] data,input integer offset);
        n16={data[offset*8+:8],data[(offset+1)*8+:8]};
    endfunction
    function automatic [31:0] n32(input [255:0] data,input integer offset);
        n32={n16(data,offset),n16(data,offset+2)};
    endfunction
    function automatic [47:0] n48(input [255:0] data,input integer offset);
        n48={n16(data,offset),n16(data,offset+2),n16(data,offset+4)};
    endfunction
    function automatic [15:0] fold(input [31:0] value);
        reg [16:0] t;begin t=value[15:0]+value[31:16];fold=t[15:0]+t[16];end
    endfunction
    function automatic [5:0] bytes_kept(input [31:0] keep);
        reg [31:0] work;reg [5:0] count;
        begin
            work=keep;count=0;
            if(|work[31:16])begin count=count+16;work=work>>16;end
            if(|work[15:8])begin count=count+8;work=work>>8;end
            if(|work[7:4])begin count=count+4;work=work>>4;end
            if(|work[3:2])begin count=count+2;work=work>>2;end
            if(work[1])begin count=count+1;work=work>>1;end
            bytes_kept=count+{5'd0,work[0]};
        end
    endfunction
    function automatic [17:0] checksum_group(input [255:0] data,input [31:0] keep,
        input integer first,input integer group_index);
        reg [15:0] words[0:3];integer i,j;
        begin
            for(j=0;j<4;j=j+1)begin
                i=group_index*4+j;
                words[j]=(i*2>=first&&keep[i*2])?
                    {data[i*16+:8],(keep[i*2+1]?data[i*16+8+:8]:8'd0)}:16'd0;
            end
            checksum_group=({2'd0,words[0]}+words[1])+({2'd0,words[2]}+words[3]);
        end
    endfunction
    wire [5:0] byte_count=bytes_kept(s_keep);
    wire [15:0] current_frame_bytes={wr_beat,5'b00000}+byte_count;
    wire keep_ok=s_last?(s_keep!=0&&(s_keep&(s_keep+32'd1))==0):s_keep==32'hffffffff;
    wire candidate=fast_enable&&wr_beat>=2&&local_dest&&udp_dest==9102;
    assign s_ready=committed-released<SLOTS&&end_pending==0;
    // One beat per cycle is accepted. End-of-frame confirmation waits for the
    // checksum pipeline before publishing the slot. The MAC frame FIFO absorbs
    // this short inter-frame pause, so no unvalidated frame reaches either path.
    integer group_index;
    always @(posedge clk)begin
        if(rst)begin udp_valid_1<=0;udp_valid_2<=0;udp_sum<=0;ip_head_valid<=0;ip_sum<=0;ip_tail<=0;end
        else begin
            // Nine IPv4 header words arrive in beat zero. Sum three groups of
            // three before combining, then add beat one's last address word.
            ip_head_valid<=s_valid&&s_ready&&wr_beat==0;
            if(s_valid&&s_ready&&wr_beat==0)begin
                ip_head_a<=({2'd0,n16(s_data,14)}+n16(s_data,16))+n16(s_data,18);
                ip_head_b<=({2'd0,n16(s_data,20)}+n16(s_data,22))+n16(s_data,24);
                ip_head_c<=({2'd0,n16(s_data,26)}+n16(s_data,28))+n16(s_data,30);
            end
            if(ip_head_valid)ip_sum<=({14'd0,ip_head_a}+ip_head_b)+ip_head_c;
            if(s_valid&&s_ready&&wr_beat==1)ip_tail<=n16(s_data,0);
            if(end_pending==3)ip_final_sum<=ip_sum+ip_tail;
            udp_valid_1<=s_valid&&s_ready&&wr_beat!=0;
            udp_first_1<=wr_beat==1;
            if(s_valid&&s_ready)for(group_index=0;group_index<4;group_index=group_index+1)
                udp_groups[group_index]<=checksum_group(s_data,s_keep,wr_beat==1?2:0,group_index);
            udp_valid_2<=udp_valid_1;udp_first_2<=udp_first_1;
            if(udp_valid_1)udp_partial_sum<=({2'd0,udp_groups[0]}+udp_groups[1])+
                ({2'd0,udp_groups[2]}+udp_groups[3]);
            if(udp_valid_2)udp_sum<=udp_first_2?{12'd0,udp_partial_sum}:udp_sum+udp_partial_sum;
        end
        pseudo_a<={1'b0,packet_src_ip[31:16]}+packet_src_ip[15:0];
        pseudo_b<={1'b0,packet_dst_ip[31:16]}+packet_dst_ip[15:0];
        pseudo_c<=17'd17+udp_length;
        pseudo_sum<=({15'd0,pseudo_a}+pseudo_b)+pseudo_c;
    end
    always @(posedge clk)begin
        if(rst)begin committed<=0;wr_beat<=0;bad<=0;peer_valid<=0;peer_ip<=0;peer_port<=0;peer_mac<=0;malformed_cnt<=0;end_pending<=0;end
        else begin
            if(clear_peer)peer_valid<=0;
            if(end_pending!=0)begin
                end_pending<=end_pending-1'b1;
                if(end_pending==3)checksum_merged<=udp_sum+pseudo_sum;
                if(end_pending==2)begin
                    checksum_ok<=udp_checksum==0||fold(checksum_merged)==16'hffff;
                    frame_ok<=ip_basic_ok&&fold(ip_final_sum)==16'hffff&&udp_length>=40&&udp_length<=8200&&
                        udp_length==ip_total-20&&final_frame_bytes==ip_total+14;
                end
                if(end_pending==1)begin
                    if(pending_bad||(pending_candidate&&(!frame_ok||!checksum_ok)))
                        malformed_cnt<=malformed_cnt+1'b1;
                    else begin
                        frame_length[committed[AW-1:0]]<=final_frame_bytes;
                        udp_payload_length[committed[AW-1:0]]<=udp_length-8;
                        source_ip[committed[AW-1:0]]<=packet_src_ip;
                        source_port[committed[AW-1:0]]<=udp_source;
                        fast_frame[committed[AW-1:0]]<=pending_candidate;
                        committed<=committed+1'b1;
                        if(pending_candidate&&stream_magic_ok&&packet_type==4&&udp_length==40&&
                            (!peer_valid||(peer_ip==packet_src_ip&&peer_port==udp_source)))begin
                            peer_valid<=1;peer_ip<=packet_src_ip;peer_port<=udp_source;peer_mac<=packet_src_mac;
                        end
                        if(pending_candidate&&stream_magic_ok&&packet_type==5&&
                           peer_ip==packet_src_ip&&peer_port==udp_source)peer_valid<=0;
                    end
                end
            end
            if(s_valid&&s_ready)begin
                bad<=bad||s_error||!keep_ok||wr_beat>=288;
                if(wr_beat==0)begin
                    bad<=s_error||!keep_ok;
                    ip_basic_ok<=n16(s_data,12)==16'h0800&&s_data[14*8+:8]==8'h45&&
                        s_data[23*8+:8]==17&&s_data[22*8+:8]!=0&&(n16(s_data,20)&16'h3fff)==0;
                    local_dest<=n48(s_data,0)==LOCAL_MAC;
                    packet_src_mac<=n48(s_data,6);packet_src_ip<=n32(s_data,26);dst_ip_high<=n16(s_data,30);
                    ip_total<=n16(s_data,16);
                    udp_dest<=0;udp_length<=0;udp_checksum<=0;stream_magic_ok<=0;
                end else if(wr_beat==1)begin
                    packet_dst_ip<={dst_ip_high,n16(s_data,0)};
                    local_dest<=local_dest&&{dst_ip_high,n16(s_data,0)}==LOCAL_IP;
                    udp_source<=n16(s_data,2);udp_dest<=n16(s_data,4);
                    udp_length<=n16(s_data,6);udp_checksum<=n16(s_data,8);
                    packet_type<=s_data[13*8+:8];
                    stream_magic_ok<=s_data[10*8+:16]==16'h4753&&s_data[12*8+:8]==1&&s_data[14*8+:16]==0;
                end
                if(s_last)begin
                    wr_beat<=0;bad<=0;
                    end_pending<=6;pending_candidate<=candidate;
                    pending_bad<=bad||s_error||!keep_ok||wr_beat>=288;
                    final_frame_bytes<=current_frame_bytes;
                end else if(wr_beat!=511)wr_beat<=wr_beat+1'b1;
            end
        end
    end
    localparam IDLE=0,META=1,FAST_READ=2,FAST_DRAIN=3,LEGACY_COPY=4;
    localparam FAST_FIFO_DEPTH=4,LEGACY_FIFO_DEPTH=512;
    reg [2:0] state=IDLE;
    reg [15:0] payload_length=0,legacy_frame_length=0;
    reg [8:0] fast_read_issued=0,fast_read_total=0,fast_output_total=0;
    reg [8:0] fast_outputs_made=0;
    reg fast_prev_valid=0;
    reg [255:0] fast_prev=0;
    wire [255:0] bram_data_raw;
    reg [255:0] bram_data0=0,bram_data1=0;
    wire [255:0] bram_data=bram_data1;
    reg bram_valid0=0,bram_valid1=0,bram_valid2=0;
    reg [8:0] legacy_read_issued=0,legacy_read_received=0,legacy_read_total=0;
    wire [8:0] bram_beat=state==LEGACY_COPY?legacy_read_issued:fast_read_issued+1'b1;
    wire [AW+8:0] bram_addr={active_slot,bram_beat};
    reg [AW+8:0] bram_addr_reg=0;
    wire [8:0] fast_fifo_count;
    wire [8:0] legacy_fifo_count;
    reg [255:0] fast_fifo_data[0:FAST_FIFO_DEPTH-1];
    reg [31:0] fast_fifo_keep[0:FAST_FIFO_DEPTH-1];
    reg fast_fifo_last[0:FAST_FIFO_DEPTH-1];
    reg [1:0] fast_wr_ptr=0,fast_rd_ptr=0;
    reg [2:0] fast_count=0;
    reg [289:0] legacy_fifo[0:LEGACY_FIFO_DEPTH-1];
    reg [8:0] legacy_wr_ptr=0,legacy_rd_ptr=0;
    reg [9:0] legacy_count=0;
    wire bram_read_fast=state==FAST_READ&&fast_read_issued<fast_read_total&&
        (fast_count+bram_valid0+bram_valid1+bram_valid2)<FAST_FIFO_DEPTH;
    wire bram_read_legacy=state==LEGACY_COPY&&legacy_read_issued<legacy_read_total;
    wire bram_en=bram_read_fast||bram_read_legacy;
    wire frame_write_en=s_valid&&s_ready;
    assign fast_fifo_count=fast_count;
    assign legacy_fifo_count=legacy_count;
    assign m_valid=fast_count!=0;
    assign m_data=fast_fifo_data[fast_rd_ptr];
    assign m_keep=fast_fifo_keep[fast_rd_ptr];
    assign m_last=fast_fifo_last[fast_rd_ptr];
    assign m_error=1'b0;
    assign legacy_valid=legacy_count!=0;
    assign {legacy_error,legacy_last,legacy_keep,legacy_data}=legacy_fifo[legacy_rd_ptr];
    assign hdr_valid=state==META;
    assign src_ip=source_ip[active_slot];
    assign src_port=source_port[active_slot];
    assign length=payload_length;

    xpm_memory_sdpram #(
        .ADDR_WIDTH_A(AW+9),.ADDR_WIDTH_B(AW+9),.AUTO_SLEEP_TIME(0),
        .BYTE_WRITE_WIDTH_A(8),.CLOCKING_MODE("common_clock"),
        .ECC_MODE("no_ecc"),.MEMORY_INIT_FILE("none"),.MEMORY_PRIMITIVE("block"),
        .MEMORY_SIZE(SLOTS*512*256),.MESSAGE_CONTROL(0),.READ_DATA_WIDTH_B(256),
        .READ_LATENCY_B(1),.READ_RESET_VALUE_B("0"),.USE_EMBEDDED_CONSTRAINT(0),
        .USE_MEM_INIT(0),.WAKEUP_TIME("disable_sleep"),.WRITE_DATA_WIDTH_A(256),
        .WRITE_MODE_B("read_first")
    ) frame_mem_i (
        .clka(clk),.ena(frame_write_en),.wea(32'hffffffff),
        .addra({committed[AW-1:0],wr_beat}),.dina(s_data),
        .injectdbiterra(1'b0),.injectsbiterra(1'b0),
        .clkb(clk),.enb(bram_en),.addrb(bram_addr),.doutb(bram_data_raw),
        .rstb(1'b0),.regceb(1'b1),.sleep(1'b0),.sbiterrb(),.dbiterrb()
    );
    // Downstream ready only removes completed entries from the registered
    // prefetch queue. It cannot reach the BRAM enable.
    always @(posedge clk)begin
        if(rst)begin bram_valid0<=0;bram_valid1<=0;bram_valid2<=0;bram_data0<=0;bram_data1<=0;end
        else begin
            bram_valid0<=bram_en;bram_valid1<=bram_valid0;bram_valid2<=bram_valid1;
            bram_data0<=bram_data_raw;bram_data1<=bram_data0;
        end
    end
    always @(posedge clk)begin
        if(rst)begin
            state<=IDLE;released<=0;active_slot<=0;payload_length<=0;legacy_frame_length<=0;
            fast_read_issued<=0;fast_read_total<=0;fast_output_total<=0;fast_outputs_made<=0;
            fast_prev_valid<=0;fast_prev<=0;
            legacy_read_issued<=0;legacy_read_received<=0;legacy_read_total<=0;
            fast_wr_ptr<=0;fast_rd_ptr<=0;fast_count<=0;
            legacy_wr_ptr<=0;legacy_rd_ptr<=0;legacy_count<=0;
        end else begin
            if(bram_read_fast)fast_read_issued<=fast_read_issued+1'b1;
            if(bram_read_legacy)legacy_read_issued<=legacy_read_issued+1'b1;
            if(bram_valid2&&state==LEGACY_COPY)begin
                legacy_fifo[legacy_wr_ptr]<={1'b0,
                    legacy_read_received+1'b1==legacy_read_total,
                    legacy_frame_length-{legacy_read_received,5'd0}>=32?32'hffffffff:
                        (32'hffffffff>>(32-(legacy_frame_length-{legacy_read_received,5'd0}))),bram_data};
                legacy_wr_ptr<=legacy_wr_ptr+1'b1;
                legacy_read_received<=legacy_read_received+1'b1;
                if(legacy_read_received+1'b1==legacy_read_total)begin
                    released<=released+1'b1;state<=IDLE;
                end
            end
            if(bram_valid2&&state==FAST_READ)begin
                if(!fast_prev_valid)begin fast_prev<=bram_data;fast_prev_valid<=1;end
                else begin
                    fast_fifo_data[fast_wr_ptr]<={bram_data[79:0],fast_prev[255:80]};
                    fast_fifo_keep[fast_wr_ptr]<=payload_length-{fast_outputs_made,5'd0}>=32?32'hffffffff:
                        (32'hffffffff>>(32-(payload_length-{fast_outputs_made,5'd0})));
                    fast_fifo_last[fast_wr_ptr]<=fast_outputs_made+1'b1==fast_output_total;
                    fast_wr_ptr<=fast_wr_ptr+1'b1;
                    fast_outputs_made<=fast_outputs_made+1'b1;
                    fast_prev<=bram_data;
                    if(fast_outputs_made+1'b1==fast_output_total)state<=FAST_DRAIN;
                end
            end
            if(m_valid&&m_ready)begin
                fast_rd_ptr<=fast_rd_ptr+1'b1;
                if(m_last)begin released<=released+1'b1;state<=IDLE;end
            end
            if(legacy_valid&&legacy_ready)legacy_rd_ptr<=legacy_rd_ptr+1'b1;
            case({(bram_valid2&&state==FAST_READ&&fast_prev_valid),(m_valid&&m_ready)})
                2'b10:fast_count<=fast_count+1'b1;
                2'b01:fast_count<=fast_count-1'b1;
                default:fast_count<=fast_count;
            endcase
            case({(bram_valid2&&state==LEGACY_COPY),(legacy_valid&&legacy_ready)})
                2'b10:legacy_count<=legacy_count+1'b1;
                2'b01:legacy_count<=legacy_count-1'b1;
                default:legacy_count<=legacy_count;
            endcase
            case(state)
                IDLE:if(committed!=released)begin
                    active_slot<=released[AW-1:0];
                    payload_length<=udp_payload_length[released[AW-1:0]];
                    legacy_frame_length<=frame_length[released[AW-1:0]];
                    if(fast_frame[released[AW-1:0]])state<=META;
                    else if(legacy_count+((frame_length[released[AW-1:0]]+31)>>5)<=LEGACY_FIFO_DEPTH)begin
                        legacy_read_issued<=0;legacy_read_received<=0;
                        legacy_read_total<=(frame_length[released[AW-1:0]]+31)>>5;
                        state<=LEGACY_COPY;
                    end
                end
                META:if(hdr_ready)begin
                    fast_read_issued<=0;fast_outputs_made<=0;fast_prev_valid<=0;
                    fast_output_total<=(payload_length+31)>>5;
                    fast_read_total<=((payload_length+31)>>5)+1'b1;
                    state<=FAST_READ;
                end
                FAST_READ:begin end
                FAST_DRAIN:begin end
                LEGACY_COPY:begin end
                default:state<=IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
