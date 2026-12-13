"""Deterministic RAM disk and YE-DATA port protocol model for test_driver.

Models FIFO phases, count, payload, reset, seek and change-latch semantics.
Delays are accelerated. No assertion about actual motor/PCMCIA timing is
implied; all host IN/OUT instructions remain inside the Unicorn emulator.
"""
import struct
from collections import deque
from unicorn.x86_const import UC_X86_REG_AX, UC_X86_REG_EFLAGS
from test_driver import Driver


class FdcDriver(Driver):
    LENGTHS = {3:3, 4:2, 7:2, 8:1, 0x0f:3, 0x66:9, 0x45:9, 0x4d:6}

    def __init__(self, image, symbols, spt=18):
        self.command, self.results, self.senses = [], deque(), deque()
        self.buffer, self.cursor, self.count = bytearray(18*512), 0, 512
        self.low_count, self.cylinder, self.dor, self.spt = 0, 0, 0x0c, spt
        self.read_failures, self.stalled = 0, False
        self.write_protected, self.disk_present = False, True
        self.commands, self.transfers, self.resets = [], [], 0
        self.pace_reads, self.after_transfer = 0, None
        self.disk = bytearray(2 * 80 * spt * 512)
        for lba in range(len(self.disk)//512):
            self.disk[lba*512:(lba+1)*512] = bytes([lba & 255])*512
        super().__init__(image, symbols)
        bpb = bytearray(self.u.mem_read(self.addr("io_default_bpb"), 25))
        if spt == 9:
            bpb[2] = 2
            bpb[6:8] = struct.pack("<H",112)
            bpb[8:10] = struct.pack("<H",1440)
            bpb[10] = 0xf9
            bpb[11:13] = struct.pack("<H",3)
            bpb[13:15] = struct.pack("<H",9)
        self.disk[11:36] = bpb
        self.disk[38] = 0x29
        self.disk[39:43] = struct.pack("<I",0x12345678)
        self.disk[43:62] = b"TESTDISK   FAT12   "
        self.disk[510:512] = b"\x55\xaa"
        self.mock("hw_io_delay", self.fast_delay)
        self.mock("tick_delay", self.delay_ticks)

    def fast_delay(self):
        flags = self.u.reg_read(UC_X86_REG_EFLAGS)
        self.ret()
        self.u.reg_write(UC_X86_REG_EFLAGS,flags)

    def ticks(self, n):
        tick = struct.unpack("<H",self.u.mem_read(0x46c,2))[0]
        self.u.mem_write(0x46c,struct.pack("<H",(tick+n)&0xffff))

    def delay_ticks(self):
        self.ticks(self.u.reg_read(UC_X86_REG_AX))
        self.ret()

    def port_in(self, cpu, port, size, _):
        if port == 0x80:
            self.pace_reads += 1
            if self.pace_reads % 32 == 0:
                self.ticks(1)
            return 0
        if port == 0x327:
            # RC1 laptop probe: with DOR=0Ch the change bit is masked.
            return 0xf8 if self.dor & 0x10 and (self.changed or not self.disk_present) else 0x78
        if port == 0x324:
            return 0 if self.stalled else (0xd0 if self.results else 0x80)
        if port == 0x325:
            assert self.results and not self.stalled, "FIFO read in command phase"
            return self.results.popleft()
        if port == 0x320:
            return 0 if self.stalled else 0x80
        if port == 0x326:
            assert self.cursor < self.count <= len(self.buffer)
            v = self.buffer[self.cursor]
            self.cursor += 1
            return v
        return super().port_in(cpu,port,size,_)

    def port_out(self, cpu, port, size, value, _):
        assert size == 1
        self.ports.append((port,value))
        if port == 0xed:
            return
        if port == 0x322:
            self.dor = value
            if not value & 4:
                self.command.clear()
                self.results.clear()
                self.stalled = False
                self.senses = deque([(0xc0+i,0) for i in range(4)])
                self.resets += 1
            return
        if port == 0x327:
            self.rate = value
            return
        if port == 0x320:
            self.low_count = value
            return
        if port == 0x321:
            self.count = self.low_count + ((value & 0x7f)<<8) + 1
            assert 1 <= self.count <= len(self.buffer)
            self.cursor = 0
            return
        if port == 0x326:
            assert self.cursor < self.count
            self.buffer[self.cursor] = value
            self.cursor += 1
            return
        if port == 0x325:
            assert not self.results and not self.stalled, "Command sent in result/stalled phase"
            self.command.append(value)
            op = self.command[0]
            assert op in self.LENGTHS, f"Unknown FDC command {op:x}"
            if len(self.command) == self.LENGTHS[op]:
                cmd, self.command = self.command, []
                self.execute(cmd)
            return
        raise AssertionError(f"Unexpected OUT {port:x}={value:x}")

    def execute(self, c):
        op = c[0]
        self.commands.append(c)
        if op == 3:
            return
        if op == 8:
            if self.senses:
                self.results.extend(self.senses.popleft())
            else:
                self.results.append(0x80)
            return
        if op == 4:
            self.results.append(0x20 | (0x40 if self.write_protected else 0))
            return
        if op in [7,0x0f]:
            target = 0 if op == 7 else c[2]
            if target != self.cylinder and self.disk_present:
                self.changed = False
            self.cylinder = target
            self.senses.append((0x20 | (c[1]&4),target))
            return
        if op == 0x4d:
            _,unit,n,spt,gap,fill = c
            assert n == 2 and spt == self.spt and self.count == spt*4
            for pos in range(0,self.count,4):
                cyl,head,r,n = self.buffer[pos:pos+4]
                assert cyl == self.cylinder and n == 2 and 1 <= r <= spt
                lba = (cyl*2+head)*spt+r-1
                self.disk[lba*512:(lba+1)*512] = bytes([fill])*512
            self.transfers.append((op, (self.cylinder*2+(unit>>2))*spt, spt))
            self.results.extend([0,0,0,self.cylinder,unit>>2,spt,2])
            return
        assert op in [0x66,0x45]
        _,unit,cyl,head,r,n,eot,gap,dtl = c
        if self.rate != (2 if self.spt == 9 else 0):
            self.results.extend([0x40,1,0,cyl,head,r,2])
            return
        assert n == 2 and eot == self.spt
        assert self.count % 512 == 0
        sectors = self.count//512
        assert r+sectors-1 <= eot, "Transfer crosses physical head"
        lba = (cyl*2+head)*self.spt+r-1
        assert cyl == self.cylinder, "Transfer before correct seek"
        if op == 0x66 and self.read_failures:
            self.read_failures -= 1
            self.stalled = True
            return
        if not self.disk_present:
            self.results.extend([0x40,4,0,cyl,head,r,2])
            return
        if op == 0x45 and self.write_protected:
            self.results.extend([0x40,2,0,cyl,head,r,2])
            return
        start,end = lba*512,(lba+sectors)*512
        if op == 0x66:
            self.buffer[:self.count] = self.disk[start:end]
        else:
            self.disk[start:end] = self.buffer[:self.count]
        self.transfers.append((op,lba,sectors))
        self.results.extend([0,0,0,cyl,head,r+sectors-1,2])
        if self.after_transfer:
            self.after_transfer(op,lba,sectors)
