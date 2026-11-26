#!/usr/bin/env bash
# Regenerate the Verilator CPU from the VHDL used by Quartus.
set -eu

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec bash "$repo/rtl/tg68k/convert_to_verilog.sh"
