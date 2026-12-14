# Run from the repository root after fitting MacLCII: quartus_sta -t scripts/sta_sdram.tcl
project_open MacLCII
create_timing_netlist
read_sdc

set dq_in [get_ports {SDRAM_DQ[*]}]
set dq_q [get_keepers {*|sdram:sdram|dq_q[*]}]
set dq_w [get_keepers {*|sdram:sdram|dq_w[*]}]
set dq_m [get_keepers {*|sdram:sdram|dq_m[*]}]
set outputs [get_ports {SDRAM_A[*] SDRAM_BA[*] SDRAM_DQ[*] SDRAM_DQMH SDRAM_DQML SDRAM_nCAS SDRAM_nRAS SDRAM_nWE SDRAM_nCS SDRAM_CKE}]
set capture_clocks [list A {emu|pll|pll_inst|altera_pll_i|general[3].gpll~PLL_OUTPUT_COUNTER|divclk}]
set vco_clk [get_clocks {emu|pll|pll_inst|altera_pll_i|general[0].gpll~FRACTIONAL_PLL|vcoph[0]}]
update_timing_netlist
if {[get_collection_size $vco_clk] != 1 || abs([get_clock_info -period $vco_clk] - 1.064) > 0.005} {
    error "Expected a 940.032 MHz SDRAM PLL VCO"
}

proc sdram_slacks {args} {
    set values [list]
    foreach kind {setup hold} {
        set result [report_timing -$kind -npaths 1 {*}$args -detail summary]
        set slack [lindex $result 1]
        if {![string is double -strict $slack]} {
            error "No numeric $kind slack for $args"
        }
        lappend values $slack
    }
    return $values
}

if {[get_collection_size $dq_in] != 16 || [get_collection_size $dq_q] != 16} {
    error "Expected 16 SDRAM inputs and 16 capture registers"
}

set passed 1
foreach corner [get_available_operating_conditions] {
    set_operating_conditions $corner
    update_timing_netlist
    set best_capture -Inf
    foreach {phase name} $capture_clocks {
        set ck [get_clocks $name]
        if {[get_collection_size $ck] != 1 || abs([lindex [get_clock_info -waveform $ck] 0] - 10.372) > 0.03} {
            error "Expected fixed capture A on C3. Check that the fitted database is current."
        }
        set input [sdram_slacks -from $dq_in -to $dq_q -to_clock $ck]
        set pipeline [sdram_slacks -from $dq_q -to $dq_w -to_clock $ck]
        set crossing [sdram_slacks -from $dq_w -to $dq_m -from_clock $ck]
        lassign $input setup hold
        set best_capture [expr {max($best_capture, min($setup, $hold))}]
        foreach slack [concat $pipeline $crossing] {
            if {$slack < 0} { set passed 0 }
        }
        puts "$corner $phase | DQ to capture $input | capture pipeline $pipeline | capture to memory clock $crossing"
    }
    set output [sdram_slacks -to $outputs]
    lassign $output setup hold
    if {$best_capture < 0 || $setup < 0 || $hold < 0} { set passed 0 }
    puts "$corner | best capture margin $best_capture | SDRAM output setup/hold $output"
}

delete_timing_netlist
project_close
if {!$passed} { error "SDRAM timing failed" }
