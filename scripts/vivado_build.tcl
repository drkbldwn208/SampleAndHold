# Complete RTL build and PYNQ overlay export. No HLS IP is required.
# Run: vivado -mode batch -source scripts/vivado_build.tcl -tclargs --jobs 4
proc require_complete {run_name} {
    set run [get_runs $run_name]
    set status [get_property STATUS $run]
    if {[get_property PROGRESS $run] ne "100%" || ![string match "*Complete*" $status]} {
        error "$run_name failed or stopped: $status. See [get_property DIRECTORY $run]/runme.log"
    }
}

if {[catch {
    set jobs 4
    set project_only 0
    for {set i 0} {$i < [llength $argv]} {incr i} {
        switch -- [lindex $argv $i] {
            --project-only { set project_only 1 }
            --jobs {
                incr i
                set jobs [lindex $argv $i]
                if {![string is integer -strict $jobs] || $jobs < 1} {
                    error "--jobs requires a positive integer"
                }
            }
            default { error "Unknown argument: [lindex $argv $i]" }
        }
    }

    set notebook [file normalize [file join [file dirname [info script]] .. pynq_overlays latest Sample_and_hold.ipynb]]
    if {!$project_only && ![file exists $notebook]} {
        error "Missing control notebook: $notebook"
    }
    source [file join [file dirname [info script]] block_design.tcl]
    if {!$project_only} {
        # Generate BD/IP products before launching the synthesis dependency chain.
        generate_target all $bd_file
        launch_runs synth_1 -jobs $jobs
        wait_on_run synth_1
        require_complete synth_1
        launch_runs impl_1 -to_step write_bitstream -jobs $jobs
        wait_on_run impl_1
        require_complete impl_1

        open_run impl_1
        set report_dir [file join $build_dir reports]
        file mkdir $report_dir
        report_timing_summary -file [file join $report_dir timing_summary.rpt]
        report_utilization -file [file join $report_dir utilization.rpt]
        report_drc -file [file join $report_dir drc.rpt]

        set bit_file [file join [get_property DIRECTORY [get_runs impl_1]] system_wrapper.bit]
        set hwh_file [file join $build_dir sample_and_hold_rtl.gen sources_1 bd system hw_handoff system.hwh]
        foreach output [list $bit_file $hwh_file] {
            if {![file exists $output] || [file size $output] == 0} {
                error "Build did not produce a nonempty output: $output"
            }
        }
        set overlay_dir [file join $project_root pynq_overlays latest]
        file mkdir $overlay_dir
        file copy -force $bit_file [file join $overlay_dir sample_and_hold.bit]
        file copy -force $hwh_file [file join $overlay_dir sample_and_hold.hwh]
        # The self-contained control notebook lives here; preserve user edits.
        # Remove the obsolete helper if an older export left one behind.
        file delete -force [file join $overlay_dir servo_control.py]
        puts "BUILD_COMPLETE: $overlay_dir/sample_and_hold.bit, sample_and_hold.hwh, and Sample_and_hold.ipynb"
    }
    close_project
} message options]} {
    puts stderr "ERROR: $message"
    puts stderr [dict get $options -errorinfo]
    exit 1
}
exit 0
