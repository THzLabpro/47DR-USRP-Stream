"""Generate explicit board integration from the generated IP interfaces."""
from pathlib import Path
import argparse
import re
import json

ROOT = Path(__file__).resolve().parents[1]
BASE = ROOT.parent / 'rf_awg_eth_v1'


def write_if_changed(path, text):
    if not path.exists() or path.read_text(encoding='utf-8') != text:
        path.write_text(text, encoding='utf-8', newline='\n')


def instance(module, name, mapping, parameters=''):
    return f'    {module} {parameters} {name}(\n' + ',\n'.join(
        f'        .{key}({value})' for key, value in mapping.items()) + '\n    );\n'


def ddr_bist_integration(signals):
    widths = dict(awaddr=31, awlen=8, awsize=3, awburst=2, awvalid=1, awready=1,
        wdata=256, wstrb=32, wlast=1, wvalid=1, wready=1, bresp=2, bvalid=1, bready=1,
        araddr=31, arlen=8, arsize=3, arburst=2, arvalid=1, arready=1,
        rdata=256, rresp=2, rlast=1, rvalid=1, rready=1)
    slave_outputs = set('awready wready bresp bvalid arready rdata rresp rlast rvalid'.split())
    handshakes = set('awready wready bvalid arready rvalid'.split())
    text = '    reg bist_selected=0;\n'
    for name in signals:
        width = '' if widths[name] == 1 else f'[{widths[name]-1}:0]'
        text += f'    wire {width} f_{name},b_{name};\n'
        if name in slave_outputs:
            for client, condition in [('f', '!bist_selected'), ('b', 'bist_selected')]:
                expression = f'c0_ddr4_s_axi_{name}'
                if name in handshakes:
                    expression = f'{condition}&&{expression}'
                text += f'    assign {client}_{name}={expression};\n'
        else:
            text += f'    assign c0_ddr4_s_axi_{name}=bist_selected?b_{name}:f_{name};\n'
    text += '''    wire fabric_ddr_idle,bist_idle;
    reg bist_clear_toggle=0,bist_clear_seen=0;
    wire [3:0] bist_config;
    always @(posedge clk_eth)begin
        if(rst_eth)bist_clear_toggle<=0;
        else if(bist_clear)bist_clear_toggle<=!bist_clear_toggle;
    end
    stream_cdc_snapshot #(.WIDTH(4)) bist_config_i(.src_clk(clk_eth),
        .src_data({bist_clear_toggle,bist_mode,bist_enable}),.dest_clk(c0_ddr4_ui_clk),.dest_data(bist_config));
    wire bist_do_clear=bist_config[3]!=bist_clear_seen&&bist_idle&&!bist_config[0];
    always @(posedge c0_ddr4_ui_clk)begin
        if(c0_ddr4_ui_clk_sync_rst)begin bist_selected<=0;bist_clear_seen<=0;end
        else begin
            if(!bist_selected&&bist_config[0]&&fabric_ddr_idle)bist_selected<=1;
            else if(bist_selected&&!bist_config[0]&&bist_idle)bist_selected<=0;
            if(bist_do_clear)bist_clear_seen<=bist_config[3];
        end
    end
    wire [63:0] bist_written_ddr,bist_read_ddr,bist_cycles_ddr,bist_window_written_ddr,bist_window_read_ddr;
    wire [31:0] bist_compare_ddr,bist_axi_ddr;
    stream_cdc_snapshot #(.WIDTH(385)) bist_status_i(.src_clk(c0_ddr4_ui_clk),
        .src_data({bist_selected||!bist_idle,bist_axi_ddr,bist_compare_ddr,bist_window_read_ddr,
            bist_window_written_ddr,bist_cycles_ddr,bist_read_ddr,bist_written_ddr}),.dest_clk(clk_eth),
        .dest_data({bist_busy,bist_axi_errors,bist_compare_errors,bist_window_read,
            bist_window_written,bist_cycles,bist_read_bytes,bist_written_bytes}));
'''
    mapping = dict(clk='c0_ddr4_ui_clk',rst='c0_ddr4_ui_clk_sync_rst',
        enable='bist_selected&&bist_config[0]',clear='bist_do_clear',mode='bist_config[2:1]',
        calibrated='c0_init_calib_complete',idle='bist_idle',written_bytes='bist_written_ddr',
        read_bytes='bist_read_ddr',cycles='bist_cycles_ddr',window_written_bytes='bist_window_written_ddr',
        window_read_bytes='bist_window_read_ddr',compare_errors='bist_compare_ddr',axi_errors='bist_axi_ddr')
    mapping.update({'axi_'+name:'b_'+name for name in signals})
    return text+instance('stream_ddr_bist', 'bist_i', mapping)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--top-only', action='store_true', help='Use staged IP and constraints')
    args = parser.parse_args()
    wrapper = (ROOT / 'build/system/generated/sources_1/bd/system/hdl/system_wrapper.v').read_text()
    bd_ports = re.findall(r'^  (input|output|inout)\s*(\[[^]]+\])?(\w+);', wrapper, re.M)
    if len(bd_ports) < 90:
        raise RuntimeError('Unexpected system wrapper')
    ddr = (ROOT / 'rtl/ddr_bandwidth_top.sv').read_text()
    ddr_ports = re.findall(r'^    (input|output|inout) wire\s*(\[[^]]+\])?\s*(c0_\w+)', ddr, re.M)
    external = [f'    {direction} wire {width} {name}' for direction, width, name in bd_ports
                if name.startswith(('vin', 'vout', 'adc1_clk', 'dac2_clk', 'sysref_in'))]
    external += [f'    {direction} wire {width} {name}' for direction, width, name in ddr_ports]
    external += ['    input wire pl_clk_p,input wire pl_clk_n,input wire pl_sysref_p,input wire pl_sysref_n',
                 '    input wire qsfp2_refclk_p,input wire qsfp2_refclk_n',
                 '    input wire [3:0] qsfp2_rx_p,qsfp2_rx_n,output wire [3:0] qsfp2_tx_p,qsfp2_tx_n',
                 '    output wire qsfp2_reset_n,qsfp2_lpmode,qsfp2_modsel_n', '    output wire [1:0] led']
    body = '`timescale 1ns/1ps\n`default_nettype none\nmodule stream_top(\n' + ',\n'.join(external) + '\n);\n'
    physical = {name for _, _, name in bd_ports if name.startswith(('vin', 'vout', 'adc1_clk', 'dac2_clk', 'sysref_in'))}
    for _, width, name in bd_ports:
        if name not in physical:
            body += f'    wire {width} {name};\n'
    for declaration in re.findall(r'^    wire\s+(?:\[[^]]+\])?\s*c0_\w+;', ddr, re.M):
        body += declaration + '\n'
    body += '''    wire reference_clock,sysref_raw;
    IBUFDS reference_i(.I(pl_clk_p),.IB(pl_clk_n),.O(reference_clock));
    IBUFDS sysref_i(.I(pl_sysref_p),.IB(pl_sysref_n),.O(sysref_raw));
    reg [11:0] reset_counter=0;
    reg power_on_reset=1;
    always @(posedge reference_clock)begin
        if(!reset_counter[11])reset_counter<=reset_counter+1'b1;
        if(reset_counter[11])power_on_reset<=0;
    end
    xpm_cdc_single #(.DEST_SYNC_FF(3),.SRC_INPUT_REG(0)) adc_sysref_i(
        .src_clk(1'b0),.src_in(sysref_raw),.dest_clk(adc_capture_clk),.dest_out(user_sysref_adc_0));
    xpm_cdc_single #(.DEST_SYNC_FF(3),.SRC_INPUT_REG(0)) dac_sysref_i(
        .src_clk(1'b0),.src_in(sysref_raw),.dest_clk(data_clk),.dest_out(user_sysref_dac_0));
    wire clk_eth,rst_eth,config_done;
    wire [1:0] ps_status;
    wire mb_alive,mb_busy,mb_busy_ps;
    wire [31:0] mb_req_cmd,mb_req_arg0,mb_req_arg1,mb_req_cmd_ps,mb_req_arg0_ps,mb_req_arg1_ps;
    wire [31:0] mb_commit_ps,mb_resp0_ps,mb_resp1_ps;
    wire [31:0] mb_commit,mb_resp0,mb_resp1;
    reg [95:0] mb_response_hold=0;
    always @(posedge fclk_100m)begin
        if(!host_resetn)mb_response_hold<=0;
        else if(mb_commit_ps[0])mb_response_hold<={mb_commit_ps,mb_resp0_ps,mb_resp1_ps};
    end
    stream_cdc_snapshot #(.WIDTH(97)) mb_request_i(.src_clk(clk_eth),
        .src_data({mb_busy,mb_req_cmd,mb_req_arg0,mb_req_arg1}),.dest_clk(fclk_100m),
        .dest_data({mb_busy_ps,mb_req_cmd_ps,mb_req_arg0_ps,mb_req_arg1_ps}));
    stream_cdc_snapshot #(.WIDTH(96)) mb_response_i(.src_clk(fclk_100m),
        .src_data(mb_response_hold),.dest_clk(clk_eth),.dest_data({mb_commit,mb_resp0,mb_resp1}));
    stream_cdc_snapshot #(.WIDTH(2)) ps_status_i(.src_clk(fclk_100m),.src_data({mb_alive,config_done}),
        .dest_clk(clk_eth),.dest_data(ps_status));
    wire calibrated_eth;
    xpm_cdc_single #(.DEST_SYNC_FF(3),.SRC_INPUT_REG(1)) calibration_cdc_i(
        .src_clk(c0_ddr4_ui_clk),.src_in(c0_init_calib_complete),.dest_clk(clk_eth),.dest_out(calibrated_eth));
    wire enable,clear_stream,digital_loopback,stop_on_gap,static_arp_enable;
    wire tx_enable,rx_enable,rx_link_loss,endpoint_tx_idle;
    wire [31:0] wide_rx_malformed_cnt,endpoint_malformed_cnt,ingress_malformed_cnt,mac_rx_overflow_cnt;
    wire wide_mode,bist_enable,bist_clear,bist_busy;wire [1:0] bist_mode;
    wire [63:0] bist_written_bytes,bist_read_bytes,bist_cycles,bist_window_written,bist_window_read;
    wire [31:0] bist_compare_errors,bist_axi_errors;
    wire [1:0] rate_mode;wire [31:0] start_watermark,static_peer_ip;wire [47:0] static_peer_mac;
    wire [31:0] credit_interval,credit_packets,credit_low_watermark,credit_high_watermark;
    wire running,halted,armed,busy,stop_request,force_credit,session_active;
    wire [31:0] underflow_cnt,overflow_cnt,seq_err_cnt,axi_error_cnt,level_bytes,free_bytes;
    wire [63:0] consumed_samples;
    wire [31:0] s_awaddr,s_wdata,s_araddr,s_rdata;wire [3:0] s_wstrb;
    wire s_awvalid,s_awready,s_wvalid,s_wready,s_bvalid,s_bready,s_arvalid,s_arready,s_rvalid,s_rready;
    wire [1:0] s_bresp,s_rresp;
    wire [255:0] stream_tx_data,stream_rx_data,dac_data,adc_data;
    wire [31:0] stream_tx_keep,stream_rx_keep;
    wire stream_tx_valid,stream_tx_ready,stream_tx_last,stream_rx_valid,stream_rx_ready,stream_rx_last;
    wire dac_valid,dac_ready;
    wire adc_paired_valid,adc_pair_fault,adc_pair_fault_eth,adc_pair_fault_sync;
    wire [31:0] adc_pair_errors_adc,adc_pair_errors;
    wire [2:0] pair_config;reg pair_clear_toggle=0,pair_enable_previous=0,pair_clear_seen=0;
    always @(posedge clk_eth)begin
        if(rst_eth)begin pair_clear_toggle<=0;pair_enable_previous<=0;end
        else begin
            pair_enable_previous<=enable;
            if(clear_stream||(enable&&!pair_enable_previous))pair_clear_toggle<=!pair_clear_toggle;
        end
    end
    stream_cdc_snapshot #(.WIDTH(3)) pair_config_i(.src_clk(clk_eth),
        .src_data({digital_loopback,pair_clear_toggle,armed&&rx_enable}),.dest_clk(adc_capture_clk),.dest_data(pair_config));
    always @(posedge adc_capture_clk)begin
        if(!adc_axis_resetn)pair_clear_seen<=0;else pair_clear_seen<=pair_config[1];
    end
    stream_iq_pair adc_pair_i(.clk(adc_capture_clk),.rst(!adc_axis_resetn),
        .enable(pair_config[0]&&!pair_config[2]),.clear(pair_config[1]!=pair_clear_seen),
        .i_data(m30_axis_tdata),.q_data(m31_axis_tdata),.i_valid(m30_axis_tvalid),.q_valid(m31_axis_tvalid),
        .m_data(adc_data),.m_valid(adc_paired_valid),.fault(adc_pair_fault),.errors(adc_pair_errors_adc));
    stream_cdc_snapshot #(.WIDTH(33)) pair_status_i(.src_clk(adc_capture_clk),
        .src_data({adc_pair_fault,adc_pair_errors_adc}),.dest_clk(clk_eth),.dest_data({adc_pair_fault_sync,adc_pair_errors}));
    wire endpoint_stop_request;
    assign adc_pair_fault_eth=rx_enable&&adc_pair_fault_sync;
    assign stop_request=endpoint_stop_request||rx_link_loss||(adc_pair_fault_eth&&!digital_loopback);
    assign s30_axis_tdata=dac_data;assign s30_axis_tvalid=dac_valid;assign dac_ready=s30_axis_tready;
    assign led={halted||axi_error_cnt!=0,calibrated_eth&&ps_status[0]};
'''
    bd = {name: name for _, _, name in bd_ports}
    for lane in ['00', '10', '20']:
        body += f"    assign s{lane}_axis_tdata=256'd0;assign s{lane}_axis_tvalid=1'b1;\n"
    for lane in ['00','01','10','11','20','21','30','31']:
        body += f"    assign m{lane}_axis_tready=1'b1;\n"
    body += instance('system_wrapper', 'ps_rf_i', bd)
    body += '''    wire dci_locked,dci_locked_ref;
    reg ddr_sys_rst=1'b1;
    DCIRESET dci_reset_i(.RST(power_on_reset),.LOCKED(dci_locked));
    xpm_cdc_single #(.DEST_SYNC_FF(3),.SRC_INPUT_REG(0)) dci_lock_cdc_i(
        .src_clk(1'b0),.src_in(dci_locked),.dest_clk(reference_clock),.dest_out(dci_locked_ref));
    always @(posedge reference_clock)ddr_sys_rst<=power_on_reset||!dci_locked_ref;
'''
    match = re.search(r'    pl_ddr4 memory_i\((.*?)\n    \);', ddr, re.S)
    memory_connections = match[1].replace('.dbg_clk(dbg_clk)', '.dbg_clk()').replace('.dbg_bus(dbg_bus)', '.dbg_bus()')
    memory_connections = memory_connections.replace('.sys_rst(power_on_reset)', '.sys_rst(ddr_sys_rst)')
    body += '    pl_ddr4 memory_i(' + memory_connections + '\n    );\n'
    body += instance('user_control_v22', 'ps_registers_i', {
        'mb_busy':'mb_busy_ps', 'mb_req_cmd':'mb_req_cmd_ps', 'mb_req_arg0':'mb_req_arg0_ps', 'mb_req_arg1':'mb_req_arg1_ps',
        'mb_alive':'mb_alive','mb_commit':'mb_commit_ps','mb_resp0':'mb_resp0_ps','mb_resp1':'mb_resp1_ps',
        'axi_gp_clk':'fclk_100m','axi_rst':'!host_resetn',
        **{name:name for name in ['up_wreq','up_waddr','up_wdata','up_wack','up_rreq','up_raddr','up_rdata','up_rack']},
        'mtime_start':'','pps_select':'','clock_1pps':'','phase':'','rf_mode':'','config_done':'config_done',
        'adc_freeze':'','adc_clear_ov':'','sdr_info':"32'h47535431",'fw_ver':"32'hD4B42026",
        'adc_over_volt':"8'd0",'dev_clk_locked':'rf_resetn'})
    ctl = {name:name for name in ['s_awaddr','s_awvalid','s_awready','s_wdata','s_wstrb','s_wvalid','s_wready',
        's_bresp','s_bvalid','s_bready','s_araddr','s_arvalid','s_arready','s_rdata','s_rresp','s_rvalid','s_rready',
        'halted','underflow_cnt','overflow_cnt','seq_err_cnt','axi_error_cnt','level_bytes','free_bytes','consumed_samples','adc_pair_errors',
        'enable','digital_loopback','stop_on_gap','rate_mode','start_watermark','static_arp_enable','static_peer_ip','static_peer_mac',
        'wide_mode','credit_interval','credit_packets','credit_low_watermark','credit_high_watermark',
        'wide_rx_malformed_cnt','endpoint_malformed_cnt','ingress_malformed_cnt','mac_rx_overflow_cnt',
        'tx_enable','rx_enable',
        'bist_enable','bist_clear','bist_busy','bist_mode','bist_written_bytes','bist_read_bytes','bist_cycles',
        'bist_window_written','bist_window_read','bist_compare_errors','bist_axi_errors',
        'clear_stream','mb_busy','mb_req_cmd','mb_req_arg0','mb_req_arg1','mb_commit','mb_resp0','mb_resp1']}
    ctl.update(clk='clk_eth',rst='rst_eth',ps_ready='ps_status[0]',mb_alive='ps_status[1]',calibrated='calibrated_eth',running='busy')
    body += instance('stream_control', 'control_i', ctl)
    axi_signals = 'awaddr awlen awsize awburst awvalid awready wdata wstrb wlast wvalid wready bresp bvalid bready araddr arlen arsize arburst arvalid arready rdata rresp rlast rvalid rready'.split()
    body += ddr_bist_integration(axi_signals)
    fabric = {name:name for name in ['enable','clear_stream','stop_request','tx_enable','rx_enable','digital_loopback','stop_on_gap','rate_mode','start_watermark',
        'dac_data','dac_valid','dac_ready','adc_data','running','halted','armed','busy','underflow_cnt','overflow_cnt','seq_err_cnt',
        'axi_error_cnt','level_bytes','free_bytes','consumed_samples']}
    fabric.update(session_active='session_active',eth_clk='clk_eth',eth_rst='rst_eth',ddr_clk='c0_ddr4_ui_clk',ddr_rst='c0_ddr4_ui_clk_sync_rst',net_tx_idle='endpoint_tx_idle',
        dac_clk='data_clk',adc_clk='adc_capture_clk',rf_rst='!rf_resetn',adc_rst='!adc_axis_resetn',calibrated='c0_init_calib_complete',
        adc_valid='adc_paired_valid',ddr_idle='fabric_ddr_idle',malformed_cnt='ingress_malformed_cnt')
    body += '''    wire [255:0] ep_to_fab_data;wire [31:0] ep_to_fab_keep;
    wire ep_to_fab_valid,ep_to_fab_ready,ep_to_fab_last;
    stream_axis_skid #(.DATA_WIDTH(256),.KEEP_WIDTH(32),.USER_WIDTH(1)) ep_tx_skid_i(
        .clk(clk_eth),.rst(rst_eth||clear_stream),
        .s_data(stream_tx_data),.s_keep(stream_tx_keep),.s_valid(stream_tx_valid),
        .s_ready(stream_tx_ready),.s_last(stream_tx_last),.s_user(1'b0),
        .m_data(ep_to_fab_data),.m_keep(ep_to_fab_keep),.m_valid(ep_to_fab_valid),
        .m_ready(ep_to_fab_ready),.m_last(ep_to_fab_last),.m_user());
'''
    fabric.update({name:'ep_to_fab_'+name[3:] for name in ['tx_data','tx_keep','tx_valid','tx_ready','tx_last']})
    fabric.update({name:'stream_'+name for name in ['rx_data','rx_keep','rx_valid','rx_ready','rx_last']})
    fabric.update({'axi_'+s:'f_'+s for s in axi_signals})
    body += instance('stream_fabric','fabric_i',fabric)
    # Two independent UDP application ports. Only data payloads change width.
    app_ports = {}
    for p in ['', 'bulk_', 'wide_']:
        for side in ['rx','tx']:
            for name,width in [('hdr_valid',''),('hdr_ready',''),('src_ip' if side=='rx' else 'dst_ip','[31:0]'),
                ('src_port' if side=='rx' else 'dst_port','[15:0]'),('length','[15:0]'),('payload_tdata','[63:0]'),
                ('payload_tkeep','[7:0]'),('payload_tvalid',''),('payload_tready',''),('payload_tlast',''),('payload_tuser','')]:
                if p == 'wide_' and name == 'payload_tdata':width='[255:0]'
                if p == 'wide_' and name == 'payload_tkeep':width='[31:0]'
                key=p+side+'_'+name;app_ports[key]=key;body+=f'    wire {width} {key};\n'
    network = {name:name for name in ['qsfp2_refclk_p','qsfp2_refclk_n','qsfp2_rx_p','qsfp2_rx_n','qsfp2_tx_p','qsfp2_tx_n',
        'qsfp2_reset_n','qsfp2_lpmode','qsfp2_modsel_n','static_arp_enable','static_peer_ip','static_peer_mac','clk_eth','rst_eth']}
    network.update(sys_reset='power_on_reset',wide_enable='wide_mode',clear_peer='!armed&&endpoint_tx_idle',
                   wide_malformed_cnt='wide_rx_malformed_cnt',rx_link_loss='rx_link_loss',
                   mac_rx_overflow_cnt='mac_rx_overflow_cnt',**app_ports)
    network.update({name:'' for name in ['rx_gt_locked','rx_aligned','rx_frames','rx_udp_9100','rx_udp_9101','rx_udp_other','rx_non_ip','tx_frames']})
    body += instance('awg_eth_core','network_i',network)
    bridge = {key:value for key,value in app_ports.items() if not key.startswith(('bulk_','wide_'))}
    bridge.update(clk_eth='clk_eth',rst_eth='rst_eth',host_clk='clk_eth',host_resetn='!rst_eth')
    bridge.update({'m_'+name:'s_'+name for name in ['awaddr','awvalid','awready','wdata','wstrb','wvalid','wready','bresp','bvalid','bready','araddr','arvalid','arready','rdata','rresp','rvalid','rready']})
    body += instance('awg_eth_bridge','control_bridge_i',bridge,
                     "#(.BUILD_ID(32'hD4B42026),.MAX_WORDS(256),.RX_FIFO_DEPTH(4096),.TX_FIFO_DEPTH(4096))")
    body += '''    wire [255:0] endpoint_rx_data,endpoint_tx_data,credit_data;
    wire [31:0] endpoint_rx_keep,endpoint_tx_keep,credit_keep;
    wire endpoint_rx_valid,endpoint_rx_ready,endpoint_rx_last,endpoint_rx_error;
    wire endpoint_tx_valid,endpoint_tx_ready,endpoint_tx_last,credit_valid,credit_ready,credit_last;
    wire [255:0] narrow_rx_data;wire [31:0] narrow_rx_keep;
    wire narrow_rx_valid,narrow_rx_ready,narrow_rx_last,narrow_rx_error,narrow_tx_ready;
    assign endpoint_rx_data=wide_mode?wide_rx_payload_tdata:narrow_rx_data;
    assign endpoint_rx_keep=wide_mode?wide_rx_payload_tkeep:narrow_rx_keep;
    assign endpoint_rx_valid=wide_mode?wide_rx_payload_tvalid:narrow_rx_valid;
    assign endpoint_rx_last=wide_mode?wide_rx_payload_tlast:narrow_rx_last;
    assign endpoint_rx_error=wide_mode?wide_rx_payload_tuser:narrow_rx_error;
    assign narrow_rx_ready=!wide_mode&&endpoint_rx_ready;
    assign wide_rx_payload_tready=wide_mode&&endpoint_rx_ready;
    assign wide_tx_payload_tdata=endpoint_tx_data;assign wide_tx_payload_tkeep=endpoint_tx_keep;
    assign wide_tx_payload_tvalid=wide_mode&&endpoint_tx_valid;
    assign wide_tx_payload_tlast=endpoint_tx_last;assign wide_tx_payload_tuser=0;
    assign endpoint_tx_ready=wide_mode?wide_tx_payload_tready:narrow_tx_ready;
'''
    body += instance('axis64_to_axis256','data_upsizer_i',{'clk':'clk_eth','rst':'rst_eth',
        **{'s_t'+n:'bulk_rx_payload_t'+n for n in ['data','keep','valid','ready','last','user']},
        **{'m_t'+n:'narrow_rx_'+n for n in ['data','keep','valid','ready','last']},'m_tuser':'narrow_rx_error'})
    body += instance('axis256_to_axis64','data_downsizer_i',{'clk':'clk_eth','rst':'rst_eth',
        **{'m_t'+n:'bulk_tx_payload_t'+n for n in ['data','keep','valid','ready','last','user']},
        **{'s_t'+n:'endpoint_tx_'+n for n in ['data','keep','last']},'s_tvalid':'endpoint_tx_valid&&!wide_mode',
        's_tready':'narrow_tx_ready','s_tuser':"1'b0"})
    endpoint = {name:name for name in ['stop_request','force_credit','session_active','credit_data','credit_keep','credit_valid','credit_ready','credit_last']}
    endpoint['stop_request']='endpoint_stop_request'
    endpoint.update(clk='clk_eth',rst='rst_eth',arm='armed',rx_data_enable='tx_enable',
                    tx_idle='endpoint_tx_idle',malformed_cnt='endpoint_malformed_cnt')
    for side in ['rx','tx']:
        for name,width in [('hdr_valid',''),('hdr_ready',''),('src_ip' if side=='rx' else 'dst_ip','[31:0]'),
                           ('src_port' if side=='rx' else 'dst_port','[15:0]'),('length','[15:0]')]:
            key=side+'_'+name;wire='endpoint_'+key
            body+=f'    wire {width} {wire};\n';endpoint[key]=wire
            if (side=='rx' and name!='hdr_ready') or (side=='tx' and name=='hdr_ready'):
                body+=f'    assign {wire}=wide_mode?wide_{key}:bulk_{key};\n'
            else:
                for prefix,gate in [('wide_','wide_mode'),('bulk_','!wide_mode')]:
                    value=f'{gate}&&{wire}' if name in ('hdr_valid','hdr_ready') else wire
                    body+=f'    assign {prefix}{key}={value};\n'
    endpoint.update({side+'_'+name:'endpoint_'+side+'_'+name for side in ['rx','tx'] for name in ['data','keep','valid','ready','last']})
    endpoint['rx_error']='endpoint_rx_error'
    endpoint.update({side+'_stream_'+name:'stream_'+('tx' if side=='tx' else 'rx')+'_'+name
                     for side in ['rx','tx'] for name in ['data','keep','valid','ready','last']})
    body += instance('stream_udp_endpoint','endpoint_i',endpoint)
    body += instance('stream_credit','credit_i',dict(clk='clk_eth',rst='rst_eth||clear_stream',enable='session_active',force_update='force_credit',
        interval_cycles='credit_interval',packet_interval='credit_packets',
        packet_event='stream_tx_valid&&stream_tx_ready&&stream_tx_last',
        low_watermark='credit_low_watermark',high_watermark='credit_high_watermark',
        consumed_samples='consumed_samples',ddr_free_bytes="{32'd0,free_bytes}",ddr_level_bytes="{32'd0,level_bytes}",
        underflow_cnt='underflow_cnt',overflow_cnt='overflow_cnt',seq_err_cnt='seq_err_cnt',
        **{'m_'+n:'credit_'+n for n in ['data','keep','valid','ready','last']}))
    body += 'endmodule\n`default_nettype wire\n'
    write_if_changed(ROOT/'rtl/stream_top.sv', body)
    if args.top_only:
        print('STREAM_TOP_GENERATED (staged inputs)')
        return
    target=ROOT/'rtl/user_control_v22.v'
    if not target.exists():
        target.write_bytes((BASE/'rtl/v22_split/user_control_v22.v').read_bytes())
    for name in ['optical_port2','demo_management_clock']:
        source=BASE/f'ip/eth/{name}/{name}.xci'
        config=json.loads(source.read_text(encoding='utf-8-sig'))
        # Both modern XCI metadata and legacy runtime OUTPUTDIR carry paths.
        generated=f'../../../build/eth_generated/{name}'
        config['ip_inst']['gen_directory']=generated
        config['ip_inst']['parameters']['runtime_parameters']['IPCONTEXT'][0]['value']='IP_Flow'
        config['ip_inst']['parameters']['runtime_parameters']['OUTPUTDIR'][0]['value']=generated
        text=json.dumps(config,indent=2)
        dest=ROOT/f'ip/eth/{name}/{name}.xci';dest.parent.mkdir(parents=True,exist_ok=True)
        write_if_changed(dest, text)
        resolved=(dest.parent/generated).resolve()
        if not resolved.is_relative_to(ROOT):raise RuntimeError(f'IP output escapes project: {resolved}')
    write_if_changed(ROOT/'constraints/eth_board.xdc', (BASE/'constraints/eth/awg_eth_core.xdc').read_text(encoding='utf-8-sig'))
    board=(ROOT/'constraints/ddr_board.xdc').read_text()
    board+='\nset_property -dict {PACKAGE_PIN E14 IOSTANDARD LVPECL} [get_ports pl_sysref_p]\n'
    board+='set_property -dict {PACKAGE_PIN D14 IOSTANDARD LVPECL} [get_ports pl_sysref_n]\n'
    # SYSREF is asynchronous input data for XPM synchronizers. It does not
    # clock a register in this design and therefore is not a primary clock.
    write_if_changed(ROOT/'constraints/stream_board.xdc', board)
    print(f'STREAM_TOP_GENERATED bd_ports={len(bd_ports)} ddr_physical_ports={len(ddr_ports)}')


if __name__=='__main__':main()
