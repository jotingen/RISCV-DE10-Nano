if fatload mmc 0:1 0x10000000 doom.bin; then
    if fatload mmc 0:1 0x11a00000 doom/game.wad 2000001; then
        go 0x10000000 ${filesize}
    else
        echo Missing doom/game.wad on the SD card
    fi
fi
