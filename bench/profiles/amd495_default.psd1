@{
    Vivado = 'M:\Xilinx\Vivado\2020.2\bin\vivado.bat'
    Xsct = 'M:\Xilinx\Vitis\2020.2\bin\xsct.bat'
    Matlab = 'M:\Software\Matlab2026b\bin\matlab.exe'
    Python = 'M:\Software\Anaconda3\python.exe'
    XilinxVitis = 'M:\Xilinx\Vitis\2020.2'
    XilinxVivado = 'M:\Xilinx\Vivado\2020.2'

    FpgaRoot = 'M:\FPGAProj\lms\47DR_ISAR_HRRP_UDP'
    CountRoot = 'M:\FPGAProj\lms\count_rvudp_vio'
    DdsRoot = 'M:\FPGAProj\lms\DDS_MultiLFM_UDP_motion_2x10'
    RvRoot = 'M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\RV_ISAR_Path'
    MdRoot = 'M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\MD_ZT'
    MatlabResearchLibRoot = 'M:\MatlabProj\lms\FPGA_HRRP_UDP_opticalInjection\matlab_research_lib'

    HostIp = '192.168.10.100'
    OeoAwgIp = '192.168.1.4'
    AwgIp = '192.168.1.3'
    AwgMaxBatchSamplesMark = 8000000000L
    UxrIp = '192.168.1.2'
    DsoTriggerSource = 'AUX'
    DsoTriggerSlope = 'NEG'
    DsoTriggerLevelV = 0.4
    Dds = @{
        Ip = '192.168.10.1'; Mac = '02:00:00:00:00:01'; BoardId = 1
        Port = 5000; HostPort = 12000 # .1 is loaded separately on the local PC
    }
    Hrrp = @{
        Ip = '192.168.10.2'; Mac = '02:00:00:00:00:02'; BoardId = 2
        Port = 5000; HostPort = 12001; JtagSn = '47DRHRRP0002'; Uart = 'COM21'
    }
    Count = @{
        Ip = '192.168.10.3'; Mac = '02:00:00:00:00:03'; BoardId = 3
        Port = 5000; HostPort = 12002; JtagSn = '47DRCOUNT001'; Uart = 'COM11'
        IlaClockMHz = 200.0
    }
    ForbiddenBiasCom = 'COM23' # .2 manual only
    BiasCom = 'COM13'          # .3
    BiasBaud = 9600
    UartBaud = 115200

    DefaultMode = 'A'
    Images = @{
        fixg5_d2 = @{
            ExportDir = 'fixg5_d2'; InitDir = 'fixg5_d2_init'
            ImageBase = 'myrftest_dual_trig_delay_fixed_g5'
            XsaName = '47DR_ISAR_HRRP_UDP.xsa'; FsblName = 'fsbl_a53.elf'; ElfName = 'ISAR_PL_UDP_init.elf'
            RangeFftPoints = 32768; RangeFftBits = 16; SupportsPerCoreOverflow = $false
            PassRcmcRadius = $true; DefaultRcmcRadius = 250
            DefaultDelayUs = 1200; DefaultBiasKhz = $null
        }
        dly_d3 = @{
            ExportDir = 'dly_d3'; InitDir = 'dly_d3_init'
            ImageBase = 'myrftest_dual_trig_delay'
            XsaName = '47DR_ISAR_HRRP_UDP.xsa'; FsblName = 'fsbl_a53.elf'; ElfName = 'ISAR_PL_UDP_init.elf'
            RangeFftPoints = 32768; RangeFftBits = 16; SupportsPerCoreOverflow = $false
            PassRcmcRadius = $false; DefaultRcmcRadius = 80
            DefaultDelayUs = 1200; DefaultBiasKhz = $null
        }
        '6us_d1' = @{
            ExportDir = '6us_d1'; InitDir = '6us_d1_init'
            ImageBase = 'myrftest_dual_6us'
            XsaName = '47DR_ISAR_HRRP_UDP.xsa'; FsblName = 'fsbl_a53.elf'; ElfName = 'ISAR_PL_UDP_init.elf'
            RangeFftPoints = 4096; RangeFftBits = 12; SupportsPerCoreOverflow = $true
            PassRcmcRadius = $true; DefaultRcmcRadius = 80
            DefaultDelayUs = 0; DefaultBiasKhz = '50000'
        }
    }
    Modes = @{
        A = @{
            ExportDir = 'fixg5_d2'
            DdsCycleMethod = 'setMotionCycle'
            RelayLoMode = 'step2x10'
            DefaultRcmcRadius = 250
            PassRcmcRadius = $true
            MatlabLoTrackingMode = 'MOVING_QUANTIZED_400MHZ'
            MatlabCropWindowMode = 'FIXED_FIRST_PULSE'
        }
        B = @{
            ExportDir = 'dly_d3'
            DdsCycleMethod = 'setBurstCycle'
            RelayLoMode = 'burst'
            DefaultRcmcRadius = 80
            PassRcmcRadius = $false
            MatlabLoTrackingMode = 'FIXED_FIRST_PULSE'
            MatlabCropWindowMode = 'MOVING_VELOCITY'
        }
    }
    DelayUs = 1200
    Samples = 240000
    RangeOffsetM = -90
    LoOffsetUs = -0.095
    LoPriSec = 0.001
    LoAckTimeoutMs = 200
    LoChannel = 2
    LoSampleRateGSa = 40
    LoCaptureDurationMs = 1.0
    LoTimebaseDelayMs = 1.2
    DefaultModelFile = 'build\compress_20261207_232359\chassis18_H.mat'
    SilenceMs = 1.2
    Subframes = 32
}
