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
| NCR5380 and SCSI targets | First port candidate is LC `3017ba75`. LC II still gates the shared HPS buffer strobe with SCSI BSY in `rtl/ncr5380.sv`; the LC fix qualifies it with the target's slot ACK. LC II already shares the bus with PRAM, even without CD audio. Exercise both disk slots and PRAM. Investigate `0ae65135` separately: its prefetch invalidation and `verilator/tb_scsi_pf.v` target the donor's later RAM implementation. Preserve guest pseudo-DMA timing. |
| Egret, VIA, ADB, PRAM and reset | LC `8c62ccf2` and `97b7928b` provide HC05 level IRQ and Mac-epoch RTC fixes. Compare release PRAM mount handling with LC II's existing ready gate. Trace E-clock cadence before adapting LC `33ebdd19`; LC II still divides VIA timer enables by two. Include VIA shift traffic and reset order in the review. |
| SWIM and floppy | Take the LC SWIM1 path as a group: SWIM, drive model, track codecs, and HPS loader/writer (`eebf4eaa` plus preceding read fixes). Verify one internal drive, GCR and MFM reads, eject/remount, then write and format on scratch images. LC has remount and write benches; the later remount fix and hardware status should be reviewed separately. MacPlus IWM and LC475 SWIM2 are secondary references. |
| V8 video, audio and SCC | LC has true per-monitor pixel clocks (`c1a9b8c4`), the ARIEL palette M10K change (`b541a783`), ASC FIFO and byte-lane fixes (`76abb573`, `ebf605e2`), and SCC fixes (`7c743eb8`, `49786adf`, `eed94b36`). Verify clocks, blanking, guest IRQs, and data lanes. LC II has a packed BRAM framebuffer and its own edge fixes; compare these before considering the LC checkout's later DDR3 work. `rtl/v8_clocks.sv` is identical to the pinned release. |
| 68030 CPU and PMMU | Use `C:/Workspace/Git/MacSE30_MiSTer/rtl/tg68k` as the donor. This local snapshot has a November 24 changelog and no separate Git metadata. Its `TG68KdotC_Kernel.vhd` SHA-256 is `27fcb4f39306b9bcf8fcf9d730ae717fc195b155e6df74762131e774c14cc59b`. The kernel retains a `DATA_WIDTH=16` configuration. Use MacIIvi's SingleStepTests as supplemental coverage. |

## SE/30 CPU integration

- Imported the SE/30 package, ALU, PMMU and kernel into `rtl/tg68k`. The kernel uses its default 16-bit configuration. The LC II wrapper retains DTACK/UDS/LDS, E/VPA/VMA, its two-word PMMU walker and existing SDRAM read-valid gate. It now distinguishes an acknowledged beat from a PMMU fault release, parks invalid translations, and handles kernel-internal completions. The LC II exception diagnostics remain wired. The donor's cache, pacing, posted writes, and FPU are outside this port.
- Regenerated the Verilator kernel with WSL GHDL 5.0.1. The two regeneration entry points now use the same script. GHDL's first direct-to-worktree attempt stopped after writing a partial file. Generating in Linux temporary storage and moving the complete outputs succeeded.
- Removed the old blanket kernel/PMMU multicycle exception in `MacLCii.sdc`. The donor has kernel and PMMU state that updates on every system clock. Quartus timing is unverified.
- `verilator/tb_tg68k_bus.v` passed in ModelSim 10.5b (VHDL kernel) and Verilator 5.032 (GHDL netlist). It checks reset-vector reads, delayed DTACK, split longword writes, a write-only CLR, Format-B continue-past, and a translated write with descriptor U/M writeback. Icarus propagated unknown values at reset in the initial smoke test. Use ModelSim or Verilator for this bench.
- The full Verilator model elaborated and `sim_main.o` compiled. Marked two existing CPU/VIA diagnostic nets visible in `verilator/tg68k_debug.vlt` after Verilator optimized away the C++ references. Full simulator link and ROM boot are pending.
- The donor reports whole-instruction replay when RTE returns with DF set, which can repeat side-effecting I/O. Include that case in LC II checks before claiming virtual-memory fidelity. The donor reports Mac OS, A/UX, and NetBSD hardware runs through SE/30 and IIcx board logic.

## Verification and next step

The historical LC II RBF and stock ROM are the available hardware comparison. No full Quartus build or MiSTer run was performed. The focused bench uses a model memory with delayed DTACK, so it does not exercise the MiSTer SDRAM interface, VIA timing, or interrupt acknowledgement.

1. Establish the hardware baseline with a fresh core load, stock LC II ROM, default 4 MB, and no boot media. Record the exact RBF/hash, ROM hash, and first screen reached. Use the June RBF as a historical comparison and build `MacLCii.qpf` in Quartus for the current source baseline. Record timing, missing-disk prompt or failure, then a System 7.1 boot on a read-only or disposable SCSI image and a guest Restart. Compare with MAME `maclc2` at the first divergence if it stalls.
2. Compare the first LC II ROM or hardware divergence if boot fails. Prioritize FC7 probes, SDRAM PMMU read-valid and VIA/interrupt timing. Keep the narrow SCSI slot-ACK fix and its directed shared-buffer test independent of the CPU change.

## Shared Macintosh OSD

- Objective: align the LC II menu and reset behavior with the active Macintosh family.
- Baseline: clean `sweep-lcii` at `4dfeeed`. The hardware boot baseline remains unverified.
- Changes: `MacLC.sv` puts both floppy loaders before the SCSI disks (IDs 6 and 5), keeps Memory on the front page, and groups PRAM, clear, and NMI in Advanced. Loader indices, extensions, status bits, and option defaults are preserved. Aspect ratio and scale apply live. `readme.md` documents the PRAM and floppy labels.
- PRAM: an in-session selection sets Changes pending until reset. Startup mounts still load automatically. While a selection is pending, saves are suppressed, replacement uses the latest selection, and eject cancels it. An invalidated SD read drains its ACK without copying stale data. The CPU boot copy waits until the final PRAM byte has landed. Explicit clear cancels the queued read and zeros the selected image before reset. The startup ready backstop is still 60 seconds. Applied reads time out after three seconds and leave saving disabled until a successful load or explicit clear.
- Verification: Icarus 12.0 elaborated `emu` with unrelated modules omitted. The local test in `scratch/osd-check/tb_lcii_osd.sv` passed startup mount and no-image cases, live scaler settings, deferred memory, selection/replacement/eject, stale save/read suppression, reset, final-byte ordering, apply timeout, and clear. ModelSim could not start due to Windows DLL relocation. No full Quartus build, hardware test, or on-device MGL run was performed.
- Next step: after the existing boot baseline check, load the core with an auto-mounted disposable NVR image. Switch to a second image, check Changes pending and that the file stays intact until reset, then verify the saved settings after Apply and reset. Check eject and clear with disposable copies.

## SCSI disk IDs

- Objective: move the LC II disks from guest IDs 6/5 to 0/1. Source baseline: clean `sweep-lcii` at `2c9cb09`. Hardware boot remains unverified.
- `MacLC.sv` labels and `rtl/ncr5380.sv` target parameters now use IDs 0/1. HPS image slots, OSD selectors and extensions are preserved. Updated the README and removed stale simulator argument comments.
- Verification: Verilator 5.032 passed the local `scratch/osd-check/tb_lcii_scsi_ids.sv` selection test. Each mounted slot responded at its assigned ID, unmounted slots stayed idle, and IDs 5/6 did not respond. Icarus stopped at elaboration on two existing bare `always` blocks in the controller. No guest boot or disk I/O was exercised.
- Next step: when hardware testing is authorized, boot a disposable SCSI image in slot 0 and verify that a second image in slot 1 is visible at ID 1.

## Fit and ALM recovery

- Objective: fit the existing LC II feature set on Cyclone V. MOOF is primarily for early floppy games that depend on the bitstream. The LC II prototype remains parked at `63e0d25` on `codex/lcii-moof`. The active `sweep-lcii` checkout was clean at `f1ac893` during inspection. Its last RTL change was `e1afd04`.
- Observed reports: the Nov. 27 fit failed at 43,530 / 41,910 ALMs. The Nov. 28 13:10 ET fit failed at 43,019 / 41,910, with 4,350 LABs required and 4,191 available. Exact build-input hashes are unverified. The local timing summary predates both failures.
- Area finding: the later fitter's entity report attributes about 4,410 ALMs to `asc_inst`. The matching map report shows 8,361 registers and zero block-memory bits there. At that baseline, `rtl/asc.sv` stored FIFO A in a 1,024 x 8 register array. Mac LC's `76abb573` moved the corresponding FIFO to M10K with a clocked read and small logic overhead. The later `ebf605e2` byte-lane behavior change is independent of this storage optimization.
- ALSA area recovery: the Nov. 28 fitter attributed 303.7 ALMs to the template's Linux-host PCM bridge. The cross-core sweep enabled `MISTER_DISABLE_ALSA=1` in `MacLCii.qsf`. A Quartus project query confirmed the macro and the existing ASC, Egret and ADB settings. A standalone synthesis probe confirmed Quartus grounds the omitted host input ports. The ASC chime and guest audio still feed `audio_out` through `AUDIO_L/R`. The actual fit savings and audio on MiSTer remain unverified.
- ASC area recovery: starting from clean `0498b46`, `rtl/asc.sv` moves FIFO A to clocked M10K RAM. One-cycle forwarding supplies the first byte if it was written to an empty FIFO immediately before a sample tick. The Icarus comparison against the old RTL in `scratch/asc-check/tb_asc_fifo.sv` matched samples, IRQ, status, and pointers through fill, overflow, clear, wrap, and simultaneous push/pop.
- Matched ASC-only Quartus 17.0 maps in `scratch/asc-check` went from 4,999 combinational ALUTs, 8,358 registers, and no RAM to 158 ALUTs, 175 registers, and an inferred 1,024 x 8 simple dual-port M10K RAM. Full-core fit, timing, and MiSTer audio remain unverified.
- Exact next step: fit the updated `MacLCii.qpf` in Quartus when authorized. Check ALMs, M10Ks, and timing, then test the chime and guest sound on MiSTer. Measure the ALSA-only change separately if a matched comparison is available.
