set_param general.maxThreads 8
set root [file normalize [file join [file dirname [info script]] ..]]
set reports [file join $root reports ddr_component]
file mkdir $reports
create_project ddr_component [file join $root build ddr_component] -part xczu47dr-fsve1156-2-i -force
import_ip -files [file join $root build ip_probe ip_probe.srcs sources_1 ip pl_ddr4 pl_ddr4.xci]
generate_target all [get_ips pl_ddr4]
add_files [list [file join $root rtl stream_fifo.sv] [file join $root rtl stream_axi_ring.sv] [file join $root rtl ddr_bandwidth_top.sv]]
add_files -fileset constrs_1 [file join $root constraints ddr_board.xdc]
set_property top ddr_bandwidth_top [current_fileset]
update_compile_order -fileset sources_1
launch_runs synth_1 -jobs 2
wait_on_run synth_1
if {![string match {*Complete*} [get_property STATUS [get_runs synth_1]]]} {error "DDR synthesis failed"}
open_run synth_1
report_utilization -file [file join $reports utilization_synth.rpt]
report_cdc -details -file [file join $reports cdc_synth.rpt]
write_checkpoint -force [file join $root build ddr_component post_synth.dcp]
close_design
set_property STEPS.PHYS_OPT_DESIGN.IS_ENABLED true [get_runs impl_1]
set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED false [get_runs impl_1]
launch_runs impl_1 -to_step route_design -jobs 2
wait_on_run impl_1
if {![file exists [file join $root build ddr_component ddr_component.runs impl_1 ddr_bandwidth_top_routed.dcp]]} {error "DDR route checkpoint missing"}
open_run impl_1
source [file join $root scripts signoff.tcl]
stream_signoff $reports DDR_COMPONENT_ONLY
write_checkpoint -force [file join $root build ddr_component routed.dcp]
write_bitstream -force [file join $root build ddr_component ddr_bandwidth_component.bit]
write_hw_platform -fixed -include_bit -force -file [file join $root build ddr_component ddr_bandwidth_component.xsa]
close_project
puts "DDR_COMPONENT_BUILD_COMPLETE"
