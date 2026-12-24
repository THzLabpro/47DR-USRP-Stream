set_param general.maxThreads 8
set root [file normalize [file join [file dirname [info script]] ..]]
set reports [file join $root reports ddr_component]
file mkdir $reports
open_project [file join $root build ddr_component ddr_component.xpr]
puts "DDR_IMPL_STATUS=[get_property STATUS [get_runs impl_1]]"
puts "DDR_IMPL_PROGRESS=[get_property PROGRESS [get_runs impl_1]]"
open_checkpoint [file join $root build ddr_component ddr_component.runs impl_1 ddr_bandwidth_top_routed.dcp]
source [file join $root scripts signoff.tcl]
stream_signoff $reports DDR_COMPONENT_ONLY
write_checkpoint -force [file join $root build ddr_component routed.dcp]
write_bitstream -force [file join $root build ddr_component ddr_bandwidth_component.bit]
write_hw_platform -fixed -include_bit -force -file [file join $root build ddr_component ddr_bandwidth_component.xsa]
close_project
puts DDR_COMPONENT_REPORTS_COMPLETE
