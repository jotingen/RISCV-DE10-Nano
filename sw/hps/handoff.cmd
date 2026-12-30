# ARM HPS U-Boot boot script (u-boot.scr on FAT partition 1): load the RISC-V
# SoC from the card, then lend it the microSD and USB-UART console pins.
# Written for both Terasic's U-Boot 2013 and mainline U-Boot, so it avoids
# newer hush features. Interrupt autoboot and set riscv_sd=no or
# riscv_console=no, then "run bootcmd", to keep either with the ARM.
#
# Status: hps_gp_out (ff706010) bit 0 = SD grant, bit 1 = console grant;
# hps_gp_in (ff706014) = 0x5344 signature, then the grants as the FPGA sees them.
#
# Progress goes to the UART console as "HPS [n/5]" lines until the console is
# handed over. The HPS LED (HPS_GPIO53, GPIO1 bit 24) is lit while the script
# runs and blinks at 0.5 Hz once the ARM is parked, so it shows the ARM is
# alive after the console belongs to the RISC-V SoC. It stays dark if the
# preloader did not set the pin up as a GPIO.
mw.l ff706010 0
setenv rv_ok no
# Terasic's old hush drops empty expansions from the argument list.
if test "x${rbfaddr}" = x; then
    setenv rbfaddr 03000000
fi

echo
echo ==== HPS: RISC-V SoC boot script, sw/hps/handoff.cmd ====
echo HPS: ARM U-Boot is running from the microSD card
echo HPS: options riscv_sd=${riscv_sd} riscv_console=${riscv_console} rbfaddr=${rbfaddr}

setenv rv_led no
if itest.l *ffd08494 == 0; then
    if itest.l *ffd086a8 == 1; then
        setexpr.l rv_x *ffd05014 \& 04000000
        if itest.l ${rv_x} == 0; then
            setenv rv_led yes
        fi
    fi
fi
if test "${rv_led}" = yes; then
    setexpr.l rv_x *ff709004 \| 01000000
    mw.l ff709004 ${rv_x}
    setexpr.l rv_x *ff709000 \| 01000000
    mw.l ff709000 ${rv_x}
    echo HPS: HPS LED on, it blinks once the ARM is parked
else
    echo HPS: HPS LED is not a GPIO on this preloader, no heartbeat
fi

echo HPS [1/5] loading fpga.rbf from FAT partition 1
if fatload mmc 0:1 ${rbfaddr} fpga.rbf; then
    echo HPS [1/5] read ${filesize} bytes, configuring the FPGA
    if fpga load 0 ${rbfaddr} ${filesize}; then
        setenv rv_ok yes
        echo HPS [1/5] FPGA configured
    else
        echo HPS [1/5] FPGA manager status and control:
        md.l ff706000 2
        echo HPS [1/5] FPGA configuration pin status:
        md.l ff706850 1
    fi
fi
if test "${rv_ok}" = no; then
    echo HPS [1/5] FAILED: could not configure the FPGA from fpga.rbf
fi

if test "${rv_ok}" = yes; then
    sleep 1
    setexpr.l rv_sig *ff706014 \& ffff0000
    if itest.l ${rv_sig} != 53440000; then
        echo HPS [2/5] FAILED: signature ${rv_sig}, the FPGA is not running the RISC-V SoC
        setenv rv_ok no
    else
        echo HPS [2/5] RISC-V SoC signature 5344 found
    fi
fi

# Enable the bridges. The bootloader's handoff mask can leave the
# FPGA-to-SDRAM port in reset even when this command succeeds.
if test "${rv_ok}" = yes; then
    if bridge enable; then
        echo HPS [3/5] FPGA bridge command completed
    else
        if run bridge_enable_handoff; then
            echo HPS [3/5] FPGA bridge handoff completed
        else
            echo HPS [3/5] FAILED: could not enable the FPGA-to-SDRAM port
            setenv rv_ok no
        fi
    fi
fi

# Check the preloader's mapping for 128-bit Avalon-MM command port 0,
# with read and write FIFOs 0 and 1 mapped to it. Do not reconfigure live DDR.
if test "${rv_ok}" = yes; then
    setenv rv_ddr ok
    setexpr.l rv_width *ffc25064 \& 3
    setexpr.l rv_access *ffc25078 \& 3
    if itest.l ${rv_width} != 2; then
        setenv rv_ddr bad
    fi
    if itest.l ${rv_access} != 3; then
        setenv rv_ddr bad
    fi
    for reg in ffc25068 ffc2506c; do
        setexpr.l rv_map *${reg} \& 7
        if itest.l ${rv_map} != 0; then
            setenv rv_ddr bad
        fi
    done
    for reg in ffc25070 ffc25074; do
        setexpr.l rv_map *${reg} \& ff
        if itest.l ${rv_map} != 0; then
            setenv rv_ddr bad
        fi
    done
    if test "${rv_ddr}" = ok; then
        # fpgaportrst: bits 0/1 = read, 4/5 = write, 8 = command.
        setexpr.l rv_reset *ffc25080 \| 133
        mw.l ffc25080 ${rv_reset}
        setexpr.l rv_reset *ffc25080 \& 133
        if itest.l ${rv_reset} == 133; then
            echo HPS [3/5] FPGA SDRAM port 0 released
        else
            echo HPS [3/5] FAILED: FPGA SDRAM port 0 reset readback, skip DDR3 tests
        fi
    else
        echo HPS [3/5] FAILED: incompatible FPGA SDRAM port 0 mapping, skip DDR3 tests
    fi
    echo HPS [3/5] SDRAM FPGA port registers ffc25060..ffc25080:
    md.l ffc25060 9
fi

# SD card: hold the HPS controller in reset (keeping other peripherals' reset
# state), select LoanIO, then route the six pads to GPIO/LoanIO. This is the
# last MMC access; reading the card again needs a power cycle.
setenv rv_grant 0
if test "${rv_ok}" = yes; then
    if test "x${riscv_sd}" = xno; then
        echo HPS [4/5] riscv_sd=no, the SD card stays with the HPS
    else
        setenv rv_sd ok
        for reg in ffd08450 ffd08458 ffd0845c ffd08474 ffd08478 ffd0847c; do
            if itest.l *${reg} != 3; then
                setenv rv_sd bad
            fi
        done
        if test "${rv_sd}" = bad; then
            echo HPS [4/5] FAILED: unexpected SDMMC pin mux, SD card stays with the HPS
        else
            setexpr.l rv_reset *ffd05014 \| 00400000
            mw.l ffd05014 ${rv_reset}
            for reg in ffd08664 ffd0866c ffd08670 ffd08688 ffd0868c ffd08690; do
                mw.l ${reg} 0
            done
            for reg in ffd08450 ffd08458 ffd0845c ffd08474 ffd08478 ffd0847c; do
                mw.l ${reg} 0
            done
            for reg in ffd08664 ffd0866c ffd08670 ffd08688 ffd0868c ffd08690 ffd08450 ffd08458 ffd0845c ffd08474 ffd08478 ffd0847c; do
                if itest.l *${reg} != 0; then
                    setenv rv_sd bad
                fi
            done
            if test "${rv_sd}" = bad; then
                echo HPS [4/5] FAILED: SD pin mux readback failed, power cycle to retry
            else
                setenv rv_grant 1
                mw.l ff706010 ${rv_grant}
                sleep 1
                setexpr.l rv_x *ff706014 \& ffffffff
                if itest.l ${rv_x} != 53440001; then
                    echo HPS [4/5] WARNING: status ${rv_x}, the FPGA did not see the SD grant
                fi
                echo HPS [4/5] SD card granted to the RISC-V SoC, the HPS no longer uses it
            fi
        fi
    fi
fi

# Console: UART0 RX/TX are HPS I/O Set 0 (GENERALIO1/2, LoanIO 49/50), mux 1.
# After the switch this console shows the RISC-V 16550 at the same 115200 8N1.
if test "${rv_ok}" = yes; then
    if test "x${riscv_console}" = xno; then
        echo HPS [5/5] riscv_console=no, the console stays with the ARM
    else
        if itest.l *ffd08484 != 1; then
            echo HPS [5/5] FAILED: UART0 is not on the expected pins, console stays with the ARM
        else
            if itest.l *ffd08488 != 1; then
                echo HPS [5/5] FAILED: UART0 is not on the expected pins, console stays with the ARM
            else
                echo HPS [5/5] console handed to the RISC-V SoC, ARM output ends here
                echo HPS: the HPS LED blinking means the ARM is parked and healthy
                echo ==== RISC-V SoC output follows ====
                sleep 1
                mw.l ffd08698 0
                mw.l ffd0869c 0
                mw.l ffd08484 0
                mw.l ffd08488 0
                setexpr rv_grant ${rv_grant} \| 2
                mw.l ff706010 ${rv_grant}
            fi
        fi
    fi
fi

# Park once the FPGA is loaded: never return to the boot targets, which would
# use the card or start Linux on the DDR3 the RISC-V SoC owns. Blink the HPS
# LED as a heartbeat.
if test "${rv_ok}" = yes; then
    echo HPS: parked, press the HPS reset or power-cycle to restart
    while itest 1 == 1; do
        sleep 1
        if test "${rv_led}" = yes; then
            setexpr.l rv_x *ff709000 \^ 01000000
            mw.l ff709000 ${rv_x}
        fi
    done
fi
echo HPS: handoff did not complete, continuing with the normal boot
