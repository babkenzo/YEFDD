# YE Data FlashBuster PCMCIA floppy drive DOS enabler

**Tested only on IBM ThinkPad 360CE, 560 and 760LD.** Other laptops are unverified.

YEFDD lets DOS use a YE Data FlashBuster PCMCIA floppy drive without Card Services or Socket Services. It installs a resident block driver and prints the assigned drive letter. The source supports DOS 6.22 and 7.10 loader layouts.

**Sony FA-P1 / Toshiba Libretto FDD** are included for people searching by drive name. Compatibility with those variants is unconfirmed. Toshiba Libretto laptops were outside the test scope.

## YEFDD 6 RC3

[Download the DOS release](./YEFDD-6-RC3-DOS.zip) with YEFDD.COM, YFSTATE.COM, SPDCFG.COM and SHA-256 checksums.

This release candidate improves disk-change detection after the motor stops. With the drive empty, DOS can report Not Ready. When a disk is inserted, DOS refreshes the disk information before fast transfers resume.

The three models above describe testing across the project. RC3 itself was tested physically on one machine using the Cirrus profile under DOS 7.10. The 360/760 FAST profile and 720 KB geometry were checked offline. The project recorded 453 passing offline checks.

## Run under DOS

Copy YEFDD.COM to the hard disk. Start DOS without another floppy enabler loaded, insert the PCMCIA card and run the command for your model.

| IBM ThinkPad | Command |
| --- | --- |
| 360CE | `YEFDD /FAST` |
| 560 | `YEFDD` |
| 760LD | `YEFDD /FAST` |

Use the drive letter printed by YEFDD. Close files and wait for disk activity to finish before swapping diskettes. Leave the card inserted until shutdown. Reboot to unload the driver. Start with a spare diskette.

YFSTATE.COM displays driver state and recent requests. SPDCFG.COM is the matching speed configuration utility.

## Build from source

With NASM 2.16.03 on PATH, run `powershell -File BUILD.ps1` from the repository root. The build embeds the generated YEFDD.SYS in YEFDD.COM. The SYS file is not required separately.

For offline tests, install Python and run `python -m pip install -r TESTS/OFFLINE/requirements.txt`, then `powershell -File TEST-OFFLINE.ps1`. These tests simulate hardware.
