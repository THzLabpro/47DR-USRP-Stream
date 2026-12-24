# Shared checks for an open routed design. No severity changes. Only the nine
# explicitly reviewed RFDC IP paths below may receive project CDC waivers.
proc stream_exact_pin {name} {
    set escaped [regsub -all {[][\.^$*+?()|]} $name {\\&}]
    set pins [get_pins -quiet -hierarchical -regexp "^${escaped}$"]
    if {[llength $pins] != 1} {error "Expected exactly one RFDC pin: $name"}
    return $pins
}
proc stream_vendor_cdc_waivers {} {
    # AMD RFDC generated *_block.v cdc_{adc,dac}[0-3]_clk_valid_i uses
    # xpm_cdc_single for each tile's fabricclk_val. Reset fanout feeds separate
    # tile-valid status, with no atomic data/control reconvergence requirement.
    # Each waiver binds one source clock pin and one first-stage data pin.
    set base ps_rf_i/system_i
    foreach kind {adc dac} reset {rst_adc_clk rst_rf_clk} {
        set source [stream_exact_pin "${base}/${reset}/U0/ACTIVE_LOW_PR_OUT_DFF\[0\].FDRE_PER_N/C"]
        foreach tile {0 1 2 3} {
            set dest [stream_exact_pin "${base}/usp_rf_data_converter_0/inst/cdc_${kind}${tile}_clk_valid_i/syncstages_ff_reg\[0\]/D"]
            create_waiver -type CDC -id CDC-11 -user STREAM_PROJECT \
                -description "Reviewed AMD RFDC per-tile independent fabric clock-valid status synchronizer" \
                -from $source -to $dest
        }
    }
    # AMD RFDC generated *_0.xdc explicitly false-paths this MTS FIFO enable.
    # Its CDC-1 waiver targets management readback, while 2025.2 reports the
    # hard ADC CONTROL_COMMON[12] endpoint as CDC-13. MTS config changes only
    # during converter initialization, before the stream is enabled.
    set source [stream_exact_pin "${base}/usp_rf_data_converter_0/inst/adc0_cmn_control_ff_reg\[12\]/C"]
    set dest [stream_exact_pin "${base}/usp_rf_data_converter_0/inst/system_usp_rf_data_converter_0_0_rf_wrapper_i/rx0_u_adc/CONTROL_COMMON\[12\]"]
    create_waiver -type CDC -id CDC-13 -user STREAM_PROJECT \
        -description "AMD RFDC MTS initialization FIFO enable with existing vendor false path" \
        -from $source -to $dest
}
proc stream_signoff {reports scope} {
    file mkdir $reports
    report_timing_summary -delay_type min_max -report_unconstrained -max_paths 20 -file [file join $reports timing_routed.rpt]
    check_timing -verbose -file [file join $reports timing_checks_routed.rpt]
    report_drc -file [file join $reports drc_routed.rpt]
    report_cdc -details -file [file join $reports cdc_routed_raw.rpt]
    set vendor_waivers 0
    if {$scope eq "FULL_STAGE_A_AND_WIDE_SYSTEM"} {
        stream_vendor_cdc_waivers
        set vendor_waivers 9
    }
    report_cdc -details -file [file join $reports cdc_routed.rpt]
    report_waivers -file [file join $reports waivers.rpt]
    report_route_status -file [file join $reports route_status.rpt]
    report_utilization -file [file join $reports utilization_routed.rpt]
    report_clocks -file [file join $reports clocks_routed.rpt]
    report_methodology -file [file join $reports methodology_routed.rpt]
    report_pulse_width -all_violators -file [file join $reports pulse_width.rpt]
    report_bus_skew -file [file join $reports bus_skew.rpt]
    set fd [open [file join $reports bus_skew.rpt] r]
    set skew_text [read $fd]
    close $fd
    set skew_min 0.0
    set skew_paths 0
    foreach {match value} [regexp -all -inline {Slack \([^)]+\)\s*:\s*([-0-9.]+)ns} $skew_text] {
        if {$skew_paths == 0 || $value < $skew_min} {set skew_min $value}
        incr skew_paths
    }
    if {$scope eq "FULL_STAGE_A_AND_WIDE_SYSTEM" && $skew_paths == 0} {
        error "Full system bus-skew timing coverage is missing"
    }
    set fd [open [file join $reports timing_routed.rpt] r]
    set timing [read $fd]
    close $fd
    if {![regexp {WNS\(ns\)[^\n]*\n[^\n]*\n\s*([-0-9.]+)\s+[-0-9.]+\s+\d+\s+\d+\s+([-0-9.]+)\s+[-0-9.]+\s+\d+\s+\d+\s+([-0-9.]+)} $timing match wns whs wpws]} {
        error "Unable to parse setup/hold/pulse-width summary"
    }
    if {![regexp {checking no_clock \((\d+)\)} $timing match no_clock] ||
        ![regexp {checking unconstrained_internal_endpoints \((\d+)\)} $timing match unconstrained]} {
        error "Unable to parse clock and internal timing coverage"
    }
    set fd [open [file join $reports cdc_routed.rpt] r]
    set cdc [read $fd]
    close $fd
    set critical 0
    foreach line [split $cdc \n] {
        if {[regexp {^CDC-[0-9]+\s+Critical\s+(\d+)} $line match count]} {incr critical $count}
    }
    set drc [llength [get_drc_violations -quiet -filter {SEVERITY == Error}]]
    set failed 0
    foreach value [list $wns $whs $wpws] {if {$value<0} {set failed 1}}
    if {$drc!=0||$critical!=0||$no_clock!=0||$unconstrained!=0||$skew_min<0} {set failed 1}
    set fd [open [file join $reports metrics.txt] w]
    puts $fd "WNS_ns=$wns\nWHS_ns=$whs\nWPWS_ns=$wpws\nDRC_errors=$drc\nCritical_CDC=$critical\nNo_clock=$no_clock\nUnconstrained_internal=$unconstrained\nBus_skew_min_ns=$skew_min\nBus_skew_paths=$skew_paths\nRFDC_vendor_waivers=$vendor_waivers\nSCOPE=$scope\nPASS=[expr {!$failed}]"
    close $fd
    if {$failed} {error "Signoff failed for $scope"}
}
