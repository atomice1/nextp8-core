# Write a post-implementation timing simulation netlist and SDF from a routed checkpoint.
#
# Usage:
#   vivado -mode batch -nojournal -nolog -source write_timesim.tcl \
#          -tclargs <routed.dcp> <out.v> <out.sdf> <slow|fast>
#
# The netlist's $sdf_annotate call refers to <out.sdf> by the path given here, so pass
# a path relative to the directory the simulation runs in.
#
# Clock domain crossing synchronizer registers (ASYNC_REG) have their timing checks
# removed from the SDF; their delays are kept. A synchronizer's first stage samples an
# asynchronous signal, so it is bound to see setup/hold "violations": in hardware the
# register settles to 0 or 1 and the logic after it is designed for either, but in
# simulation a violation is reported and makes the register X, which then spreads
# through the design. Without the checks the register takes the old or the new value,
# as hardware would. These are the registers that static timing also treats as
# asynchronous; every other register keeps its checks.

lassign $argv dcp out_v out_sdf corner

if {$corner ni {slow fast}} {
    error "corner must be slow or fast (got '$corner')"
}

open_checkpoint $dcp

file mkdir [file dirname $out_v]
write_verilog -mode timesim -nolib -sdf_anno true -sdf_file $out_sdf -force $out_v
write_sdf -mode timesim -process_corner $corner -force $out_sdf

# SDF instance names escape every character other than letters, digits, '_' and the
# hierarchy divider '/'.
proc sdf_name {name} {
    return [regsub -all {[^A-Za-z0-9_/]} $name {\\&}]
}

set async_cells [get_cells -hierarchical -filter {IS_PRIMITIVE && ASYNC_REG}]
set exempt [dict create]
foreach cell $async_cells {
    dict set exempt [sdf_name $cell] 1
}

# Copy the SDF, dropping the TIMINGCHECK block of each exempt cell.
set in  [open $out_sdf r]
set tmp "$out_sdf.tmp"
set out [open $tmp w]
set instance ""
set skipping 0
set depth 0
set removed 0
while {[gets $in line] >= 0} {
    if {$skipping} {
        # Track parentheses until the TIMINGCHECK block closes
        incr depth [expr {[regexp -all {\(} $line] - [regexp -all {\)} $line]}]
        if {$depth <= 0} { set skipping 0 }
        continue
    }
    if {[regexp {^\s*\(INSTANCE\s+(.*)\)\s*$} $line -> inst]} {
        set instance $inst
    } elseif {[regexp {^\s*\(CELL\s*$} $line]} {
        set instance ""
    } elseif {[regexp {^\s*\(TIMINGCHECK\s*$} $line] && [dict exists $exempt $instance]} {
        set skipping 1
        set depth 1
        incr removed
        continue
    }
    puts $out $line
}
close $in
close $out
file rename -force $tmp $out_sdf

puts "write_timesim: removed timing checks from $removed of [llength $async_cells] ASYNC_REG synchronizer registers"
if {$removed != [llength $async_cells]} {
    puts "WARNING: write_timesim: [expr {[llength $async_cells] - $removed}] ASYNC_REG registers had no TIMINGCHECK block to remove"
}

close_design
