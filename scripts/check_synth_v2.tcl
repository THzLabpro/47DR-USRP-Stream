# Stage 4 non-destructive top-level synthesis checks for the v2 RTL.
# This is an in-memory session. It deliberately does not open the signed project
# and does not run any implementation or bitstream step.

set_param general.maxThreads 8

set script_dir [file normalize [file dirname [info script]]]
set root [file normalize [file join $script_dir ..]]
set part xczu47dr-fsve1156-2-i
set reports [file join $root reports synth_v2]
file mkdir $reports

proc stream_read_text {path} {
    if {![file exists $path]} {return {}}
    set fd [open $path r]
    set text [read $fd]
    close $fd
    return $text
}

proc stream_metric_from_table {path key} {
    set text [stream_read_text $path]
    set value {}
    foreach line [split $text "\n"] {
        if {[regexp {^\|\s*([^|]+?)\s*\|\s*([-+0-9.]+)} $line -> name number]} {
            set name [string trimright [string trim $name] *]
            if {$name eq $key} {set value $number}
        }
    }
    if {$value eq {}} {return null}
    return $value
}

proc stream_summary_wns {path} {
    set text [stream_read_text $path]
    set header 0
    foreach line [split $text "\n"] {
        if {[string first "WNS(ns)" $line] >= 0} {set header 1; continue}
        if {$header && [regexp {^\s+([-+0-9.]+)\s+[-+0-9.]+\s+[0-9]+\s+[0-9]+} $line -> value]} {
            return $value
        }
    }
    return null
}

proc stream_report_clock_metrics {path clock_name} {
    set text [stream_read_text $path]
    set in_path 0
    set slack {}
    set levels {}
    foreach line [split $text "\n"] {
        if {[regexp {^From Clock:\s+(.+)$} $line -> from_clock]} {
            set in_path [expr {[string trim $from_clock] eq $clock_name}]
            set slack {}
            set levels {}
            continue
        }
        if {$in_path && [regexp {^From Clock:} $line]} {break}
        if {$in_path && [regexp {Slack \(MET\)\s*:\s*([-+0-9.]+)ns} $line -> value]} {set slack $value}
        if {$in_path && [regexp {Logic Levels:\s*([0-9]+)} $line -> value]} {set levels $value}
        if {$in_path && $slack ne {} && $levels ne {}} {return [list $clock_name $slack $levels]}
    }
    return [list $clock_name null null]
}

proc stream_report_id_count {path id} {
    set text [stream_read_text $path]
    set count {}
    foreach line [split $text "\n"] {
        if {[regexp [format {^\|\s*%s\s*\|.*\|\s*([0-9]+)\s*\|} $id] $line -> number]} {
            set count $number
        }
    }
    if {$count eq {}} {return 0}
    return $count
}

proc stream_timing_path_metrics {clock} {
    set paths [get_timing_paths -quiet -delay_type max -max_paths 1 -from $clock -to $clock]
    if {![llength $paths]} {return [list null null]}
    set path [lindex $paths 0]
    set slack [get_property SLACK $path]
    set levels [get_property LOGIC_LEVELS $path]
    if {$slack eq {}} {set slack null}
    if {$levels eq {}} {
        set levels [get_property DATAPATH_LOGIC_LEVELS $path]
    }
    if {$levels eq {}} {set levels null}
    return [list $slack $levels]
}

proc stream_get_clock {regexp_pattern} {
    set clocks [get_clocks -quiet -regexp $regexp_pattern]
    if {![llength $clocks]} {return {}}
    return [lindex $clocks 0]
}

proc stream_clock_report {fd label regexp_pattern} {
    set clock [stream_get_clock $regexp_pattern]
    puts $fd "===== $label ====="
    if {$clock eq {}} {
        puts $fd "Clock not found: $regexp_pattern"
        return [list null null null]
    }
    set name [get_property NAME $clock]
    set period [get_property PERIOD $clock]
    puts $fd "Clock: $name"
    puts $fd "Period_ns: $period"
    set metrics [stream_timing_path_metrics $clock]
    puts $fd "WorstSlack_ns: [lindex $metrics 0]"
    puts $fd "LevelsOfLogic: [lindex $metrics 1]"
    set report_text [report_timing -quiet -delay_type max -from $clock -to $clock -max_paths 5 -return_string]
    puts $fd $report_text
    return [list $name [lindex $metrics 0] [lindex $metrics 1]]
}

proc stream_json_value {value} {
    if {$value eq {} || $value eq {null}} {return null}
    if {[string is double -strict $value] || [string is integer -strict $value]} {return $value}
    set escaped [string map {\\ \\\\ " \\" \n \\n \r \\r} $value]
    return "\"$escaped\""
}

proc stream_json_clock_entry {entry} {
    set name [lindex $entry 0]
    set slack [lindex $entry 1]
    set levels [lindex $entry 2]
    return [format {"clock":"%s","wns_ns":%s,"logic_levels":%s} \
        $name [stream_json_value $slack] [stream_json_value $levels]]
}

create_project -in_memory -part $part
set_property target_language Verilog [current_project]
set_property XPM_LIBRARIES {XPM_CDC XPM_FIFO XPM_MEMORY} [current_project]
set_property ip_output_repo [file join $root build system vivado d0_clock_probe.cache ip] [current_project]
set_param ips.enableIPCacheLiteLoad 1

set rtl_files {}
foreach f [glob -nocomplain -directory [file join $root rtl] *.sv *.v] {
    if {[file tail $f] ne {ddr_bandwidth_top.sv}} {lappend rtl_files $f}
}
read_verilog -library xil_defaultlib -sv $rtl_files

set eth_files {}
foreach f [glob -nocomplain -directory [file join $root rtl eth] *.v *.sv] {lappend eth_files $f}
foreach dir {v3_qsfp2 vendor/verilog-ethernet/rtl vendor/verilog-ethernet/lib/axis/rtl} {
    foreach f [glob -nocomplain -directory [file join $root rtl eth $dir] *.v *.sv] {lappend eth_files $f}
}
read_verilog -library xil_defaultlib $eth_files

set wrapper [file join $root build system generated sources_1 bd system hdl system_wrapper.v]
add_files -norecurse $wrapper
add_files -norecurse [file join $root build system bd_seed system.bd]
read_ip -quiet [file join $root ip eth demo_management_clock demo_management_clock.xci]
read_ip -quiet [file join $root ip eth optical_port2 optical_port2.xci]
read_ip -quiet [file join $root build system vivado d0_clock_probe.srcs sources_1 ip pl_ddr4 pl_ddr4.xci]

read_xdc [file join $root constraints stream_board.xdc]
read_xdc [file join $root constraints eth_board.xdc]
set_property top stream_top [current_fileset]
update_compile_order -fileset sources_1

synth_design -top stream_top -part $part

report_utilization -file [file join $reports utilization_synth.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -max_paths 10 \
    -file [file join $reports timing_synth.rpt]
set critical_fd [open [file join $reports critical_paths_synth.rpt] w]
set eth_rx [stream_clock_report $critical_fd ethernet_rx {^rxoutclk_out\[0\]$}]
set eth_tx [stream_clock_report $critical_fd ethernet_tx {^txoutclk_out\[0\]$}]
set mig_ui [stream_clock_report $critical_fd mig_ui {^mmcm_clkout0$}]
set dac_clk [stream_clock_report $critical_fd dac {^clk_out1_system_clk_wiz_0_0$}]
set adc_clk [stream_clock_report $critical_fd adc {^clk_out1_system_clk_wiz_adc_0$}]
close $critical_fd

report_methodology -file [file join $reports methodology_synth.rpt]
report_drc -file [file join $reports drc_synth.rpt]
source [file join $root scripts signoff.tcl]
stream_vendor_cdc_waivers
report_cdc -details -file [file join $reports cdc_synth.rpt]
check_timing -verbose -file [file join $reports timing_checks_synth.rpt]

set v1_root [file join $root reports system]
set v1_util [file join $v1_root utilization_synth.rpt]
set v1_timing [file join $v1_root timing_synth.rpt]
set v1_drc [file join $v1_root drc_routed.rpt]
set v1_methodology [file join $v1_root methodology_routed.rpt]
set v1_cdc [file join $v1_root cdc_routed.rpt]
set v1_checks [file join $v1_root timing_checks_synth.rpt]
set v2_util [file join $reports utilization_synth.rpt]
set v2_timing [file join $reports timing_synth.rpt]
set v2_drc [file join $reports drc_synth.rpt]
set v2_methodology [file join $reports methodology_synth.rpt]
set v2_cdc [file join $reports cdc_synth.rpt]
set v2_checks [file join $reports timing_checks_synth.rpt]
set v1_eth_rx [stream_report_clock_metrics $v1_timing {rxoutclk_out[0]}]
set v1_eth_tx [stream_report_clock_metrics $v1_timing {txoutclk_out[0]}]
set v1_mig_ui [stream_report_clock_metrics $v1_timing {mmcm_clkout0}]
set v1_dac_clk [stream_report_clock_metrics $v1_timing {clk_out1_system_clk_wiz_0_0}]
set v1_adc_clk [stream_report_clock_metrics $v1_timing {clk_out1_system_clk_wiz_adc_0}]

proc stream_critical_cdc_count {text} {
    set total 0
    foreach line [split $text "\n"] {
        if {[regexp {^CDC-[0-9]+\s+Critical\s+([0-9]+)} [string trimleft $line] -> count]} {
            incr total $count
        }
    }
    return $total
}

set summary_fd [open [file join $reports v1_vs_v2_synth_summary.json] w]
puts $summary_fd "{"
puts $summary_fd "  \"design\":\"stream_top\","
puts $summary_fd "  \"part\":\"$part\","
puts $summary_fd "  \"evidence\":\"v1 existing reports/system versus v2 in-memory synth_design\","
puts $summary_fd "  \"resources\":{"
foreach {key label} {lut {CLB LUTs} ff {CLB Registers} bram {Block RAM Tile} uram URAM dsp DSPs} {
    set v1 [stream_metric_from_table $v1_util $label]
    set v2 [stream_metric_from_table $v2_util $label]
    puts $summary_fd "    \"$key\":{\"v1\":$v1,\"v2\":$v2}[expr {$key eq {dsp} ? {} : {,}}]"
}
puts $summary_fd "  },"
puts $summary_fd "  \"timing\":{"
puts $summary_fd "    \"synthesis_wns_ns\":{\"v1\":[stream_json_value [stream_summary_wns $v1_timing]],\"v2\":[stream_json_value [stream_summary_wns $v2_timing]]},"
puts $summary_fd "    \"clock_paths_v2\":\[{[stream_json_clock_entry $eth_rx]},{[stream_json_clock_entry $eth_tx]},{[stream_json_clock_entry $mig_ui]},{[stream_json_clock_entry $dac_clk]},{[stream_json_clock_entry $adc_clk]}\],"
puts $summary_fd "    \"clock_paths_v1\":\[{[stream_json_clock_entry $v1_eth_rx]},{[stream_json_clock_entry $v1_eth_tx]},{[stream_json_clock_entry $v1_mig_ui]},{[stream_json_clock_entry $v1_dac_clk]},{[stream_json_clock_entry $v1_adc_clk]}\]"
puts $summary_fd "  },"
puts $summary_fd "  \"warning_counts\":{"
set ids {SYNTH-6 LUTAR-1 DCIRST-1 DPIP-2 DPOP-3 DPOP-4}
foreach id $ids {
    set v1_report [expr {[lsearch -exact {DCIRST-1 DPIP-2 DPOP-3 DPOP-4} $id] >= 0 ? $v1_drc : $v1_methodology}]
    set v2_report [expr {[lsearch -exact {DCIRST-1 DPIP-2 DPOP-3 DPOP-4} $id] >= 0 ? $v2_drc : $v2_methodology}]
    puts $summary_fd "    \"$id\":{\"v1\":[stream_report_id_count $v1_report $id],\"v2\":[stream_report_id_count $v2_report $id]},"
}
set v1_cdc_text [stream_read_text $v1_cdc]
set v2_cdc_text [stream_read_text $v2_cdc]
puts $summary_fd "    \"Critical_CDC\":{\"v1\":[stream_critical_cdc_count $v1_cdc_text],\"v2\":[stream_critical_cdc_count $v2_cdc_text]},"
set v1_checks_text [stream_read_text $v1_checks]
set v2_checks_text [stream_read_text $v2_checks]
proc stream_check_count {text name} {
    foreach line [split $text "\n"] {
        if {[regexp [format {checking %s \(([0-9]+)\)} $name] $line -> number]} {return $number}
    }
    return 0
}
puts $summary_fd "    \"No_clock\":{\"v1\":[stream_check_count $v1_checks_text no_clock],\"v2\":[stream_check_count $v2_checks_text no_clock]},"
puts $summary_fd "    \"Unconstrained_internal\":{\"v1\":[stream_check_count $v1_checks_text unconstrained_internal_endpoints],\"v2\":[stream_check_count $v2_checks_text unconstrained_internal_endpoints]}"
puts $summary_fd "  }"
puts $summary_fd "}"
close $summary_fd

foreach path [list $eth_rx $eth_tx $mig_ui] {
    set slack [lindex $path 1]
    if {![string is double -strict $slack] || $slack <= 0} {error "Missing or failing clock: $path"}
}
if {$v2_cdc_text eq {} || [stream_critical_cdc_count $v2_cdc_text] != 0} {error "Critical CDC check failed"}
if {[stream_read_text $v2_drc] eq {}} {error "Missing synthesis DRC"}
foreach id {DCIRST-1 DPIP-2 DPOP-3 DPOP-4} {
    if {[stream_report_id_count $v2_drc $id] != 0} {error "DRC violation: $id"}
}
puts "STREAM_SYNTH_V2_PASS"
close_project
