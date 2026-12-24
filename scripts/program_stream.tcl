# XSCT volatile programming only. Does not write flash.
# -check-only validates dependencies without any target connection.
set script_dir [file normalize [file dirname [info script]]]
set package $script_dir
set bit_name rf_usrp_stream_v1.bit
set elf_name rf_usrp_stream_init.elf
set server ""
set serial ""
set check_only 0
for {set i 0} {$i < [llength $argv]} {incr i} {
    set option [lindex $argv $i]
    if {$option eq "-check-only"} {set check_only 1; continue}
    if {$option ni {-package -bit -elf -server -jtag_serial}} {error "Unknown option $option"}
    incr i
    if {$i >= [llength $argv]} {error "Missing value for $option"}
    set value [string trim [lindex $argv $i]]
    if {$value eq ""} {error "Empty value for $option"}
    switch -- $option {
        -package {set package [file normalize $value]}
        -bit {set bit_name $value}
        -elf {set elf_name $value}
        -server {set server $value}
        -jtag_serial {set serial $value}
    }
}
set bit [file join $package $bit_name]
set elf [file join $package $elf_name]
set init [file join $package psu_init.tcl]
set metadata [file join $package init_protocol.txt]
foreach path [list $bit $elf $init $metadata] {
    if {![file isfile $path]} {error "Missing required file $path"}
}
set fd [open $metadata r]
try {set text [read $fd]} finally {close $fd}
set protocol [dict create]
foreach line [split $text \n] {
    set line [string trim $line]
    if {$line eq ""} continue
    if {![regexp {^([a-z_]+) (0x[0-9a-fA-F]+|[0-9]+)$} $line -> key value]} {
        error "Invalid initialization metadata"
    }
    dict set protocol $key $value
}
foreach key {protocol_version awg_clock_ready awg_pl_program_ack} {
    if {![dict exists $protocol $key]} {error "Missing metadata field $key"}
}
if {[dict get $protocol protocol_version] != 1} {error "Unsupported initialization protocol"}
if {$check_only} {
    puts "PROGRAM_DEPENDENCIES_PASS bit=$bit elf=$elf hardware_access=0"
    return
}
proc select_target_checked {pattern serial} {
    set matches {}
    foreach target [targets -target-properties] {
        if {![dict exists $target name] || ![string match $pattern [dict get $target name]]} continue
        set cable [expr {[dict exists $target jtag_cable_serial] ? [dict get $target jtag_cable_serial] : ""}]
        if {$serial eq "" || $cable eq $serial} {lappend matches $target}
    }
    if {[llength $matches] != 1} {
        error "Expected exactly one $pattern target for the selected cable, found [llength $matches]"
    }
    set selected [lindex $matches 0]
    targets -set [dict get $selected target_id]
    return $selected
}
if {$server eq ""} {connect} else {
    if {![string match -nocase "tcp:*" $server]} {set server "tcp:$server"}
    connect -url $server
}
select_target_checked PSU $serial
rst -system
after 1000
source $init
psu_init
select_target_checked "Cortex-A53 #0" $serial
rst -processor
dow $elf
set ready [dict get $protocol awg_clock_ready]
set ack [dict get $protocol awg_pl_program_ack]
mwr -force $ready 0
mwr -force $ack 0
if {[mrd -force -value $ready] != 0 || [mrd -force -value $ack] != 0} {
    error "Initialization flags could not be cleared"
}
con
set deadline [expr {[clock milliseconds]+45000}]
while {[mrd -force -value $ready] != 0x434c4b31} {
    if {[clock milliseconds] >= $deadline} {
        stop
        error "Clock preparation timed out, PL has not been programmed"
    }
    after 100
}
stop
select_target_checked PSU $serial
fpga -file $bit
psu_ps_pl_isolation_removal
psu_ps_pl_reset_config
if {[llength [info procs psu_post_config]]} {psu_post_config}
select_target_checked "Cortex-A53 #0" $serial
mwr -force $ack 0x504c4f4b
if {[mrd -force -value $ack] != 0x504c4f4b} {error "Programming acknowledgement failed"}
con
puts "Initializer is running. Confirm STREAM READY or the restored package READY on UART."
