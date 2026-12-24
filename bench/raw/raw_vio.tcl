# a4_r2 only. Never program a bitstream here: XSCT has initialized the ADC.
proc raw_device {ltx} {
    open_hw_manager
    if {![llength [get_hw_servers -quiet]]} {connect_hw_server}
    set matches {}
    foreach target [get_hw_targets] {
        if {[string match -nocase "*/47DRHRRP0002A" $target]} {lappend matches $target}
    }
    if {[llength $matches]!=1} {error "Expected one 47DRHRRP0002A cable"}
    set target [lindex $matches 0]
    current_hw_target $target
    if {![get_property IS_OPENED $target]} {open_hw_target $target}
    set matches {}
    foreach dev [get_hw_devices -of_objects $target] {
        if {[string match -nocase "xczu47dr*" [file tail [get_property NAME $dev]]]} {lappend matches $dev}
    }
    if {[llength $matches]!=1} {error "Expected one XCZU47DR on receiver cable"}
    set dev [lindex $matches 0]
    current_hw_device $dev
    set_property PROBES.FILE $ltx $dev
    refresh_hw_device $dev
    return $dev
}

proc raw_report {snap} {
    set line RAW_SNAPSHOT
    dict for {name val} $snap {append line " $name=$val"}
    puts $line
}

proc raw_execute {dev action sid} {
    set snap [rawadc::snapshot $dev]
    set st [dict get $snap status]
    set cap [get_hw_vios -of_objects $dev -filter {CELL_NAME =~ *capture_vio}]
    if {[llength $cap]!=1} {error "Ambiguous raw capture VIO"}
    if {$action eq "status"} {raw_report $snap; return}
    if {$action eq "arm"} {
        if {$st & 3 || [dict get $snap sid]==$sid} {error "Busy or reused SID: $snap"}
        puts "RAW_ARM_BEGIN sid=$sid"
        flush stdout
        if {$st & 0x60} {
            foreach v {0 8 0} {rawadc::write $cap control $v 1}
        }
        set snap [rawadc::arm $dev $sid 2 6400000 0]
        raw_report $snap
        if {[dict get $snap sid]!=$sid || [dict get $snap samples]!=0 ||
            [dict get $snap events]!=0 || ([dict get $snap status]&0x7ff)!=0x783} {
            error "Unexpected trigger or incorrect arm state"
        }
        puts "RAW_ARMED sid=$sid"
        return
    }
    if {[dict get $snap sid]!=$sid} {error "Different session, refusing action"}
    if {$action eq "abort"} {
        if {$st & 3} {
            rawadc::write $cap control 4 1
            after 100
            rawadc::write $cap control 0 1
        }
        set snap [rawadc::snapshot $dev]
        raw_report $snap
        if {[dict get $snap status]&3} {error "Receiver still busy"}
        return
    }
    if {$action ne "finish"} {error "Unknown operation"}
    raw_report $snap
    if {($st & 0xfffff87b)!=0x30 || [dict get $snap accepted]!=1 ||
        [dict get $snap rejected]!=0 || [dict get $snap gaps]!=0 ||
        [dict get $snap events]!=152 || [dict get $snap submitted]!=1 ||
        [dict get $snap mac_frames]!=1 || [dict get $snap used]!=0 ||
        [dict get $snap samples]<1000000000 || [dict get $snap samples]>1100000000} {
        error "Receiver did not finish a clean 151-CPI stream"
    }
    rawadc::write $cap control 0 1
    puts "RAW_BOARD_DONE sid=$sid"
}

proc raw_main {action sid helper ltx} {
    if {$action ni {arm finish status abort} || ![string is wideinteger -strict $sid] ||
        ($action ne "status" && $sid<=0)} {error "Invalid raw VIO arguments"}
    source $helper
    raw_execute [raw_device $ltx] $action $sid
}
if {[info exists ::argv] && [lindex $::argv 0] eq "raw-batch"} {
    if {[catch {raw_main {*}[lrange $::argv 1 end]} message]} {
        puts stderr "RAW_VIO_FAILED $message"
        exit 1
    }
    puts RAW_VIO_OK
    exit 0
}
