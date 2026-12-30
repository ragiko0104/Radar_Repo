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

# The release helper fixes 5 s. For other lengths, keep its preconditions
# and change the mode 2 stopping interval before enabling the trigger.
proc raw_count_arm {dev cap sid minimum maximum} {
    set snap [rawadc::snapshot $dev]
    if {[dict get $snap sid]==$sid || [dict get $snap control]!=0 ||
        ([dict get $snap status]&0x462)!=0x400 || ([dict get $snap network_status]&0x7ff)!=0x3f ||
        [dict get $snap apply_set]!=0} {error "Check SID, CLEAR, ADC, ARP, LINK and idle: $snap"}
    foreach {key value} {local_ip 0xc0a80a02 local_mac 0x020000000002 peer_ip 0xc0a80a64 local_port 5000 peer_port 12001 board_id 2} {
        if {[dict get $snap $key]!=$value} {error "Wrong receiver network: $key"}
    }
    rawadc::write $cap mode_in 2 1
    rawadc::write $cap span_in 6400000 8
    rawadc::write $cap delay_in 0 8
    rawadc::write $cap min_in $minimum 16
    rawadc::write $cap max_in $maximum 16
    rawadc::write $cap sid_in $sid 16
    rawadc::write $cap control 1 1
    after 100
    return [rawadc::snapshot $dev]
}

proc raw_execute {dev action sid {count 151} {lead 1200}} {
    if {![string is integer -strict $count] || $count<1 || $count>1023} {error "CPI count must be 1..1023"}
    if {![string is integer -strict $lead] || $lead<0 || $lead>1200 || $lead%10} {error "Invalid lead"}
    set period [expr {200*(32000+$lead)}]
    set legacy [expr {$count==151 && $lead==1200}]
    set minimum [expr {$legacy ? 1000000000 : wide($count)*$period-$period/2}]
    set maximum [expr {$legacy ? 1100000000 : wide($count)*$period+$period/2}]
    set snap [rawadc::snapshot $dev]
    set st [dict get $snap status]
    set cap [get_hw_vios -of_objects $dev -filter {CELL_NAME =~ *capture_vio}]
    if {[llength $cap]!=1} {error "Ambiguous raw capture VIO"}
    if {$action eq "status"} {raw_report $snap; return}
    if {$action in {arm arm_live}} {
        set live [expr {$action eq "arm_live"}]
        if {$live && ($count!=152 || $lead!=1000)} {error "Unexpected OEO timing"}
        if {$st & 3 || [dict get $snap sid]==$sid} {error "Busy or reused SID: $snap"}
        puts "RAW_ARM_BEGIN sid=$sid"
        flush stdout
        if {$st & 0x60} {
            foreach v {0 8 0} {rawadc::write $cap control $v 1}
        }
        if {$live} {
            # Keep the network error counters from before the first live trigger.
            set base [rawadc::snapshot $dev]
            puts "OEO_BEFORE tx_aborted=[dict get $base tx_aborted] tx_input_errors=[dict get $base tx_input_errors] tx_cdc_drops=[dict get $base tx_cdc_drops]"
        }
        if {$legacy} {
            set snap [rawadc::arm $dev $sid 2 6400000 0]
        } else {
            set snap [raw_count_arm $dev $cap $sid $minimum $maximum]
        }
        if {[dict get $snap min_in]!=$minimum || [dict get $snap max_in]!=$maximum} {
            error "Wrong duration limits"
        }
        raw_report $snap
        if {$live} {
            # CH4 has been running since tuning. The 100 ms readback is inside DATA.
            if {[dict get $snap sid]!=$sid || ([dict get $snap status]&0xfffffffb)!=0x78b ||
                [dict get $snap samples]<=0 || [dict get $snap events]<1 || [dict get $snap events]>$count ||
                [dict get $snap accepted]!=1 || [dict get $snap rejected] || [dict get $snap gaps]} {
                error "Expected an active OEO stream"
            }
        } elseif {[dict get $snap sid]!=$sid || [dict get $snap samples]!=0 ||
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
        [dict get $snap events]!=($count+1) || [dict get $snap submitted]!=1 ||
        [dict get $snap mac_frames]!=1 || [dict get $snap used]!=0 ||
        [dict get $snap samples]<$minimum || [dict get $snap samples]>$maximum} {
        error "Receiver did not finish a clean $count-CPI stream"
    }
    rawadc::write $cap control 0 1
    puts "RAW_BOARD_DONE sid=$sid"
}

proc raw_main {action sid helper ltx {count 151} {lead 1200}} {
    if {$action ni {arm arm_live finish status abort} || ![string is wideinteger -strict $sid] ||
        ($action ne "status" && $sid<=0)} {error "Invalid raw VIO arguments"}
    source $helper
    raw_execute [raw_device $ltx] $action $sid $count $lead
}
if {[info exists ::argv] && [lindex $::argv 0] eq "raw-batch"} {
    if {[catch {raw_main {*}[lrange $::argv 1 end]} message]} {
        puts stderr "RAW_VIO_FAILED $message"
        exit 1
    }
    puts RAW_VIO_OK
    exit 0
}
