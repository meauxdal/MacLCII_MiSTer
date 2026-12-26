#!/usr/bin/env bash
# Build and run tb_lcii (Verilator 5, GHDL for the CPU), from WSL:
#   sim/system/run.sh [plusargs...]      e.g. +MS=20 +TRACE=sim/system/obj/lcii.tr
# The TG68K kernel is converted from the VHDL Quartus uses, with tg68k.v's
# generics (the synthesized module takes dummy parameters for tg68k.v's
# overrides), into obj/ when the VHDL changes.  Verilator builds in WSL's own
# filesystem (VL), much faster than /mnt/c.  Runs from the repo root
# (Egret's ROM).
set -eu
cd "$(dirname "$0")/../.."
OBJ=sim/system/obj
VL=${VL:-$HOME/.cache/lcii_tb}
mkdir -p $OBJ/ghdl

T=rtl/tg68k
G="-fsynopsys -fexplicit --workdir=$OBJ/ghdl"
if [ ! -f $OBJ/kernel.v ] || [ -n "$(find $T -name '*.vhd' -newer $OBJ/kernel.v)" ]; then
  for f in TG68K_Pack TG68K_ALU TG68K_PMMU_030 TG68KdotC_Kernel; do ghdl -a $G $T/$f.vhd 2>/dev/null; done
  ghdl synth $G --latches -gSR_Read=2 -gVBR_Stackframe=2 -gextAddr_Mode=2 -gMUL_Mode=2 -gDIV_Mode=2 \
    -gBitField=2 -gBarrelShifter=2 -gMUL_Hardware=1 -gDATA_WIDTH=32 \
    --out=verilog TG68KdotC_Kernel 2>/dev/null |
    sed 's/^module TG68KdotC_Kernel$/module TG68KdotC_Kernel #(parameter SR_Read=0, VBR_Stackframe=0, extAddr_Mode=0, MUL_Mode=0, DIV_Mode=0, BitField=0, BarrelShifter=0, MUL_Hardware=0, CPU020=0, PMMU=0, DATA_WIDTH=0)/'     > $OBJ/kernel.v.tmp
  mv $OBJ/kernel.v.tmp $OBJ/kernel.v
fi

verilator --binary --timing -j 0 -O3 --x-assign fast --x-initial fast \
  -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN -Wno-UNOPTFLAT \
  --top-module tb_lcii -Mdir $VL -o tb_lcii \
  sim/system/tb_lcii.sv $OBJ/kernel.v \
  $T/tg68k.v $T/hmmu.v $T/cache030.v $T/pace030.v \
  rtl/lcii_machine.v rtl/v8.v rtl/via6522.v rtl/scc8530.v rtl/scc8530_chan.v \
  rtl/ncr53c80.v rtl/scsi_bus.v rtl/scsi.v rtl/swim.v rtl/fdhd.v \
  rtl/egret/egret.sv rtl/egret/m68hc05_core.sv rtl/egret/m68hc05_alu.sv \
  rtl/adb_device.sv rtl/pseudovia.sv rtl/v8_asc.sv rtl/ariel.sv rtl/v8_video.sv rtl/vram_ddr3.sv rtl/vram_bram.sv \
  > $OBJ/build.log 2>&1 || { grep -m 20 -i "%Error" $OBJ/build.log; exit 1; }

$VL/tb_lcii "$@"
