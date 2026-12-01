# Project and block design only; no synthesis or implementation.
# Run: vivado -mode batch -source scripts/create_sample_and_hold_project.tcl
if {[catch {
    source [file join [file dirname [info script]] block_design.tcl]
    close_project
} message options]} {
    puts stderr "ERROR: $message"
    puts stderr [dict get $options -errorinfo]
    exit 1
}
exit 0
