"""Run RAM-only DOS COM regressions under Unicorn; never access real I/O.

This is a CPU/ABI harness, not a DOS kernel or a floppy timing emulator.
Install requirements.txt, then run: python run_com.py path/to/TEST.COM ...
"""
import sys
import struct
from pathlib import Path

try:
    from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INTR, UC_HOOK_INSN
    from unicorn.x86_const import *
except ImportError:
    raise SystemExit("Install TESTS/OFFLINE/requirements.txt in your Python environment")


def run_com(path):
    path = Path(path)
    u = Uc(UC_ARCH_X86, UC_MODE_16)
    u.mem_map(0, 0x200000)
    seg = 0x2000
    u.mem_write(seg * 16 + 0x100, path.read_bytes())
    u.mem_write(seg * 16, b"\xcd\x20")
    # Match the DOS-owned 64K COM allocation used by loader preflight.
    u.mem_write(seg * 16 - 16, b"Z" + struct.pack("<HH",seg,0x1000) + bytes(11))
    for r in [UC_X86_REG_CS, UC_X86_REG_DS, UC_X86_REG_ES, UC_X86_REG_SS]:
        u.reg_write(r, seg)
    u.reg_write(UC_X86_REG_SP, 0xfffe)
    u.reg_write(UC_X86_REG_IP, 0x100)
    u.reg_write(UC_X86_REG_EFLAGS, 0x202)
    output, result = [], []

    def interrupt(cpu, number, _):
        ax = cpu.reg_read(UC_X86_REG_AX)
        if number == 0x10 and ax >> 8 == 0x0e:
            output.append(chr(ax & 255))
        elif number == 0x20:
            result.append(0)
            cpu.emu_stop()
        elif number == 0x21:
            ah = ax >> 8
            if ah == 9:
                p = cpu.reg_read(UC_X86_REG_DS) * 16 + cpu.reg_read(UC_X86_REG_DX)
                data = bytes(cpu.mem_read(p, 65536))
                end = data.find(b"$")
                if end < 0:
                    raise AssertionError("Unterminated DOS output")
                output.append(data[:end].decode("cp437"))
            elif ah == 2:
                output.append(chr(cpu.reg_read(UC_X86_REG_DL)))
            elif ah == 0x4c:
                result.append(ax & 255)
                cpu.emu_stop()
            elif ah == 0x62:
                cpu.reg_write(UC_X86_REG_BX, seg)
            else:
                raise AssertionError(f"Unexpected DOS call AX={ax:04x}")
        else:
            raise AssertionError(f"Unexpected INT {number:02x}, AX={ax:04x}")

    def no_input(*args):
        raise AssertionError("RAM test attempted an unmocked IN")

    def no_output(*args):
        raise AssertionError("RAM test attempted an unmocked OUT")

    u.hook_add(UC_HOOK_INTR, interrupt)
    u.hook_add(UC_HOOK_INSN, no_input, None, 1, 0, UC_X86_INS_IN)
    u.hook_add(UC_HOOK_INSN, no_output, None, 1, 0, UC_X86_INS_OUT)
    u.emu_start(seg * 16 + 0x100, 0x200000, count=8000000)
    if not result:
        raise AssertionError(f"{path.name}: instruction limit without DOS exit")
    text = "".join(output)
    print(f"{path.name}: exit={result[0]}\n{text.rstrip()}")
    if result[0]:
        raise AssertionError(f"{path.name} failed")
    return text


if __name__ == "__main__":
    for arg in sys.argv[1:]:
        run_com(arg)
