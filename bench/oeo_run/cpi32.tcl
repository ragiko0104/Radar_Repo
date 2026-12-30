# Mode 2: one marker per CPI. Mode 0: exactly one edge, then capture span samples.
lassign $::argv viopath helper ltx sid samples job d w n mode
source $viopath
source $helper
proc go {ltx sid samples job d w n mode} {
    if {$mode ni {0 2} || ($mode==0 && $samples ni {38439936 1000000000 1005844992}) ||
        ($mode==2 && $samples ni {38439936 1005844992}) || $n!=32 || $w!=196.32125 || $d<0 || $d>789} {error "Bad capture geometry"}
    set frames [expr {$samples==1000000000 ? 156 : $samples/6406656}]
    set span [expr {$mode==0 ? $samples : 6406656}]
    set fn [file join .. [format "step%02d.txt" $job]]
    if {[file exists $fn] || [file exists ready.txt]} {error "Stale request"}
    set dev [raw_device $ltx]
    set cap [get_hw_vios -of_objects $dev -filter {CELL_NAME =~ *capture_vio}]
    if {[llength $cap]!=1} {error "capture_vio missing"}
    set snap [rawadc::snapshot $dev]
    puts "PRECHECK $snap"
    if {[dict get $snap control]!=0 || ([dict get $snap status]&3)} {error "Already in use"}
    if {[dict get $snap status]&0x60} {
        foreach v {0 8 0} {rawadc::write $cap control $v 1}
        after 150
    }
    set before [rawadc::snapshot $dev]
    for {set q 0} {$q<35 && ([dict get $before network_status]&0x7ff)!=0x3f} {incr q} {
        after 250
        set before [rawadc::snapshot $dev]
    }
    puts "BEFORE $before"
    if {[dict get $before sid]==$sid || [dict get $before control]!=0 ||
        ([dict get $before status]&0x463)!=0x400 || ([dict get $before network_status]&0x7ff)!=0x3f ||
        [dict get $before apply_set]!=0} {error "ADC or link not ready"}
    foreach {key value} {local_ip 0xc0a80a02 local_mac 0x020000000002 peer_ip 0xc0a80a64 local_port 5000 peer_port 12001 board_id 2} {
        if {[dict get $before $key]!=$value} {error "Unexpected network: $key"}
    }
    rawadc::write $cap mode_in $mode 1
    rawadc::write $cap span_in $span 8
    rawadc::write $cap delay_in 0 8
    rawadc::write $cap min_in [expr {$samples-3203328}] 16
    rawadc::write $cap max_in [expr {$samples+3203328}] 16
    rawadc::write $cap sid_in $sid 16
    puts "LIVE_ARM sid=$sid"
    flush stdout
    rawadc::write $cap control 1 1
    after 150
    set armed [rawadc::snapshot $dev]
    if {([dict get $armed status]&0x479)!=0x401 || [dict get $armed events]!=0 || [dict get $armed samples]!=0 || [dict get $armed sid]!=$sid || [dict get $armed span_in]!=$span} {
        rawadc::write $cap control 4 1
        after 100
        rawadc::write $cap control 0 1
        error "Receiver did not reach armed idle: $armed"
    }
    puts "ARMED $armed"
    set fid [open ready.txt {WRONLY CREAT EXCL}]
    puts $fid $sid
    close $fid
    set fid [open $fn.tmp {WRONLY CREAT EXCL}]
    puts $fid "$d $n $w 1001.04 $sid $frames $mode $samples"
    close $fid
    file rename $fn.tmp $fn
    for {set n 0} {$n<180} {incr n} {
        after 100
        set fin [rawadc::snapshot $dev]
        set st [dict get $fin status]
        if {$st&0x60} {break}
        if {$mode==0 && [dict get $fin accepted]==1 && ($st&8) && ![file exists started.txt]} {
            set fid [open started.tmp {WRONLY CREAT EXCL}]
            puts $fid $sid
            close $fid
            file rename started.tmp started.txt
        }
        if {$n==0} {puts "WAITING $fin"}
    }
    file rename ready.txt ended.txt
    puts "FINISH $fin"
    if {[dict get $fin sid]!=$sid} {error "SID is different"}
    if {$st&3} {
        rawadc::write $cap control 4 1
        after 100
        rawadc::write $cap control 0 1
        puts "ABORTED [rawadc::snapshot $dev]"
        error "No complete triggered capture"
    }
    rawadc::write $cap control 0 1
    if {($st & 0xfffff87b)!=0x30 || ([dict get $fin network_status]&0x7ff)!=0x3f} {error "Board status not clean"}
    foreach {key value} {accepted 1 rejected 0 gaps 0 submitted 1 mac_frames 1 used 0 delay_in 0} {
        if {[dict get $fin $key]!=$value} {error "Unexpected counter: $key"}
    }
    foreach k {tx_cdc_drops tx_input_errors tx_aborted} {
        if {[dict get $fin $k]!=[dict get $before $k]} {error "Network error: $k"}
    }
    if {[dict get $fin mode_in]!=$mode || [dict get $fin span_in]!=$span} {error "Mode changed"}
    if {$mode==0} {
        if {[dict get $fin samples]!=$samples} {error "Wrong sample count"}
        if {[dict get $fin events]!=1} {error "Wrong marker count"}
    } else {
        if {abs([dict get $fin samples]-$samples)>10000} {error "Wrong sample count"}
        if {[dict get $fin events]!=$frames+1} {error "Wrong marker count"}
    }
    puts "CPI32_BOARD_OK $sid"
}
if {[catch {go $ltx $sid $samples $job $d $w $n $mode} msg]} {
    puts "CPI32_FAILED: $msg"
    exit 1
}
exit 0
