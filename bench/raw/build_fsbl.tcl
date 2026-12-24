# Offline XSCT 2020.2. Generate the A53 FSBL from the same XSA as the capture ELF.
if {$argc != 2} {error "Usage: build_fsbl.tcl raw.xsa fresh_workspace"}
lassign $argv xsa ws
set xsa [file normalize $xsa]
set ws [file normalize $ws]
if {[file exists $ws] || ![file isfile $xsa] || [file tail $xsa] ne "pl_udp_raw_adc.xsa"} {
    error "Need the raw ADC XSA and a new workspace"
}
file mkdir $ws
setws $ws
platform create -name raw_platform -hw $xsa -arch 64-bit -fsbl-target psu_cortexa53_0 -out $ws
platform write
domain create -name standalone_psu_cortexa53_0 -os standalone -proc psu_cortexa53_0 \
    -runtime cpp -arch 64-bit -support-app empty_application
platform generate
set src [file join $ws raw_platform export raw_platform sw raw_platform boot fsbl.elf]
if {![file isfile $src]} {error "FSBL was not generated at $src"}
file copy $src [file join $ws fsbl_a53.elf]
puts "RAW_FSBL_READY"
exit 0
