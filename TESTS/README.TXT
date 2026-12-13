RAM tests are standalone DOS COM programs with disk/controller access mocked.
Build TESTBLK, TESTWRT, TESTHMA, FMTTEST, TESTFIFO and TESTGUARD from this
directory with NASM -I../SRC/ -f bin NAME.ASM -o NAME.COM.
CHUNKCORE.INC is the exact uncached selection/fallback prefix from SRC/CHUNK.INC
plus an API jump adapter. TESTBLK/TESTWRT isolate cache/profile boundaries;
TESTGUARD executes actual combined CACHE/PROFILE functions including guard
quarantine. GUARDHMA.INC runs the unchanged HMA arithmetic with physical HMA
copies redirected to private RAM. Tests never dereference real HMA memory.
PROFILE contains the actual-source COM/SAFE loader and profile tests: build
COMFAKE.ASM, then TESTCOM.ASM and TESTPROF.ASM from that folder.
TOOLS/SRC/TESTCFG.ASM and TESTFAT.ASM test the control utility and FAT parser.
The README/RESULTS distinguish RAM proof from actual disk tests.

Exact loader test build (from TESTS/PROFILE):
  nasm -f bin COMFAKE.ASM -o COMFAKE.SYS
  nasm -f bin TESTCOM.ASM -o TESTCOM.COM
  nasm -f bin TESTPROF.ASM -o TESTPROF.COM
All ten packaged RAM-test sources also compiled successfully during packaging.

Final TESTPROF has 56 cases and includes FDCMODE.INC (generic/Cirrus
SPECIFY bytes, full register and FLAGS preservation under IF0/IF1).
