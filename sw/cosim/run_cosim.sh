#!/usr/bin/env bash
# Ko-simulasi program C melawan RTL.
# Pemakaian: ./run_cosim.sh
set -e
cd "$(dirname "$0")"
SW=..
IP=../..
B=build
mkdir -p $B

# 1. Kompilasi program C seperti biasa (C murni), main() diganti nama
gcc -O1 -Wall -Wextra -c -I. -I$SW -DSDIO_PORT_CUSTOM='"port_cosim.h"' $EXTRA_CFLAGS \
    $SW/sdio_host_driver.c -o $B/sdio_host_driver.o
gcc -O1 -Wall -Wextra -c -I. -I$SW -DSDIO_PORT_CUSTOM='"port_cosim.h"' -Dmain=sdio_test_main $EXTRA_CFLAGS \
    $SW/sdio_tests.c -o $B/sdio_tests.o

# 2. RTL + model + harness C++
#    Hapus program lama: objek di -LDFLAGS bukan dependensi make, jadi tanpa
#    ini perubahan di file C tidak ikut ter-link.
rm -f $B/vl/cosim
verilator --cc --exe --build -j 2 -O2 \
    -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-UNOPTFLAT -Wno-MULTIDRIVEN \
    --top-module tb_cosim -Mdir $B/vl -o cosim \
    tb_cosim.v $IP/sim/sdio_device_model.v $IP/sim/ahb_mem_model.v $IP/sim/iobuf_model.v \
    $IP/rtl/litesdcard_core.v $IP/rtl/apb2wb.v $IP/rtl/wb2ahb.v $IP/rtl/sdio_card_irq.v \
    $IP/rtl/sdio_sse200_top.v \
    $(pwd)/cosim_main.cpp \
    -LDFLAGS "$(pwd)/$B/sdio_host_driver.o $(pwd)/$B/sdio_tests.o" > $B/build.log 2>&1 \
    || { tail -40 $B/build.log; exit 1; }

# 3. Jalankan (lewati dengan NORUN=1)
[ -n "$NORUN" ] || ./$B/vl/cosim
