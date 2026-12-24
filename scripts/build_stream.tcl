set_param general.maxThreads 8
set root [file normalize [file join [file dirname [info script]] ..]]
set reports [file join $root reports system]
file mkdir $reports
open_project [file join $root build system vivado d0_clock_probe.xpr]
proc stream_export_platform {root} {
    # A project-mode XSA with an embedded bitstream reads the completed
    # implementation run, so direct write_bitstream alone is insufficient.
    launch_runs impl_1 -to_step write_bitstream -jobs 2
    wait_on_run impl_1
    if {![string match {*Complete*} [get_property STATUS [get_runs impl_1]]]} {
        error "System bitstream generation failed"
    }
    set run_bit [file join [get_property DIRECTORY [get_runs impl_1]] stream_top.bit]
    file copy -force $run_bit [file join $root build system rf_usrp_stream_v1.bit]
    open_run impl_1
    write_hw_platform -fixed -include_bit -force -file [file join $root build system rf_usrp_stream_v1.xsa]
}
if {[llength $argv] && [lindex $argv 0] eq "export-only"} {
    open_run impl_1
    source [file join $root scripts signoff.tcl]
    stream_signoff $reports FULL_STAGE_A_AND_WIDE_SYSTEM
    close_design
    stream_export_platform $root
    close_project
    puts "STREAM_SYSTEM_BUILD_COMPLETE"
    exit
}
set_property XPM_LIBRARIES {XPM_CDC XPM_FIFO XPM_MEMORY} [current_project]
foreach name {optical_port2 demo_management_clock optical_port1_clk_wiz_0} {
    if {![llength [get_ips -quiet $name]]} {add_files [file join $root ip eth $name $name.xci]}
    generate_target all [get_ips $name]
}
if {![llength [get_ips -quiet pl_ddr4]]} {
    import_ip -files [file join $root build ip_probe ip_probe.srcs sources_1 ip pl_ddr4 pl_ddr4.xci]
}
generate_target all [get_ips pl_ddr4]
foreach f [glob -nocomplain -directory [file join $root rtl] *.sv *.v] {
    if {[file tail $f] eq "ddr_bandwidth_top.sv"} {continue}
    add_files -norecurse $f
}
foreach f [glob -directory [file join $root rtl eth] *.v *.sv] {add_files -norecurse $f}
foreach dir {v3_qsfp2 vendor/verilog-ethernet/rtl vendor/verilog-ethernet/lib/axis/rtl} {
    foreach f [glob -nocomplain -directory [file join $root rtl eth $dir] *.v *.sv] {add_files -norecurse $f}
}
set wrapper [file join $root build system generated sources_1 bd system hdl system_wrapper.v]
add_files -norecurse $wrapper
add_files -fileset constrs_1 [list [file join $root constraints stream_board.xdc] [file join $root constraints eth_board.xdc]]
set_property top stream_top [current_fileset]
update_compile_order -fileset sources_1
report_compile_order -used_in synthesis -file [file join $reports compile_order.rpt]
report_ip_status -file [file join $reports ip_status.rpt]
if {[llength $argv] && [lindex $argv 0] eq "elaborate"} {
    synth_design -rtl -top stream_top -part xczu47dr-fsve1156-2-i
    report_drc -file [file join $reports elaborated_drc.rpt]
    puts "STREAM_ELABORATION_COMPLETE"
    exit
}
# Reset only the top-level run. Completed OOC IP checkpoints remain reusable.
if {[get_property STATUS [get_runs synth_1]] ne "Not started"} {reset_run synth_1}
launch_runs synth_1 -jobs 2
wait_on_run synth_1
if {![string match {*Complete*} [get_property STATUS [get_runs synth_1]]]} {error "System synthesis failed"}
open_run synth_1
report_utilization -file [file join $reports utilization_synth.rpt]
report_cdc -details -file [file join $reports cdc_synth.rpt]
report_timing_summary -delay_type min_max -max_paths 20 -file [file join $reports timing_synth.rpt]
check_timing -verbose -file [file join $reports timing_checks_synth.rpt]
write_checkpoint -force [file join $root build system post_synth.dcp]
write_hw_platform -fixed -force -file [file join $root build system stream_pre_route.xsa]
close_design
set_property STEPS.PHYS_OPT_DESIGN.IS_ENABLED true [get_runs impl_1]
set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED false [get_runs impl_1]
launch_runs impl_1 -to_step route_design -jobs 2
wait_on_run impl_1
if {![string match {*Complete*} [get_property STATUS [get_runs impl_1]]]} {error "System implementation failed"}
open_run impl_1
write_checkpoint -force [file join $root build system routed.dcp]
source [file join $root scripts signoff.tcl]
stream_signoff $reports FULL_STAGE_A_AND_WIDE_SYSTEM
close_design
stream_export_platform $root
close_project
puts "STREAM_SYSTEM_BUILD_COMPLETE"
