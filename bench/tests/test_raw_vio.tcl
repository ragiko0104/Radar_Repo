# Run with tclsh only. Supply the local a4_r2 scripts/raw_adc_arm.tcl.
# Exercise the actual helper and controller against in-memory probes.
if {$argc != 1 || [llength [info commands open_hw_manager]]} {error "Use plain tclsh with the helper path"}
source [lindex $argv 0]
source [file join [file dirname [info script]] .. raw raw_vio.tcl]
proc get_hw_vios {args} {
    if {[llength $args] == 4} {return capture_vio}
    return {capture_vio network_vio}
}
set capture_vio {status samples accepted rejected submitted mac_frames peak used events first_lost crc gaps sid
                 control mode_in span_in delay_in min_in max_in sid_in}
set network_vio {network_status tx_packets tx_cdc_drops tx_aborted tx_input_errors arp_requests
                 local_mac local_ip peer_ip local_port peer_port board_id apply_set}
proc get_hw_probes {arg core} {return [set ::$core]}
proc refresh_hw_vio {args} {}
proc get_property {key probe} {
    if {$key in {NAME CELL_NAME}} {return $probe}
    return [format %llx $::v($probe)]
}
proc set_property {key value probe} {
    if {$key eq "OUTPUT_VALUE"} {set ::v($probe) [expr 0x$value]}
}
proc commit_hw_vio {probe} {
    global v early
    if {$probe ne "control"} {return}
    switch $v(control) {
        8 {set v(status) 0x780}
        4 {set v(status) 0x7c0}
        1 {
            set v(sid) $v(sid_in)
            set v(status) 0x783
            set v(events) $early
            set v(samples) 0
            if {$early==4} {
                array set v {status 0x78f samples 20100000 accepted 1 rejected 0 gaps 0}
            }
        }
    }
}
proc reject {script} {if {![catch {uplevel 1 $script}]} {error "Unexpected success: $script"}}
foreach name [concat $capture_vio $network_vio] {set v($name) 0}
array set v {status 0x780 network_status 0x3f local_ip 0xc0a80a02 local_mac 0x020000000002
             peer_ip 0xc0a80a64 local_port 5000 peer_port 12001 board_id 2}
set early 0
set id 1798094005515
raw_execute dev arm $id
if {$v(mode_in)!=2 || $v(delay_in)!=0 || $v(span_in)!=6400000 ||
    $v(min_in)!=1000000000 || $v(max_in)!=1100000000} {error "Stream settings"}
reject {raw_execute dev arm 732}
reject {raw_execute dev abort 732}
reject {raw_execute dev finish $id}
array set v {status 0x7b4 accepted 1 submitted 1 mac_frames 1 samples 1002640000 events 151 crc 0x839379dc}
reject {raw_execute dev finish $id}
set v(events) 152
raw_execute dev finish $id
if {$v(control)!=0} {error "Gate remained high"}
reject {raw_execute dev arm $id}
set early 1
reject {raw_execute dev arm 733}
if {$v(sid)!=733} {error "Rearm failed"}
raw_execute dev abort 733
if {$v(control)!=0 || !($v(status)&64)} {error "Abort failed"}
set v(network_status) 0x1f
reject {raw_execute dev arm 734}
set v(network_status) 0x3f
set early 0
reject {raw_execute dev arm 735 1024 0}
reject {raw_execute dev arm 735 0 0}
reject {raw_execute dev arm 735 18 11}
foreach {count lead} {1 0 2 10 18 0 18 1200 520 0 1023 1200} {
    incr id
    raw_execute dev arm $id $count $lead
    set period [expr {200*(32000+$lead)}]
    set n [expr {wide($count)*$period}]
    if {$v(min_in)!=$n-$period/2 || $v(max_in)!=$n+$period/2} {error "Custom duration"}
    set v(status) 0x7b4
    set v(samples) $n
    set v(events) $count
    reject {raw_execute dev finish $id $count $lead}
    incr v(events)
    raw_execute dev finish $id $count $lead
}
incr id
reject {raw_execute dev arm_live $id 152 0}
reject {raw_execute dev arm_live $id 152 1000}
raw_execute dev abort $id
set early 4
incr id
raw_execute dev arm_live $id 152 1000
if {$v(min_in)!=999900000 || $v(max_in)!=1006500000} {error "Live arm duration"}
array set v {status 0x7b4 samples 1003200000 events 153}
raw_execute dev finish $id 152 1000
puts RAW_VIO_TEST_PASS
