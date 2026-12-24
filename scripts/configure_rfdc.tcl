set_param general.maxThreads 8
set root [file normalize [file join [file dirname [info script]] ..]]
open_project [file join $root build ip_probe ip_probe.xpr]
set r [get_ips stream_rfdc]
foreach key {ADC_Mixer_Mode30 DAC_Mixer_Mode30 ADC_Data_Type30 DAC_Data_Type30 ADC_Decimation_Mode30 DAC_Interpolation_Mode30} {
    puts "RFDC_ENUM $key [list_property_value CONFIG.$key $r]"
}
set settings [list CONFIG.ADC_RTS false CONFIG.DAC_RTS false CONFIG.Axiclk_Freq 100]
foreach tile {0 1 2 3} {
    lappend settings CONFIG.ADC${tile}_Enable 1 CONFIG.DAC${tile}_Enable 1
    lappend settings CONFIG.ADC${tile}_Sampling_Rate 5.0 CONFIG.DAC${tile}_Sampling_Rate 5.0
    lappend settings CONFIG.ADC${tile}_Refclk_Freq [format %.3f [expr {$tile==1?200.000:5000.000}]]
    lappend settings CONFIG.DAC${tile}_Refclk_Freq [format %.3f [expr {$tile==2?200.000:5000.000}]]
    lappend settings CONFIG.ADC${tile}_PLL_Enable [expr {$tile==1}]
    lappend settings CONFIG.DAC${tile}_PLL_Enable [expr {$tile==2}]
    lappend settings CONFIG.ADC${tile}_Clock_Source 1 CONFIG.DAC${tile}_Clock_Source 6
    lappend settings CONFIG.ADC${tile}_Clock_Dist [expr {$tile==1?2:0}]
    lappend settings CONFIG.DAC${tile}_Clock_Dist [expr {$tile==2?2:0}]
    lappend settings CONFIG.ADC${tile}_Outclk_Freq 78.125 CONFIG.DAC${tile}_Outclk_Freq 78.125
    foreach slice {0 1 2 3} {
        set lane ${tile}${slice}
        set active [expr {$slice==0||$slice==2}]
        lappend settings CONFIG.ADC_Slice${lane}_Enable $active CONFIG.DAC_Slice${lane}_Enable $active
        if {$active} {
            lappend settings CONFIG.ADC_Data_Type${lane} 1 CONFIG.DAC_Data_Type${lane} 1
            lappend settings CONFIG.ADC_Mixer_Mode${lane} 1 CONFIG.DAC_Mixer_Mode${lane} 1
            lappend settings CONFIG.ADC_Mixer_Type${lane} 2 CONFIG.DAC_Mixer_Type${lane} 2
            lappend settings CONFIG.ADC_Decimation_Mode${lane} 10 CONFIG.DAC_Interpolation_Mode${lane} 10
            lappend settings CONFIG.ADC_Data_Width${lane} 8 CONFIG.DAC_Data_Width${lane} 16
            lappend settings CONFIG.DAC_Mode${lane} 0
        }
    }
}
set_property -dict $settings $r
generate_target all $r
set fd [open [file join $root reports rfdc_stage_a_config.txt] w]
foreach p [lsort [list_property $r]] {
    if {[string match CONFIG.* $p]} {puts $fd "$p = [get_property $p $r]"}
}
close $fd
close_project
puts RFDC_STAGE_A_CONFIG_COMPLETE
