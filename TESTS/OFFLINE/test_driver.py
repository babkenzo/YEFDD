"""Execute the production SYS routines, with hardware boundaries mocked.

No driver test code is substituted into the production instruction stream.
NASM appends an address table; its preceding bytes must equal YEFDD.SYS.
Unmocked ports/interrupts fail. This cannot prove mechanical/PCMCIA timing.
"""
import argparse
import json
import re
import struct
import subprocess
from pathlib import Path
from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_CODE, UC_HOOK_INTR, UC_HOOK_INSN
from unicorn.x86_const import *

ROOT = Path(__file__).resolve().parents[2]
REGS = [UC_X86_REG_EAX, UC_X86_REG_EBX, UC_X86_REG_ECX, UC_X86_REG_EDX,
        UC_X86_REG_ESI, UC_X86_REG_EDI, UC_X86_REG_EBP,
        UC_X86_REG_DS, UC_X86_REG_ES, UC_X86_REG_FS, UC_X86_REG_GS,
        UC_X86_REG_SS, UC_X86_REG_SP, UC_X86_REG_EFLAGS]
MARKER = b"YEFDD6-SYMBOLS\0"


def build(nasm, root=ROOT):
    src, out = root / "SRC", root / "TESTS/OFFLINE"
    out.mkdir(exist_ok=True, parents=True)
    symbols = []
    for p in sorted(src.glob("*.INC")):
        for name in re.findall(r"^([a-zA-Z_]\w*)(?::|[ \t]+(?:db|dw|dd|times)\b)", p.read_text(), re.M):
            if name not in symbols:
                symbols.append(name)
    symbols.append("resident_all_end")
    # Only includes used by this driver, not archival duplicate modules.
    used = set()
    def visit(p):
        text = p.read_text()
        used.update(re.findall(r"^([a-zA-Z_]\w*)(?::|[ \t]+(?:db|dw|dd|times)\b)", text, re.M))
        for include in re.findall(r'^%include "([^\"]+)"', text, re.M):
            visit(src / include)
    visit(src / "YEFDD.ASM")
    symbols = [x for x in symbols if x in used]
    asm = '%include "YEFDD.ASM"\ndb "YEFDD6-SYMBOLS",0\n'
    for s in symbols:
        asm += f'db {len(s)},"{s}"\ndw {s}\n'
    asm += 'db 0\n'
    (out / "SYMBOLS.ASM").write_text(asm)
    subprocess.run([str(nasm), "-f", "bin", "YEFDD.ASM", "-o", "YEFDD.SYS"], cwd=src, check=True)
    subprocess.run([str(nasm), "-f", "bin", str(out / "SYMBOLS.ASM"), "-o", str(out / "SYMBOLS.BIN")], cwd=src, check=True)
    data = (out / "SYMBOLS.BIN").read_bytes()
    off = data.index(MARKER)
    assert data[:off] == (src / "YEFDD.SYS").read_bytes(), "Test/production bytes differ"
    pos, addresses = off + len(MARKER), {}
    while data[pos]:
        n = data[pos]
        name = data[pos + 1:pos + 1 + n].decode()
        addresses[name] = struct.unpack_from("<H", data, pos + 1 + n)[0]
        pos += n + 3
    return data[:off], addresses


class Driver:
    SEG, BASE, STACK, PACKET, PARAM, BUFFER = 0x2000, 0x20000, 0x6000, 0x10100, 0x12000, 0x70000

    def __init__(self, image, symbols):
        self.u = Uc(UC_ARCH_X86, UC_MODE_16)
        self.u.mem_map(0, 0x200000)
        self.u.mem_write(self.BASE, image)
        self.symbols, self.image = symbols, image
        self.output, self.ports, self.handles = [], [], []
        self.hooks = {}
        self.changed, self.physical_calls = False, []
        self.stopped = False
        self.u.mem_write(0x90000, b"\xf4")
        self.u.mem_write(self.BASE + 0xf000, b"\xf4")
        for r in [UC_X86_REG_CS, UC_X86_REG_DS, UC_X86_REG_ES]:
            self.u.reg_write(r, self.SEG)
        self.u.reg_write(UC_X86_REG_SS, self.STACK)
        self.u.reg_write(UC_X86_REG_SP, 0xff00)
        self.u.reg_write(UC_X86_REG_EFLAGS, 0x202)
        self.u.hook_add(UC_HOOK_CODE, self.stop, None, 0x90000, 0x90000)
        self.u.hook_add(UC_HOOK_CODE, self.stop, None, self.BASE + 0xf000, self.BASE + 0xf000)
        self.intr_hook = self.u.hook_add(UC_HOOK_INTR, self.interrupt)
        self.u.hook_add(UC_HOOK_INSN, self.port_in, None, 1, 0, UC_X86_INS_IN)
        self.u.hook_add(UC_HOOK_INSN, self.port_out, None, 1, 0, UC_X86_INS_OUT)
        self.put("card_configured", 1)
        self.put("hw_present", 1)
        self.put("timer_installed", 1)
        self.put("timer_old_vector", 0x90000000, 4)
        self.put("bpb_valid", 1)
        self.put("hw_delay_iterations", 1, 2)
        self.put("fdc_cylinder", 0)

    def addr(self, name):
        return self.BASE + self.symbols[name]

    def get(self, name, size=1):
        return int.from_bytes(self.u.mem_read(self.addr(name), size), "little")

    def put(self, name, value, size=1):
        self.u.mem_write(self.addr(name), int(value).to_bytes(size, "little"))

    def stop(self, cpu, address, size, _):
        self.stopped = True
        cpu.emu_stop()

    def interrupt(self, cpu, number, _):
        if number == 0x10 and cpu.reg_read(UC_X86_REG_AH) == 0x0e:
            self.output.append(chr(cpu.reg_read(UC_X86_REG_AL)))
            return
        raise AssertionError(f"Unexpected interrupt {number:x}")

    def port_in(self, cpu, port, size, _):
        if port == 0x327:
            return 0x80 if self.changed else 0
        if port == 0x80:
            return 0
        raise AssertionError(f"Unexpected IN {port:x}")

    def port_out(self, cpu, port, size, value, _):
        if port not in [0x322, 0xed]:
            raise AssertionError(f"Unexpected OUT {port:x}={value:x}")
        self.ports.append((port, value))

    def carry(self, value):
        f = self.u.reg_read(UC_X86_REG_EFLAGS)
        self.u.reg_write(UC_X86_REG_EFLAGS, (f & ~1) | int(value))

    def ret(self, error=None):
        if error is not None:
            self.u.reg_write(UC_X86_REG_AL, error)
        self.carry(error is not None)
        sp = self.u.reg_read(UC_X86_REG_SP)
        ss = self.u.reg_read(UC_X86_REG_SS)
        ip = struct.unpack("<H", self.u.mem_read(ss * 16 + sp, 2))[0]
        self.u.reg_write(UC_X86_REG_SP, (sp + 2) & 0xffff)
        self.u.reg_write(UC_X86_REG_IP, ip)

    def mock(self, name, fn):
        def cb(cpu, address, size, _):
            fn()
        self.hooks[name] = self.u.hook_add(UC_HOOK_CODE, cb, None, self.addr(name), self.addr(name))

    def invoke(self, name, far=False):
        sp = self.u.reg_read(UC_X86_REG_SP)
        ss = self.u.reg_read(UC_X86_REG_SS)
        frame = struct.pack("<HH", 0, 0x9000) if far else struct.pack("<H", 0xf000)
        sp = (sp - len(frame)) & 0xffff
        self.u.mem_write(ss * 16 + sp, frame)
        self.u.reg_write(UC_X86_REG_SP, sp)
        self.u.reg_write(UC_X86_REG_CS, self.SEG)
        self.u.reg_write(UC_X86_REG_IP, self.symbols[name])
        self.stopped = False
        self.u.emu_start(self.addr(name), 0x200000, count=2000000)
        assert self.stopped, f"Instruction bound: {name}"

    def snapshot(self):
        return [self.u.reg_read(r) for r in REGS]

    def request(self, command, length=30, payload=None, preserve=True):
        packet = bytearray([0xa5] * max(64, length))
        packet[:5] = bytes([length, 0, command, 0, 0])
        if payload:
            for off, data in payload.items():
                packet[off:off + len(data)] = data
        self.u.mem_write(self.PACKET, bytes(packet))
        for r, v in zip(REGS[:7], [0x12345678, 0x23450100, 0x34567890, 0x456789ab, 0x56789abc, 0x6789abcd, 0x789abcde]):
            self.u.reg_write(r, v)
        self.u.reg_write(UC_X86_REG_DS, 0x4321)
        self.u.reg_write(UC_X86_REG_ES, self.PACKET >> 4)
        self.u.reg_write(UC_X86_REG_BX, self.PACKET & 15)
        self.u.reg_write(UC_X86_REG_FS, 0x3456)
        self.u.reg_write(UC_X86_REG_GS, 0x4567)
        self.u.reg_write(UC_X86_REG_EFLAGS, 0x647)  # IF, DF, arithmetic FLAGS
        before = self.snapshot()
        self.invoke("strategy", True)
        assert self.snapshot() == before, "Strategy clobbered registers"
        self.invoke("interrupt_entry", True)
        if preserve:
            assert self.snapshot() == before, f"Command {command:x} clobbered registers/FLAGS: {self.snapshot()} vs {before}"
        return bytes(self.u.mem_read(self.PACKET, len(packet)))

    def ioctl(self, function, params, query=False, **kwargs):
        self.u.mem_write(self.PARAM, bytes(params))
        payload = {13: bytes([8, function]), 19: struct.pack("<HH", self.PARAM & 15, self.PARAM >> 4)}
        result = self.request(0x19 if query else 0x13, payload=payload, **kwargs)
        return result, bytes(self.u.mem_read(self.PARAM, len(params)))

    def mock_block_io(self):
        def media():
            boot = bytearray(512)
            boot[11:36] = bytes(self.u.mem_read(self.addr("io_default_bpb"), 25))
            boot[38] = 0x29
            boot[39:43] = struct.pack("<I", 0x12345678)
            boot[43:62] = b"TESTDISK   FAT12   "
            self.u.mem_write(self.addr("sector_buffer"), bytes(boot))
            self.changed = False
            # Exercise the documented all-registers-clobbered hardware ABI.
            for r in REGS[:7]:
                self.u.reg_write(r, 0xdeadbeef)
            self.u.reg_write(UC_X86_REG_ES, 0xdead)
            self.ret()
        self.mock("hw_media", media)
        self.mock("fdc_clear_change", lambda: self.ret())
        def transfer():
            lba = self.u.reg_read(UC_X86_REG_AX)
            seg = self.u.reg_read(UC_X86_REG_ES)
            off = self.u.reg_read(UC_X86_REG_DI)
            self.physical_calls.append(lba)
            self.u.mem_write(seg * 16 + off, bytes([lba & 255]) * 512)
            self.put("hw_read_chunk_count", 1, 2)
            self.ret()
        self.mock("hw_read_chunk", transfer)


def status(packet):
    return struct.unpack_from("<H", packet, 3)[0]


def tests(image, symbols):
    results = []
    def case(name, fn):
        fn()
        results.append(name)
        print("PASS:", name)

    def motor_polling():
        d = Driver(image, symbols)
        d.put("motor_running", 1)
        d.put("timer_idle", 54, 2)
        for _ in range(54):
            assert status(d.request(1, payload={13:b"\xf0"})) == 0x100
            d.u.reg_write(UC_X86_REG_DS, d.SEG)
            d.invoke("motor_timer")
            # The old handler is a stopped mock chain, so discard our frame.
            d.u.reg_write(UC_X86_REG_SP, 0xff00)
        assert d.get("motor_running") == 0, "Polling kept the motor on"
        assert d.ports == [(0x322, 0x0c)]
    case("motor expires despite repeated MEDIA CHECK polling", motor_polling)

    def reg_preservation():
        d = Driver(image, symbols)
        d.mock_block_io()
        assert status(d.request(2)) == 0x100
    case("BUILD BPB preserves full 386 registers and caller FLAGS", reg_preservation)

    def basic_commands():
        d = Driver(image, symbols)
        for cmd in [0x0d, 0x0e, 0x0f, 0x17, 0x18, 0x0b]:
            p = d.request(cmd, length=13)
            assert status(p) == 0x100, (cmd, status(p))
        assert d.get("open_count", 2) == 0
        p, data = d.ioctl(0x60, bytearray(64))
        assert status(p) == 0x100 and data[1] == 7
        p, data = d.ioctl(0x67, bytearray(2))
        assert status(p) == 0x100 and data[1] == 1
    case("Volkov-style drive-map/open/close/removable/parameter queries", basic_commands)

    def short_packets():
        for cmd, n in [(0,22),(1,14),(2,21),(4,21),(8,21),(9,21),(0x13,14),(0x19,14)]:
            d = Driver(image, symbols)
            p = d.request(cmd, length=n)
            assert status(p) == 0x8105, (cmd, status(p))
            assert p[n:] == bytes([0xa5]) * (len(p)-n), "Wrote past short packet"
    case("short DOS request packets rejected without tail writes", short_packets)

    def changed_media():
        d = Driver(image, symbols)
        d.mock_block_io()
        d.changed = True
        p = d.request(1, payload={13:b"\xf0"})
        assert status(p) == 0x100 and p[14] == 255
        assert d.get("bpb_valid") == 0
        args = {14:struct.pack("<HH",0,d.BUFFER>>4),18:struct.pack("<HH",1,10)}
        p = d.request(8,payload=args)
        assert status(p) == 0x810f and d.physical_calls == []
        p = d.request(2)
        assert status(p) == 0x100 and d.get("media_changed") == 0
        p = d.request(4,payload=args)
        assert status(p) == 0x100 and d.physical_calls == [10]
    case("disk change blocks stale writes; BUILD BPB restores reads", changed_media)

    def mid_request_swap():
        d = Driver(image, symbols)
        d.mock_block_io()
        old = d.hooks.pop("hw_read_chunk")
        d.u.hook_del(old)
        def read():
            d.physical_calls.append(d.u.reg_read(UC_X86_REG_AX))
            d.put("hw_read_chunk_count", 1, 2)
            d.changed = True
            d.ret()
        d.mock("hw_read_chunk", read)
        p = d.request(4,payload={14:struct.pack("<HH",0,d.BUFFER>>4),18:struct.pack("<HH",3,10)})
        assert status(p) == 0x810f
        assert struct.unpack_from("<H",p,18)[0] == 1
        assert d.physical_calls == [10]
    case("mid-request disk swap stops with exact completed-sector count", mid_request_swap)

    def nested_request():
        d = Driver(image,symbols)
        d.put("motor_request_active",1)
        d.put("request_ptr",0x12345678,4)
        d.put("caller_ss",0x4567,2)
        d.put("caller_sp",0xabcd,2)
        p = d.request(0x0d,length=13)
        assert status(p) == 0x810c
        assert d.get("request_ptr",4) == 0x12345678
        assert d.get("caller_ss",2) == 0x4567 and d.get("caller_sp",2) == 0xabcd
        assert d.get("motor_request_active") == 1 and d.get("open_count",2) == 0
    case("nested request cannot corrupt active packet or private stack",nested_request)

    def lease_renewal():
        d = Driver(image,symbols)
        d.put("motor_running",1)
        d.put("timer_idle",2,2)
        d.put("motor_activity",1)
        d.invoke("hw_shutdown_motor")
        assert d.get("timer_idle",2) == 54
        d.put("motor_activity",0)
        d.put("timer_idle",17,2)
        d.invoke("hw_shutdown_motor")
        assert d.get("timer_idle",2) == 17
        d.put("motor_policy",0)
        d.invoke("hw_shutdown_motor")
        assert d.get("motor_running") == 0 and d.get("timer_idle",2) == 0
    case("physical I/O renews motor lease; metadata does not; SAFE off works",lease_renewal)

    from fdc_model import FdcDriver
    def rw_args(d,count,lba):
        return {14:struct.pack("<HH",0,d.BUFFER>>4),18:struct.pack("<HH",count,lba)}

    def real_read():
        d = FdcDriver(image,symbols)
        p = d.request(4,payload=rw_args(d,3,17))
        assert status(p) == 0x100
        assert bytes(d.u.mem_read(d.BUFFER,1536)) == d.disk[17*512:20*512]
        assert d.transfers == [(0x66,17,1),(0x66,18,1),(0x66,19,1)]
        assert d.get("motor_running") == 1 and d.get("timer_idle",2) == 54
    case("production read/FIFO/seek path crosses head boundary correctly",real_read)

    def timeout_recovery():
        d = FdcDriver(image,symbols)
        d.read_failures = 3
        p = d.request(4,payload=rw_args(d,1,10))
        assert status(p) == 0x8102,(status(p),d.commands)
        assert d.get("motor_running") == 0 and d.get("fdc_needs_reset") == 1
        resets = d.resets
        p = d.request(4,payload=rw_args(d,1,10))
        assert status(p) == 0x100
        assert d.resets == resets+1 and d.get("fdc_needs_reset") == 0
        assert bytes(d.u.mem_read(d.BUFFER,512)) == d.disk[10*512:11*512]
    case("last-retry timeout stops motor; next request resets and succeeds",timeout_recovery)

    def no_disk_reinsert():
        d = FdcDriver(image,symbols)
        d.disk_present = False
        p = d.request(1,payload={13:b"\xf0"})
        assert p[14] == 255 and status(p) == 0x8102
        p = d.request(2)
        assert status(p) == 0x8102 and d.get("bpb_valid") == 0
        assert d.get("motor_running") == 0
        d.disk_present,d.changed = True,True
        p = d.request(1,payload={13:b"\xf0"})
        assert p[14] == 255
        p = d.request(2)
        assert status(p) == 0x100 and d.get("bpb_valid") == 1
        p = d.request(4,payload=rw_args(d,1,20))
        assert status(p) == 0x100
    case("empty-drive error followed by insertion and BPB rebuild recovers",no_disk_reinsert)

    def idle_swap():
        for cirrus in [0,1]:
            d = FdcDriver(image,symbols)
            d.put("exca_controller_profile",cirrus)
            if not cirrus:
                d.u.mem_write(d.addr("exca_config")+3,b"\x02")
            assert status(d.request(2)) == 0x100
            assert status(d.request(4,payload=rw_args(d,1,19))) == 0x100
            d.u.reg_write(UC_X86_REG_DS,d.SEG)
            d.invoke("hw_motor_off_now")
            d.disk_present = False
            n = len(d.transfers)
            p = d.request(1,length=15,payload={13:b"\xf0"})
            assert status(p) == 0x8102
            assert p[14] == 0xff and d.dor == 0x0c and d.get("cache_valid") == 0
            assert status(d.request(2,length=22)) == 0x8102
            assert not d.get("motor_running") and d.get("timer_idle",2)==0
            assert len(d.transfers) == n and not d.get("profile_quarantined")
            d.disk_present,d.changed = True,True
            d.disk[19*512:20*512] = b"\x41"*512
            assert status(d.request(2,length=22)) == 0x100
            assert (d.get("max_read_batch"),d.get("write_batch_limit"),d.get("cache_policy")) == (18,8,cirrus)
            assert status(d.request(4,payload=rw_args(d,1,19))) == 0x100
            assert bytes(d.u.mem_read(d.BUFFER,512)) == b"\x41"*512
            assert d.get("stats_transfer_failures",4) == 0
    case("motor-gated DIR detects empty media, discards cache and resumes FAST on both profiles",idle_swap)

    def short_swap():
        for cmd in [4,8,9]:
            d = FdcDriver(image,symbols)
            d.changed = True
            p = d.request(cmd,length=22,payload=rw_args(d,1,19))
            assert status(p)==0x8102 and p[18:20]==bytes(2) and p[22:]==b"\xa5"*(len(p)-22)
            assert d.get("media_changed") and not d.get("bpb_valid") and not d.transfers
            assert d.dor == 0x0c and not d.get("profile_quarantined")
            p,_ = d.ioctl(0x66,bytearray(25),length=23)
            assert status(p)==0x8102 and not d.transfers
    case("DOS 7 short packets and media-ID queries never return a missing volume pointer",short_swap)

    def failed_transfer_swap():
        d = FdcDriver(image,symbols)
        d.put("exca_controller_profile",1)
        d.read_failures = 1
        execute = d.execute
        def remove(c):
            execute(c)
            if c[0] == 0x66:
                d.changed = True
        d.execute = remove
        p = d.request(4,length=22,payload=rw_args(d,1,19))
        assert status(p)==0x8102 and d.get("media_changed")
        assert not d.get("profile_quarantined") and not d.resets
        d.execute = execute
        assert status(d.request(2))==0x100 and d.get("max_read_batch")==18
    case("disk removal during transfer bypasses retries and avoids false quarantine",failed_transfer_swap)

    def hard_fault():
        d = FdcDriver(image,symbols)
        d.put("exca_controller_profile",1)
        d.read_failures = 3
        assert status(d.request(4,payload=rw_args(d,1,19)))==0x8102
        assert status(d.request(2))==0x100
        assert d.get("profile_quarantined")==1 and d.get("max_read_batch")==1
    case("real controller timeout remains quarantined across BPB rebuild",hard_fault)

    def write_verify():
        d = FdcDriver(image,symbols)
        payload = bytes((i*13+7)&255 for i in range(3*512))
        d.u.mem_write(d.BUFFER,payload)
        p = d.request(9,payload=rw_args(d,3,17))
        assert status(p) == 0x100
        assert d.disk[17*512:20*512] == payload
        assert [x[0] for x in d.transfers] == [0x45,0x66]*3
    case("WRITE VERIFY issues single writes and compares physical readback",write_verify)

    def verify_swap():
        d = FdcDriver(image,symbols)
        d.u.mem_write(d.BUFFER,b"\x69"*1536)
        def change_after_verify(op,lba,count):
            if op == 0x66:
                d.changed = True
        d.after_transfer = change_after_verify
        p = d.request(9,payload=rw_args(d,3,17))
        assert status(p) == 0x810f
        assert struct.unpack_from("<H",p,18)[0] == 1
        assert [x[0] for x in d.transfers] == [0x45,0x66]
    case("disk swap between WRITE VERIFY sectors prevents the next write",verify_swap)

    def reset_guard():
        d = FdcDriver(image,symbols)
        d.changed = True
        d.put("fdc_needs_reset",1)
        d.u.reg_write(UC_X86_REG_DS,d.SEG)
        d.u.reg_write(UC_X86_REG_AX,17)
        d.u.reg_write(UC_X86_REG_DL,1)
        d.u.reg_write(UC_X86_REG_ES,d.BUFFER>>4)
        d.u.reg_write(UC_X86_REG_DI,0)
        d.invoke("hw_rw")
        assert d.u.reg_read(UC_X86_REG_EFLAGS)&1
        assert d.u.reg_read(UC_X86_REG_AL) == 0x0f
        assert d.resets == 0 and d.commands == []
    case("pending reset cannot erase a disk-change indication before writing",reset_guard)

    def format_swap_guard():
        d = FdcDriver(image,symbols)
        d.put("format_override",1)
        params = bytearray(5)
        p,_ = d.ioctl(0x42,params)
        assert status(p) == 0x100,(status(p),d.commands)
        assert d.disk[:18*512] == b"\xf6"*(18*512)
        d.changed = True
        params[1:3] = struct.pack("<H",1)
        p,_ = d.ioctl(0x42,params)
        assert status(p) == 0x8102  # IOCTL cannot supply a volume pointer
        assert d.get("media_changed") and not d.get("bpb_valid")
        assert sum(x[0] == 0x4d for x in d.transfers) == 1
        assert d.get("format_override") == 0
    case("FORMAT verifies its first track and refuses a mid-session disk swap",format_swap_guard)

    def raw_changed_read():
        d = FdcDriver(image,symbols)
        d.changed = True
        params = bytearray(13)
        params[7:9] = struct.pack("<H",1)
        params[9:13] = struct.pack("<HH",0,d.BUFFER>>4)
        p,_ = d.ioctl(0x61,params)
        assert status(p) == 0x100
        assert d.get("bpb_valid") == 0 and d.get("media_changed") == 1
        assert bytes(d.u.mem_read(d.BUFFER,512)) == d.disk[:512]
        p = d.request(8,payload=rw_args(d,1,20))
        assert status(p) == 0x810f
    case("raw read of a new disk preserves DOS stale-write protection",raw_changed_read)

    def access_flag():
        d = FdcDriver(image,symbols)
        p,_ = d.ioctl(0x47,bytearray([0,0]))
        assert status(p) == 0x100
        params = bytearray(13)
        params[7:9] = struct.pack("<H",1)
        params[9:13] = struct.pack("<HH",0,d.BUFFER>>4)
        for fn in [0x41,0x61,0x62,0x66]:
            p,_ = d.ioctl(fn,params if fn in [0x41,0x61] else bytearray(25))
            assert status(p) == 0x8102,(fn,status(p))
        assert d.transfers == []
        p,_ = d.ioctl(0x47,bytearray([0,1]))
        assert status(p) == 0x100
        assert status(d.request(4,payload=rw_args(d,1,20))) == 0x100
    case("DOS access flag gates both filesystem and raw IOCTL I/O",access_flag)

    def fast_batch():
        d = FdcDriver(image,symbols)
        d.u.mem_write(d.addr("exca_config")+3,b"\x02")
        d.u.reg_write(UC_X86_REG_DS,d.SEG)
        d.invoke("profile_apply_valid_media")
        assert d.get("max_read_batch") == 18 and d.get("write_batch_limit") == 8
        p = d.request(4,payload=rw_args(d,20,17))
        assert status(p) == 0x100
        assert bytes(d.u.mem_read(d.BUFFER,20*512)) == d.disk[17*512:37*512]
        assert d.transfers == [(0x66,17,1),(0x66,18,18),(0x66,36,1)]
        d.transfers.clear()
        data = bytes((i*19+13)&255 for i in range(20*512))
        d.u.mem_write(d.BUFFER,data)
        p = d.request(8,payload=rw_args(d,20,17))
        assert status(p) == 0x100
        assert d.disk[17*512:37*512] == data
        assert [x[2] for x in d.transfers] == [1,8,8,2,1]
    case("360/760 FAST read and write batching survives stability checks",fast_batch)

    def cache_disk_swap():
        d = FdcDriver(image,symbols)
        d.put("exca_controller_profile",1)
        d.u.reg_write(UC_X86_REG_DS,d.SEG)
        d.invoke("profile_apply_valid_media")
        assert d.get("cache_policy") == 1
        p = d.request(4,payload=rw_args(d,1,20))
        assert status(p) == 0x100 and d.transfers == [(0x66,18,18)]
        d.put("timer_idle",11,2)
        p = d.request(4,payload=rw_args(d,1,21))
        assert status(p) == 0x100 and len(d.transfers) == 1
        assert d.get("timer_idle",2) == 11
        d.changed = True
        p = d.request(4,payload=rw_args(d,1,22))
        assert status(p) == 0x810f and len(d.transfers) == 1
        assert d.get("cache_valid") == 0
    case("560 cache hit does not prolong motor or hide a disk swap",cache_disk_swap)

    def dd_media():
        d = FdcDriver(image,symbols,spt=9)
        d.changed = True
        assert status(d.request(2)) == 0x100
        assert d.get("sectors_per_track",2) == 9 and d.get("total_sectors",2) == 1440
        assert d.get("fdc_rate") == 2
        assert d.get("profile_quarantined") == 0
        p = d.request(4,payload=rw_args(d,3,8))
        assert status(p) == 0x100
        assert bytes(d.u.mem_read(d.BUFFER,1536)) == d.disk[8*512:11*512]
    case("720KB media is reprobed at 250kbps and uses correct geometry",dd_media)

    def state_tool(d):
        d.u.hook_del(d.intr_hook)
        d.u.mem_write(0x18022,struct.pack("<HH",0,d.SEG)+b"\x00\x80")
        text,code = [],[]
        def dos(cpu,num,_):
            assert num == 0x21
            ah = cpu.reg_read(UC_X86_REG_AH)
            if ah == 0x52:
                cpu.reg_write(UC_X86_REG_ES,0x1000)
                cpu.reg_write(UC_X86_REG_BX,0x8000)
            elif ah == 9:
                addr = cpu.reg_read(UC_X86_REG_DS)*16+cpu.reg_read(UC_X86_REG_DX)
                text.append(bytes(cpu.mem_read(addr,4096)).split(b"$",1)[0].decode("cp437"))
            elif ah == 2:
                text.append(chr(cpu.reg_read(UC_X86_REG_DL)))
            elif ah == 0x4c:
                code.append(cpu.reg_read(UC_X86_REG_AL))
                cpu.emu_stop()
            else:
                raise AssertionError(f"YFSTATE unexpected DOS function {ah:x}")
        d.intr_hook = d.u.hook_add(UC_HOOK_INTR,dos)
        d.u.mem_write(0x80100,(ROOT/"YFSTATE.COM").read_bytes())
        for r in [UC_X86_REG_CS,UC_X86_REG_DS,UC_X86_REG_ES]:
            d.u.reg_write(r,0x8000)
        d.u.reg_write(UC_X86_REG_SS,0x5000)
        d.u.reg_write(UC_X86_REG_SP,0xff00)
        d.u.reg_write(UC_X86_REG_IP,0x100)
        d.u.reg_write(UC_X86_REG_EFLAGS,0x202)
        d.u.emu_start(0x80100,0x200000,count=1000000)
        assert code, "YFSTATE did not terminate"
        return code[0],"".join(text)

    def trace_wrap():
        d = Driver(image,symbols)
        for i in range(40):
            assert status(d.request(0x0d if i%2 == 0 else 0x0e,length=13)) == 0x100
        assert d.get("stability_count") == 32 and d.get("stability_next") == 8
        code,out = state_tool(d)
        assert code == 0,out
        lines = [x for x in out.splitlines() if re.match(r"^[0-9A-F]{4} ",x)]
        assert len(lines) == 32 and lines[0].startswith("0009 ") and lines[-1].startswith("0028 "),out
        assert "Open count=0000" in out
        assert d.ports == []
    case("YFSTATE reads the bounded 32-request history in chronological order",trace_wrap)

    def malformed_descriptor():
        d = Driver(image,symbols)
        d.u.mem_write(d.addr("stability_descriptor")+12,b"\xff\xff")
        code,out = state_tool(d)
        assert code == 1 and "invalid diagnostic descriptor" in out
        assert d.ports == []
    case("YFSTATE refuses invalid pointers without touching hardware",malformed_descriptor)
    return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--nasm", type=Path, required=True)
    parser.add_argument("--root", type=Path, default=ROOT)
    args = parser.parse_args()
    image, symbols = build(args.nasm, args.root)
    passed = tests(image, symbols)
    (ROOT / "TESTS/OFFLINE/results.json").write_text(json.dumps({"passed":passed,"count":len(passed)},indent=2)+"\n")
    print(f"{len(passed)} production-SYS stability checks passed")
