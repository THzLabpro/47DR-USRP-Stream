# Requires the actual pre-test firmware version. No default restore version.
set restore_dir [file normalize [file dirname [info script]]]
set release_root [file dirname $restore_dir]
set version ""
set forwarded {}
for {set i 0} {$i < [llength $argv]} {incr i} {
    set option [lindex $argv $i]
    if {$option eq "-version"} {
        incr i
        if {$i >= [llength $argv]} {error "Missing -version value"}
        set version [lindex $argv $i]
    } elseif {$option eq "-check-only"} {lappend forwarded $option
    } elseif {$option in {-server -jtag_serial}} {
        incr i
        if {$i >= [llength $argv]} {error "Missing $option value"}
        lappend forwarded $option [lindex $argv $i]
    } else {error "Unknown restore option $option"}
}
switch -- $version {
    F3 {set package $release_root; set bit rf_awg_scope_v1.bit; set elf rf_awg_init.elf}
    v2_1_unified_mbox {
        set package [file join $release_root $version]
        set bit awg_eth_v21_mbox.bit; set elf rf_awg_init_v21_mbox.elf
    }
    v2_2_split_tx - v2_2_split_rx {
        set package $release_root
        set name [expr {$version eq "v2_2_split_tx" ? "awg_eth_tx512k.bit" : "awg_eth_rx480k_sync.bit"}]
        set bit [file join v2_2_split_6ch $name]; set elf rf_awg_init.elf
    }
    v2_2_split_6ch_mbox {
        set package [file join $release_root $version]
        set bit awg_eth_tx512k_mbox.bit; set elf rf_awg_init_mbox.elf
    }
    default {error "Choose the actual prior version with -version F3|v2_1_unified_mbox|v2_2_split_tx|v2_2_split_rx|v2_2_split_6ch_mbox"}
}
set argv [concat [list -package $package -bit $bit -elf $elf] $forwarded]
source [file join $restore_dir program_stream.tcl]
