; Real-mode DOS test of block.inc using RAM-only mock hardware.
; Does not call Card Services, BIOS disks, or any I/O ports.
; NASM -I../src/ -f bin TESTBLK.ASM -o TESTBLK.COM
bits 16
cpu 386
org 100h
    jmp test_start
%include "../SRC/BLOCK.INC"
%include "CHUNKCORE.INC"

exca_config: times 16 db 0

hw_init:
    clc
    ret
hw_shutdown_motor:
    cmp byte [motor_request_active],1
    je .good
    mov byte [mock_bad_active],1
.good:
    ret
hw_release:
    clc
    ret
hw_motor_off_now:
    ret
fdc_clear_change:
    clc
    ret
timer_idle: dw 0
hw_change:
    mov al,[mock_change]
    clc
    ret
hw_media:
    push cs
    pop es
    mov di,sector_buffer
    xor ax,ax
    mov cx,256
    cld
    rep stosw
    mov si,mock_bpb_hd
    cmp byte [mock_720],0
    je .copy
    mov si,mock_bpb_dd
.copy:
    mov di,sector_buffer+11
    mov cx,17
    rep movsb
    mov byte [sector_buffer+38],29h
    mov word [sector_buffer+39],5678h
    mov word [sector_buffer+41],1234h
    mov si,mock_boot_label
    mov di,sector_buffer+43
    mov cx,19
    rep movsb
    mov word [sector_buffer+510],0aa55h
    cmp byte [mock_bad_bpb],0
    je .good
    mov word [sector_buffer+11],1024
    mov word [sectors_per_track],9 ; deliberately damage tentative geometry
    mov word [heads],1
    mov word [total_sectors],111
.good:
    clc
    ret

hw_rw:
    mov word [hw_read_chunk_count],1
    inc word [mock_calls]
    cmp di,15
    jbe .normalized
    mov byte [mock_bad_pointer],1
.normalized:
    cmp ax,[mock_fail_lba]
    je .fail
    mov [mock_lba],ax
    or dl,dl
    jnz .write
    cmp ax,[mock_shadow_lba]
    jne .pattern
    mov si,mock_shadow
    mov cx,256
    cld
    rep movsw
    cmp byte [mock_corrupt],0
    je .done
    xor byte [es:di-512],1
    jmp .done
.pattern:
    or ax,ax
    jz .boot
    mov cx,512
    cld
    rep stosb
    jmp .done
.boot:
    push es
    push di
    call hw_media
    pop di
    pop es
    mov si,sector_buffer
    mov cx,256
    cld
    rep movsw
    jmp .done
.write:
    mov [mock_shadow_lba],ax
    push ds
    push es
    pop ds
    push cs
    pop es
    mov si,di
    mov di,mock_shadow
    mov cx,256
    cld
    rep movsw
    pop ds
.done:
    ; Deliberately trash every general register allowed by the API.
    mov ax,0a1a1h
    mov bx,0b2b2h
    mov cx,0c3c3h
    mov dx,0d4d4h
    mov si,0e5e5h
    mov di,0f6f6h
    mov bp,1234h
    push ax
    pop es
    clc
    ret
.fail:
    mov al,0bh
    stc
    ret


hw_set_geometry:
    inc word [mock_set_calls]
    cmp byte [mock_set_fail],0
    jne .fail
    mov ax,0a1a1h
    mov bx,0b2b2h
    mov cx,0c3c3h
    mov dx,0d4d4h
    mov si,0e5e5h
    mov di,0f6f6h
    push ax
    pop es
    clc
    ret
.fail:
    mov al,2
    stc
    ret

hw_format_track:
    inc word [mock_format_calls]
    mov [mock_format_cylinder],ax
    mov [mock_format_head],dl
    mov [mock_format_count],cx
    cmp byte [mock_format_fail],0
    jne .write_protected
    xor si,si
.check:
    mov al,[mock_format_cylinder]
    cmp [es:di],al
    jne .bad
    mov al,[mock_format_head]
    cmp [es:di+1],al
    jne .bad
    mov ax,si
    inc al
    cmp [es:di+2],al
    jne .bad
    cmp byte [es:di+3],2
    jne .bad
    add di,4
    inc si
    loop .check
    mov ax,0a1a1h
    mov bx,0b2b2h
    mov cx,0c3c3h
    mov dx,0d4d4h
    mov si,0e5e5h
    mov di,0f6f6h
    push ax
    pop es
    clc
    ret
.bad:
    mov byte [mock_format_bad],1
    mov al,5
    stc
    ret
.write_protected:
    xor ax,ax
    stc
    ret

test_start:
    push cs
    pop ds
    push cs
    pop es
    cld
    mov word [test_number],1
    call clear_packet
    mov byte [packet+2],0
    mov byte [packet+16h],3    ; D: for the mock installation message
    mov word [packet+12h],mock_command
    mov [packet+14h],cs
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp byte [packet+0dh],1
    jne failure
    cmp byte [bpb_valid],0
    jne failure

    inc word [test_number]    ; initial media check must force changed
    call clear_packet
    mov byte [packet+2],1
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp byte [packet+0eh],0ffh
    jne failure

    inc word [test_number]    ; valid HD BPB
    call build_bpb
    mov ax,0100h
    call expect_status
    cmp word [packet+12h],current_bpb
    jne failure
    cmp byte [bpb_valid],1
    jne failure
    cmp word [total_sectors],2880
    jne failure
    cmp word [sectors_per_track],18
    jne failure

    inc word [test_number]    ; two-sector read with non-normalized pointer
    call clear_packet
    mov byte [packet+2],4
    call set_buffer
    mov word [packet+12h],2
    mov word [packet+14h],2
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [packet+12h],2
    jne failure
    cmp byte [mock_bad_pointer],0
    jne failure
    mov di,test_buffer
    mov al,2
    call expect_sector
    mov al,3
    call expect_sector

    inc word [test_number]    ; fail whole request before an out-of-range I/O
    call clear_packet
    mov byte [packet+2],4
    call set_buffer
    mov word [packet+12h],2
    mov word [packet+14h],2879
    call invoke_driver
    mov ax,8108h
    call expect_status
    cmp word [packet+12h],0
    jne failure

    inc word [test_number]    ; partial completion on the second sector
    mov word [mock_fail_lba],5
    call clear_packet
    mov byte [packet+2],4
    call set_buffer
    mov word [packet+12h],3
    mov word [packet+14h],4
    call invoke_driver
    mov ax,810bh
    call expect_status
    cmp word [packet+12h],1
    jne failure
    mov word [mock_fail_lba],0ffffh

    inc word [test_number]    ; write-verify succeeds and preserves source
    mov di,test_buffer
    mov al,0a5h
    mov cx,512
    rep stosb
    call clear_packet
    mov byte [packet+2],9
    call set_buffer
    mov word [packet+12h],1
    mov word [packet+14h],7
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [packet+12h],1
    jne failure
    mov di,test_buffer
    mov al,0a5h
    call expect_sector

    inc word [test_number]    ; write-verify detects a real readback mismatch
    mov byte [mock_corrupt],1
    call clear_packet
    mov byte [packet+2],9
    call set_buffer
    mov word [packet+12h],1
    mov word [packet+14h],7
    call invoke_driver
    mov ax,810ah
    call expect_status
    cmp word [packet+12h],0
    jne failure
    mov byte [mock_corrupt],0

    inc word [test_number]    ; malformed BPB rejected before publication
    mov byte [mock_bad_bpb],1
    call build_bpb
    mov ax,8107h
    call expect_status
    cmp byte [bpb_valid],0
    jne failure
    cmp word [sectors_per_track],18
    jne failure
    cmp word [heads],2
    jne failure
    cmp word [total_sectors],2880
    jne failure
    mov byte [mock_bad_bpb],0

    inc word [test_number]    ; previous volume pointer for changed medium
    mov byte [mock_change],0ffh
    call clear_packet
    mov byte [packet+2],1
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp byte [packet+0eh],0ffh
    jne failure
    cmp word [packet+0fh],volume_label
    jne failure
    mov byte [mock_change],1

    inc word [test_number]    ; open/close count and removable query
    call clear_packet
    mov byte [packet+2],0dh
    call invoke_driver
    cmp word [open_count],1
    jne failure
    mov byte [packet+2],0eh
    call invoke_driver
    cmp word [open_count],0
    jne failure
    mov byte [packet+2],0fh
    call invoke_driver
    mov ax,0100h
    call expect_status

    inc word [test_number]    ; bad unit
    call clear_packet
    mov byte [packet+2],1
    mov byte [packet+1],1
    call invoke_driver
    mov ax,8101h
    call expect_status

    inc word [test_number]    ; unsupported command
    call clear_packet
    mov byte [packet+2],19h
    call invoke_driver
    mov ax,8103h
    call expect_status

    inc word [test_number]    ; zero sectors never invokes hardware
    mov word [mock_calls],0
    call clear_packet
    mov byte [packet+2],4
    mov word [packet+14h],0ffffh
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [mock_calls],0
    jne failure

    inc word [test_number]    ; 720K BPB
    mov byte [mock_720],1
    call build_bpb
    mov ax,0100h
    call expect_status
    cmp word [total_sectors],1440
    jne failure
    cmp word [sectors_per_track],9
    jne failure

    inc word [test_number]    ; DOS extended LBA packet
    call clear_packet
    mov byte [packet+2],4
    call set_buffer
    mov word [packet+12h],1
    mov word [packet+14h],0ffffh
    mov word [packet+1ah],12
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [packet+12h],1
    jne failure
    mov di,test_buffer
    mov al,12
    call expect_sector

    inc word [test_number]    ; registers and FLAGS (including DF) preserved
    call clear_packet
    mov byte [packet+2],0fh
    mov bx,packet
    mov ax,1234h
    mov cx,5678h
    mov dx,9abch
    mov si,1235h
    mov di,5679h
    mov bp,9abdh
    std
    stc
    push cs
    call strategy
    push cs
    call interrupt_entry
    pushf
    pop word [saved_flags]
    cld
    cmp ax,1234h
    jne failure
    cmp bx,packet
    jne failure
    cmp cx,5678h
    jne failure
    cmp dx,9abch
    jne failure
    cmp si,1235h
    jne failure
    cmp di,5679h
    jne failure
    cmp bp,9abdh
    jne failure
    mov ax,[saved_flags]
    and ax,0401h
    cmp ax,0401h
    jne failure

    inc word [test_number]    ; refuse writes after a disk-change edge
    mov byte [mock_change],0ffh
    mov word [mock_calls],0
    call clear_packet
    mov byte [packet+2],8
    call set_buffer
    mov word [packet+12h],1
    mov word [packet+14h],1
    call invoke_driver
    mov ax,810fh
    call expect_status
    cmp word [mock_calls],0
    jne failure
    cmp word [packet+16h],volume_label
    jne failure

    inc word [test_number]    ; change stays latched even if DIR clears
    mov byte [mock_change],1
    call clear_packet
    mov byte [packet+2],8
    call set_buffer
    mov word [packet+12h],1
    mov word [packet+14h],1
    call invoke_driver
    mov ax,810fh
    call expect_status
    cmp word [mock_calls],0
    jne failure

    inc word [test_number]    ; only a successful BPB rebuild releases latch
    call build_bpb
    mov ax,0100h
    call expect_status
    call clear_packet
    mov byte [packet+2],8
    call set_buffer
    mov word [packet+12h],1
    mov word [packet+14h],1
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [mock_calls],1
    jne failure


    inc word [test_number]    ; 21: supported IOCTL query does no formatting
    mov word [mock_format_calls],0
    mov word [mock_calls],0
    call io_test_packet
    mov byte [packet+2],19h
    mov byte [packet+0eh],42h
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [mock_format_calls],0
    jne failure
    cmp word [mock_calls],0
    jne failure

    inc word [test_number]    ; 22: unsupported category rejected by query
    call io_test_packet
    mov byte [packet+2],19h
    mov byte [packet+0dh],48h
    mov byte [packet+0eh],42h
    call invoke_driver
    mov ax,8103h
    call expect_status

    inc word [test_number]    ; 23: default geometry and high-offset params
    call io_test_clear_params
    call io_test_packet
    mov byte [packet+0eh],60h
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp byte [io_test_params+1],7
    jne failure
    cmp word [io_test_params+4],80
    jne failure
    cmp word [io_test_params+7],512
    jne failure
    cmp word [io_test_params+7+8],2880
    jne failure

    inc word [test_number]    ; 24: install explicit fake 720K FORMAT BPB
    call io_test_make_dd
    call io_test_packet
    mov byte [packet+0eh],40h
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp byte [format_override],1
    jne failure
    cmp word [sectors_per_track],9
    jne failure
    cmp word [total_sectors],1440
    jne failure
    cmp byte [bpb_valid],1
    jne failure

    inc word [test_number]    ; 25: current differs from unchanged default
    call io_test_clear_params
    mov byte [io_test_params],1
    call io_test_packet
    mov byte [packet+0eh],60h
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [io_test_params+15],1440
    jne failure
    mov byte [io_test_params],0
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [io_test_params+15],2880
    jne failure

    inc word [test_number]    ; 26: format status query MUST NOT format/read
    call io_test_clear_params
    mov byte [io_test_params],1
    mov word [mock_format_calls],0
    mov word [mock_calls],0
    call io_test_packet
    mov byte [packet+0eh],42h
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp byte [io_test_params],0
    jne failure
    cmp word [mock_format_calls],0
    jne failure
    cmp word [mock_calls],0
    jne failure

    inc word [test_number]    ; 27: out-of-range format rejected before HW
    mov word [io_test_params+1],2
    call invoke_driver
    mov ax,8108h
    call expect_status
    cmp word [mock_format_calls],0
    jne failure

    inc word [test_number]    ; 28: real format builds C/H/R/N then verifies
    call io_test_clear_params
    mov word [io_test_params+1],1
    mov word [io_test_params+3],2
    mov word [mock_calls],0
    call io_test_packet
    mov byte [packet+0eh],42h
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [mock_format_calls],1
    jne failure
    cmp word [mock_format_cylinder],2
    jne failure
    cmp byte [mock_format_head],1
    jne failure
    cmp word [mock_format_count],9
    jne failure
    cmp byte [mock_format_bad],0
    jne failure
    cmp word [mock_calls],9
    jne failure

    inc word [test_number]    ; 29: verify existing non-F6 data is read only
    call io_test_clear_params
    mov word [io_test_params+3],1
    mov word [mock_calls],0
    call io_test_packet
    mov byte [packet+0eh],62h
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [mock_calls],9
    jne failure
    cmp word [mock_format_calls],1
    jne failure

    inc word [test_number]    ; 30: multi-track verify across a head boundary
    call io_test_clear_params
    mov byte [io_test_params],1
    mov word [io_test_params+1],1
    mov word [io_test_params+5],2
    mov word [mock_calls],0
    call io_test_packet
    mov byte [packet+0eh],62h
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [mock_calls],18
    jne failure
    cmp word [mock_format_calls],1
    jne failure

    inc word [test_number]    ; 31: multi-track verify rejects end overflow
    mov byte [io_test_params],1
    mov word [io_test_params+3],79
    mov word [mock_calls],0
    call invoke_driver
    mov ax,8108h
    call expect_status
    cmp word [mock_calls],0
    jne failure

    inc word [test_number]    ; 32: track read's first sector is zero based
    call io_test_clear_params
    mov word [io_test_params+3],1
    mov word [io_test_params+5],8
    mov word [io_test_params+7],1
    call io_test_buffer
    call io_test_packet
    mov byte [packet+0eh],61h
    call invoke_driver
    mov ax,0100h
    call expect_status
    mov di,test_buffer
    mov al,26
    call expect_sector

    inc word [test_number]    ; 33: no cross-track data transfer permitted
    mov word [io_test_params+7],2
    mov word [mock_calls],0
    call invoke_driver
    mov ax,8108h
    call expect_status
    cmp word [mock_calls],0
    jne failure

    inc word [test_number]    ; 34: track write/read round trip, no format
    mov di,test_buffer
    mov al,0a7h
    mov cx,512
    rep stosb
    mov word [io_test_params+5],0
    mov word [io_test_params+7],1
    mov byte [packet+0eh],41h
    call invoke_driver
    mov ax,0100h
    call expect_status
    mov byte [packet+0eh],61h
    call invoke_driver
    mov ax,0100h
    call expect_status
    mov di,test_buffer
    mov al,0a7h
    call expect_sector
    cmp word [mock_format_calls],1
    jne failure

    inc word [test_number]    ; 35: reject duplicate sector IDs atomically
    call io_test_make_dd
    mov word [io_test_params+2ch],1
    mov ax,[mock_set_calls]
    mov [io_test_saved_count],ax
    call io_test_packet
    mov byte [packet+0eh],40h
    call invoke_driver
    mov ax,8107h
    call expect_status
    mov ax,[mock_set_calls]
    cmp ax,[io_test_saved_count]
    jne failure
    cmp word [sectors_per_track],9
    jne failure

    inc word [test_number]    ; 36: reject unsupported sector size BPB
    call io_test_make_dd
    mov word [io_test_params+7],1024
    call invoke_driver
    mov ax,8107h
    call expect_status

    inc word [test_number]    ; 37: access flag round trip
    call io_test_clear_params
    call io_test_packet
    mov byte [packet+0eh],47h
    call invoke_driver
    mov ax,0100h
    call expect_status
    mov byte [packet+0eh],67h
    mov byte [io_test_params+1],0ffh
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp byte [io_test_params+1],0
    jne failure
    mov byte [packet+0eh],47h
    mov byte [io_test_params+1],1
    call invoke_driver

    inc word [test_number]    ; 38: FORMAT restoration re-reads actual 720 BPB
    call io_test_make_hd
    mov byte [io_test_params],4
    mov word [io_test_params+26h],0
    call io_test_packet
    mov byte [packet+0eh],40h
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp byte [format_override],0
    jne failure
    cmp byte [bpb_valid],0
    jne failure
    cmp byte [media_changed],1
    jne failure
    cmp word [sectors_per_track],18
    jne failure
    call build_bpb
    mov ax,0100h
    call expect_status
    cmp word [sectors_per_track],9
    jne failure

    inc word [test_number]    ; 39: read serial/name/type from boot EBPB
    call io_test_clear_params
    call io_test_packet
    mov byte [packet+0eh],66h
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [io_test_params+2],5678h
    jne failure
    cmp word [io_test_params+4],1234h
    jne failure
    cmp byte [io_test_params+6],'M'
    jne failure
    cmp word [io_test_params+17],4146h ; "FA"
    jne failure

    inc word [test_number]    ; 40: set serial metadata and read it back
    mov word [io_test_params+2],0aaaah
    mov word [io_test_params+4],0bbbbh
    mov byte [io_test_params+6],'R'
    mov byte [packet+0eh],46h
    call invoke_driver
    mov ax,0100h
    call expect_status
    mov byte [packet+0eh],66h
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp word [io_test_params+2],0aaaah
    jne failure
    cmp word [io_test_params+4],0bbbbh
    jne failure
    cmp byte [io_test_params+6],'R'
    jne failure

    inc word [test_number]    ; 41: invalid metadata level does no I/O
    mov word [io_test_params],1
    mov word [mock_calls],0
    mov byte [packet+0eh],46h
    call invoke_driver
    mov ax,8105h
    call expect_status
    cmp word [mock_calls],0
    jne failure

    inc word [test_number]    ; 42: reject malformed request packet
    call io_test_packet
    mov byte [packet],22
    mov byte [packet+0eh],60h
    call invoke_driver
    mov ax,8105h
    call expect_status

    inc word [test_number]    ; 43: reject non-512 layout sectors
    call io_test_make_dd
    mov word [io_test_params+2ah],256
    call io_test_packet
    mov byte [packet+0eh],40h
    call invoke_driver
    mov ax,8107h
    call expect_status

    inc word [test_number]    ; 44: logical drive map functions report no alias
    call clear_packet
    mov byte [packet+2],17h
    call invoke_driver
    mov ax,0100h
    call expect_status
    cmp byte [packet+1],0
    jne failure
    mov byte [packet+2],18h
    call invoke_driver
    mov ax,0100h
    call expect_status

    inc word [test_number]    ; 45: floppy rejects multi-track format flag
    call io_test_clear_params
    mov byte [io_test_params],2
    call io_test_packet
    mov byte [packet+0eh],42h
    call invoke_driver
    mov ax,8105h
    call expect_status
    cmp word [mock_format_calls],1
    jne failure

    inc word [test_number]    ; 46: formatter write protection propagated
    mov byte [io_test_params],0
    mov byte [mock_format_fail],1
    mov word [mock_calls],0
    call invoke_driver
    mov ax,8100h
    call expect_status
    cmp word [mock_calls],0
    jne failure
    mov byte [mock_format_fail],0

    inc word [test_number]    ; 47: verify propagates read failure, never formats
    call io_test_clear_params
    mov word [io_test_params+1],1
    mov word [io_test_params+3],1
    mov word [mock_fail_lba],30
    mov word [mock_calls],0
    call io_test_packet
    mov byte [packet+0eh],62h
    call invoke_driver
    mov ax,810bh
    call expect_status
    cmp word [mock_calls],4
    jne failure
    cmp word [mock_format_calls],2
    jne failure
    mov word [mock_fail_lba],0ffffh

    inc word [test_number]    ; 48: failed HW geometry setup rolls back globals
    call io_test_make_hd
    mov byte [mock_set_fail],1
    call io_test_packet
    mov byte [packet+0eh],40h
    call invoke_driver
    mov ax,8102h
    call expect_status
    cmp word [sectors_per_track],9
    jne failure
    cmp word [total_sectors],1440
    jne failure
    mov byte [mock_set_fail],0

    inc word [test_number]    ; 49: invalid HMA block span rejected before I/O
    mov word [mock_calls],0
    call clear_packet
    mov byte [packet+2],4
    mov word [packet+0eh],0fe01h
    mov word [packet+10h],0ffffh
    mov word [packet+12h],1
    mov word [packet+14h],1
    call invoke_driver
    mov ax,8105h
    call expect_status
    cmp word [packet+12h],0
    jne failure
    cmp word [mock_calls],0
    jne failure

    inc word [test_number]    ; 50: invalid HMA track span; no dereference
    call io_test_clear_params
    mov word [io_test_params+7],1
    mov word [io_test_params+9],0fe01h
    mov word [io_test_params+11],0ffffh
    call io_test_packet
    mov byte [packet+0eh],61h
    call invoke_driver
    mov ax,8105h
    call expect_status
    cmp word [io_test_params+7],0
    jne failure
    cmp word [mock_calls],0
    jne failure

    inc word [test_number]    ; 51: GET params cannot cross end of HMA
    call io_test_packet
    mov byte [packet+0eh],60h
    mov word [packet+13h],0ffe1h
    mov word [packet+15h],0ffffh
    call invoke_driver
    mov ax,8105h
    call expect_status
    cmp word [mock_calls],0
    jne failure

    inc word [test_number]    ; 52: SET header rejected before HMA count read
    call io_test_packet
    mov byte [packet+0eh],40h
    mov word [packet+13h],0ffd9h
    mov word [packet+15h],0ffffh
    call invoke_driver
    mov ax,8105h
    call expect_status
    cmp word [mock_calls],0
    jne failure

    mov dx,passed_message
    mov ah,9
    int 21h
    mov ax,4c00h
    int 21h


io_test_packet:
    call clear_packet
    mov byte [packet+2],13h
    mov byte [packet+0dh],8
    ; A high-offset FAR parameter pointer exercises normalization too.
    mov ax,cs
    add ax,((io_test_params-$$+100h) >> 4)-0fffh
    mov [packet+15h],ax
    mov word [packet+13h],0fff0h+((io_test_params-$$+100h) & 15)
    ret
io_test_clear_params:
    push cs
    pop es
    mov di,io_test_params
    xor ax,ax
    mov cx,64
    cld
    rep stosw
    ret
io_test_make_dd:
    call io_test_clear_params
    mov si,mock_bpb_dd
    mov ax,9
    jmp io_test_make_parameters
io_test_make_hd:
    call io_test_clear_params
    mov si,mock_bpb_hd
    mov ax,18
io_test_make_parameters:
    mov [io_test_params+26h],ax
    mov [io_test_layout_count],ax
    mov byte [io_test_params],5
    mov byte [io_test_params+1],7
    mov word [io_test_params+2],2
    mov word [io_test_params+4],80
    mov di,io_test_params+7
    mov cx,17
    cld
    rep movsb
    mov di,io_test_params+28h
    mov cx,[io_test_layout_count]
    mov ax,1
.layout:
    stosw
    mov word [es:di],512
    add di,2
    inc ax
    loop .layout
    ret
io_test_buffer:
    mov ax,cs
    add ax,((test_buffer-$$+100h) >> 4)-0fffh
    mov [io_test_params+11],ax
    mov word [io_test_params+9],0fff0h+((test_buffer-$$+100h) & 15)
    ret

build_bpb:
    call clear_packet
    mov byte [packet+2],2
    jmp invoke_driver
clear_packet:
    push cs
    pop es
    mov di,packet
    xor ax,ax
    mov cx,15
    cld
    rep stosw
    mov byte [packet],30
    ret
set_buffer:
    ; Present a high-offset pointer which crosses a 64K offset boundary.
    ; Its physical address is exactly CS:test_buffer.
    mov ax,cs
    add ax,((test_buffer - $$ + 100h) >> 4)-0fffh
    mov [packet+10h],ax
    mov word [packet+0eh],0fff0h+((test_buffer - $$ + 100h) & 15)
    ret
invoke_driver:
    mov byte [mock_bad_active],0
    push cs
    pop es
    mov bx,packet
    push cs
    call strategy
    push cs
    call interrupt_entry
    push cs
    pop ds
    push cs
    pop es
    cld
    cmp byte [motor_request_active],0
    jne failure
    cmp byte [mock_bad_active],0
    jne failure
    ret
expect_status:
    cmp ax,[packet+3]
    jne failure
    ret
expect_sector:
    mov cx,512
    repe scasb
    jne failure
    ret
failure:
    cld
    push cs
    pop ds
    mov dx,failed_test_message
    mov ah,9
    int 21h
    mov ax,[test_number]
    mov ah,al
    shr al,4
    call hex_digit
    mov al,ah
    and al,15
    call hex_digit
    mov dx,newline_message
    mov ah,9
    int 21h
    mov ax,[packet+3]
    call debug_word
    mov ax,[packet+13h]
    call debug_word
    mov ax,[packet+15h]
    call debug_word
    mov ax,[io_param_ptr]
    call debug_word
    mov ax,[io_param_ptr+2]
    call debug_word
    mov dx,newline_message
    mov ah,9
    int 21h
    mov si,io_test_params
    mov cx,16
.debug:
    lodsw
    push si
    push cx
    call debug_word
    pop cx
    pop si
    loop .debug
    mov dx,newline_message
    mov ah,9
    int 21h
    mov ax,4c01h
    int 21h

debug_word:
    push ax
    mov al,ah
    shr al,4
    call hex_digit
    mov al,ah
    and al,15
    call hex_digit
    pop ax
    push ax
    shr al,4
    call hex_digit
    pop ax
    and al,15
    call hex_digit
    mov dl,' '
    mov ah,2
    int 21h
    ret

hex_digit:
    push ax
    and al,15
    add al,'0'
    cmp al,'9'
    jbe .out
    add al,7
.out:
    mov dl,al
    mov ah,2
    int 21h
    pop ax
    ret

passed_message: db 13,10,'TESTBLK: PASS (52 real-mode RAM-only protocol tests)',13,10,'$'
failed_test_message: db 13,10,'TESTBLK: FAIL at test 0x','$'
newline_message: db 13,10,'$'
mock_command: db 'TESTBLK',13,10,0
mock_bpb_hd: dw 512
    db 1
    dw 1
    db 2
    dw 224,2880
    db 0f0h
    dw 9,18,2
mock_bpb_dd: dw 512
    db 2
    dw 1
    db 2
    dw 112,1440
    db 0f9h
    dw 3,9,2
mock_change: db 1
mock_720: db 0
mock_bad_bpb: db 0
mock_bad_pointer: db 0
mock_corrupt: db 0
mock_fail_lba: dw 0ffffh
mock_shadow_lba: dw 0ffffh
mock_lba: dw 0
mock_calls: dw 0
test_number: dw 0
saved_flags: dw 0
packet: times 30 db 0
mock_shadow: times 512 db 0
test_buffer: times 1536 db 0

mock_boot_label: db 'MOCKVOL    ','FAT12   '
mock_set_calls: dw 0
mock_set_fail: db 0
mock_format_calls: dw 0
mock_format_fail: db 0
mock_format_bad: db 0
mock_format_cylinder: dw 0
mock_format_head: db 0
mock_format_count: dw 0
io_test_saved_count: dw 0
io_test_layout_count: dw 0
io_test_params: times 128 db 0
%include "../SRC/HMABUF.INC"
resident_all_end:

mock_bad_active: db 0

hw_read_multiple:
    mov al,0bh
    stc
    ret

; Unit boundary adapters: cache/profile tested by TESTGUARD and TESTPROF.
cache_descriptor: dw 0
profile_descriptor: dw 0
stability_descriptor: dw 0
stability_record: ret
cache_invalidate: ret
profile_on_transfer_error: ret
profile_apply_valid_media: ret
profile_validate_options: clc
    ret
wb_block_write_hook: jmp hw_rw
wb_media_guard: jmp io_require_stable_media
