# Macintosh LC II for MiSTer

The LC II core uses Daniel Baum's SE/30 core as its starting point. It pairs
the 68030-compatible TG68K core with LC-family hardware from the Mac LC core,
including the V8 gate array, Ariel video DAC, and Egret system controller.
The LC II is the first build target. The goal is to build both the LC and
LC II from this repository with separate Quartus projects and carry forward
the Apple IIe Card from the Mac LC project.

## Bring-up status

The stock LC II ROM passes the startup chime in the system testbench.
Boot to the desktop and operation on MiSTer are still unverified for this
port.

## Configuration

- **ROM:** Place a stock 512 KiB Macintosh LC II ROM in the `MacLCII`
  directory as `boot0.rom`. The ROM's header checksum is `$35C28F5F`.
- **RAM:** The OSD offers 4, 6, and 10 MB. The LC II has 4 MB on the board.
  The ROM maps 2 MB of that onboard RAM when an 8 MB SIMM pair is installed.
  Select **Apply and reset** to apply memory changes.
- **Video:** The OSD offers 640×480 VGA and 512×384 12-inch RGB.
- **Storage:** The OSD offers SCSI disks at IDs 0 and 1, a CD-ROM at ID 3,
  and one internal floppy drive. SCSI slots take raw `.hda`, `.img`, or
  `.vhd` images. Use copies of disk images during bring-up.
- **PRAM:** Mount an `.nvr` image under **Advanced** to persist Egret's PRAM
  across core loads. The same menu has **Clear PRAM and reset**.
- **Input:** Keyboard and mouse go through ADB. **Swap Alt/Win keys** makes
  Alt send Option and the Windows key send Command.

## Experimental Apple IIe Card

Run `git submodule update --init --recursive` before opening the project.
The fixed-phase diagnostic leaves the card off. Defining `MACLCII_IIE`
in Quartus enables the PDS register and memory path. The card uses the
spare SDRAM longword port at byte addresses $01600000 through $0163FFFF.
External IIe drives and the LC overlay are disconnected. The system
simulation still models the base machine only.

## Building and testing

Open `MacLCII.qpf` in Intel Quartus 17.0.2 Lite. Quartus places a successful
build's RBF in `output_files/`.

From the repository root in WSL with GHDL and Verilator 5 installed:

```bash
bash sim/system/run.sh +MS=85 +ROM=releases/boot0.rom +TRACE=sim/system/obj/lcii-smoke.tr
```

The bench models memory responses and runs without mounted storage by default.
With the stock ROM and default RAM configuration, this run should capture Egret
releasing the 68030 from reset around 70 simulated milliseconds and the CPU
executing ROM code. It does not exercise the MiSTer PLLs or prove an OS boot.

Pass a raw disk image with `+SCSI` to mount it read-only at SCSI ID 0.
This run checks the bytes of the first requested sector on the SCSI bus
and waits for GOOD status and COMMAND COMPLETE. It exits with failure if
the simulated time limit expires before the read completes.

```bash
timeout 52m bash sim/system/run.sh +MS=11500 +SCSI=/path/to/disk.hda
```

## Credits

- Daniel Baum's SE/30 core provides the current machine skeleton.
- The Mac LC port by [danifunker](https://github.com/danifunker) and
  [alanswx](https://github.com/alanswx) provides LC-specific components.
- The MacPlus MiSTer core by Sorgelig and Plus Too by Steve Chamberlin
  (Big Mess o' Wires) are the lineage of the Mac LC port.
