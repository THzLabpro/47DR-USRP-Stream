set_param general.maxThreads 8
set root [file normalize [file join [file dirname [info script]] ..]]
open_project [file join $root build ip_probe ip_probe.xpr]
set d [get_ips pl_ddr4]
puts "MEMORY_PARTS [list_property_value CONFIG.C0.DDR4_MemoryPart $d]"
set_property -dict [list CONFIG.C0.DDR4_MemoryPart MT40A512M16HA-083E \
    CONFIG.C0.DDR4_DataWidth 32 CONFIG.C0.DDR4_AxiSelection true \
    CONFIG.C0.DDR4_AxiDataWidth 256 CONFIG.C0.DDR4_AxiAddressWidth 31 \
    CONFIG.C0.DDR4_TimePeriod 833 CONFIG.C0.DDR4_InputClockPeriod 4998 \
    CONFIG.C0.DDR4_CasLatency 17 CONFIG.C0.DDR4_CasWriteLatency 12] $d
generate_target all $d
create_ip -name usp_rf_data_converter -vendor xilinx.com -library ip -module_name stream_rfdc
set r [get_ips stream_rfdc]
set fd [open [file join $root reports rfdc_properties.txt] w]
foreach p [lsort [list_property $r]] {
    if {[string match CONFIG.* $p]} {puts $fd "$p = [get_property $p $r]"}
}
close $fd
close_project
