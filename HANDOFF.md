# LC II recovery and donor assessment

## Objective and baseline

Restore reliable Mac LC II operation on MiSTer using proven implementations from sibling cores. This is separate from the completed LC II OSD, Alt/Win, and Template commits tracked in the workspace's [Mac sweep handoff](../handoffs/mac-sweep.md).

- Inspected clean `sweep-lcii` at `483b013`. Quartus builds the 68030 PMMU kernel and Mac bus wrapper via `rtl/tg68k/TG68K.qip`. Cache is disabled in the active wrapper. The default RAM setting is 4 MB, with 2 MB fallback and a separate 10 MB path. Keep the LC II ROM overlay, RAM mapping, PDS/open-bus behavior, and BERR/PMMU timing when adapting donors.
- Verified all four byte-lane SHA-1 hashes of `releases/boot0.rom` against MAME's [Mac LC II ROM set](https://github.com/mamedev/mame/blob/master/src/mame/apple/maclc.cpp). The image is 512 KiB, Mac checksum `35C28F5F`, SHA-256 `18c3de07ca15cf66dfbaa5984aca34b48a2d7b4d0d8c7656f79533899ccec0a0`. The files `boot0.rom.stock` and `boot0-lc.rom` are byte-identical and have LC header `350EACF0`. Dani's README carries LC CPU/RAM/ROM instructions. Treat its feature status as historical until reproduced. [Apple's LC II Developer Note](https://leopard-adc.pepas.com/documentation/Hardware/Developer_Notes/Macintosh_CPUs-68K_Desktop/Mac_LC_II.pdf) specifies the 68030, 4 MB onboard, up to 10 MB total, and one internal SuperDrive.
- No verified current hardware boot baseline. Dani reported hardware success for the PDS probe fix (`23facf9`) and a focused simulation pass for Format-B continue-past (`280f671`). The inherited full-system simulation disabled unmapped BERR and wedged at task dispatch in that run. The bundled June 25 RBF was added at `d545bc2`; its build inputs and behavior on current hardware are unverified.

## Donors

Use MacLC_MiSTer `d1b90db2` (the November 15 release) for the primary comparison. The current LC checkout is on an IIe development branch.

| Subsystem | Candidate and integration boundary |
| --- | --- |
| NCR5380 and SCSI targets | First port candidate is LC `3017ba75`. LC II still gates the shared HPS buffer strobe with SCSI BSY in `rtl/ncr5380.sv`; the LC fix qualifies it with the target's slot ACK. LC II already shares the bus with PRAM, even without CD audio. Exercise both disk slots and PRAM. Investigate `0ae65135` separately: its prefetch invalidation and `verilator/tb_scsi_pf.v` target the donor's later RAM implementation. Keep IDs 6/5 and guest pseudo-DMA timing. |
| Egret, VIA, ADB, PRAM and reset | LC `8c62ccf2` and `97b7928b` provide HC05 level IRQ and Mac-epoch RTC fixes. Compare release PRAM mount handling with LC II's existing ready gate. Trace E-clock cadence before adapting LC `33ebdd19`; LC II still divides VIA timer enables by two. Include VIA shift traffic and reset order in the review. |
| SWIM and floppy | Take the LC SWIM1 path as a group: SWIM, drive model, track codecs, and HPS loader/writer (`eebf4eaa` plus preceding read fixes). Verify one internal drive, GCR and MFM reads, eject/remount, then write and format on scratch images. LC has remount and write benches; the later remount fix and hardware status should be reviewed separately. MacPlus IWM and LC475 SWIM2 are secondary references. |
| V8 video, audio and SCC | LC has true per-monitor pixel clocks (`c1a9b8c4`), the ARIEL palette M10K change (`b541a783`), ASC FIFO and byte-lane fixes (`76abb573`, `ebf605e2`), and SCC fixes (`7c743eb8`, `49786adf`, `eed94b36`). Verify clocks, blanking, guest IRQs, and data lanes. LC II has a packed BRAM framebuffer and its own edge fixes; compare these before considering the LC checkout's later DDR3 work. `rtl/v8_clocks.sv` is identical to the pinned release. |
| 68030 CPU and PMMU | Use `C:/Workspace/Git/MacSE30_MiSTer/rtl/tg68k` as the donor. This local snapshot has a November 24 changelog and no separate Git metadata. Its `TG68KdotC_Kernel.vhd` SHA-256 is `27fcb4f39306b9bcf8fcf9d730ae717fc195b155e6df74762131e774c14cc59b`. The kernel retains a `DATA_WIDTH=16` configuration. Use MacIIvi's SingleStepTests as supplemental coverage. |

### SE/30 CPU integration

- Start with the donor's four VHDL files (package, ALU, PMMU, kernel) in 16-bit mode behind the LC II bus wrapper. Reconcile the kernel ports and qualify the width-specific paths. The SE/30 wrapper uses a 32-bit DSACK bus with SIZ, whereas the LC II has 16-bit DTACK/UDS/LDS and uses E/VPA/VMA for peripheral cycles. Keep the LC II board interface and retest its timing. Defer the donor's cache, pacing, posted writes, and FPU.
- Verify two-word PMMU descriptor reads and writes, SDRAM read-valid gating, FC7 autovector and bus-error paths, and Format-B continue-past. The donor reports whole-instruction replay when RTE returns with DF set, which can repeat side-effecting I/O. Include this case in LC II checks before claiming virtual-memory fidelity. The donor reports Mac OS, A/UX, and NetBSD hardware runs through SE/30 and IIcx board logic. LC II integration remains untested.

## Verification and next step

Assessment only. Compared active source manifests, donor revisions, wiring, and ROM hashes. No RTL, inherited docs, or adjacent checkouts changed. No build, simulation, or hardware run. The first ROM hash attempt hit the Windows Python alias; PowerShell/.NET verified the bytes and hashes.

1. Establish the hardware baseline with a fresh core load, stock LC II ROM, default 4 MB, and no boot media. Record the exact RBF/hash, ROM hash, and first screen reached. Use the June RBF as a historical comparison and build `MacLCii.qpf` in Quartus for the current source baseline. Record timing, missing-disk prompt or failure, then a System 7.1 boot on a read-only or disposable SCSI image and a guest Restart. Compare with MAME `maclc2` at the first divergence if it stalls.
2. For the CPU port, compile and elaborate the four SE/30 VHDL files in 16-bit mode with the adapted LC II wrapper, then run the bus, PMMU, and fault checks above before the first RBF. Keep the narrow SCSI slot-ACK fix and its directed shared-buffer test independent of the CPU change.
