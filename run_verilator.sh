#!/usr/bin/env bash
# Pemakaian: ./run_verilator.sh <nama_testbench> [vcd]
# Contoh   : ./run_verilator.sh tb_apb_sdio
set -e
cd "$(dirname "$0")"
TB=${1:-tb_apb_sdio}
mkdir -p build
verilator --binary --timing -j 2 \
    -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-UNOPTFLAT \
    --trace --top-module "$TB" -Mdir "build/vl_$TB" -o sim \
    sim/"$TB".v sim/sdio_device_model.v sim/ahb_mem_model.v sim/iobuf_model.v rtl/*.v
cd build
if [ "$2" = "vcd" ]; then "./vl_$TB/sim" +vcd; else "./vl_$TB/sim"; fi
