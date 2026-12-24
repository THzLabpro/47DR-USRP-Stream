set_param general.maxThreads 8
set root [file normalize [file join [file dirname [info script]] ..]]
create_project ip_probe [file join $root build ip_probe] -part xczu47dr-fsve1156-2-i -force
puts "TOOL_VERSION [version -short]"
puts "DDR_IPDEFS [get_ipdefs -all *:ddr4:*]"
puts "RFDC_IPDEFS [get_ipdefs -all *:usp_rf_data_converter:*]"
create_ip -name ddr4 -vendor xilinx.com -library ip -module_name pl_ddr4
set fd [open [file join $root reports ddr4_ip_properties.txt] w]
foreach p [lsort [list_property [get_ips pl_ddr4]]] {
    if {[string match CONFIG.* $p]} {puts $fd "$p = [get_property $p [get_ips pl_ddr4]]"}
}
close $fd
close_project
