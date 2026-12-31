if fatload mmc 0:1 0x10000000 fw_jump.bin; then
    if fatload mmc 0:1 0x10400000 Image; then
        if fatload mmc 0:1 0x13e00000 de10nano.dtb; then
            echo Starting OpenSBI and Linux
            go 0x10000000
        else
            echo Linux boot failed: could not load de10nano.dtb
        fi
    else
        echo Linux boot failed: could not load Image
    fi
else
    echo Linux boot failed: could not load fw_jump.bin
fi
