; Real-mode DOS test of block.inc using RAM-only mock hardware.
; Does not call Card Services, BIOS disks, or any I/O ports.
; NASM -I../src/ -f bin TESTBLK.ASM -o TESTBLK.COM
bits 16
cpu 386
org 100h
    jmp test_start
%include "../SRC/BLOCK.INC"
%include "CHUNKCORE.INC"
%include "../SRC/WRITEBATCH.INC"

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
    mov word [hw_transfer_sectors],1
    mov word [hw_read_chunk_count],1
    push cx
    mov cx,1
    call mock_record
    pop cx
    inc word [mock_calls]
    cmp di,15
    jbe .normalized
    mov byte [mock_bad_pointer],1
.normalized:
    cmp ax,[mock_fail_lba]
    je .fail
    mov [mock_lba],ax
    cmp byte [mock_skip_copy],0
    jne .done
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

%macro NEXTCASE 0
    inc word [test_number]
    call batch_fixture
%endmacro
%macro SUCCESS 1
    mov ax,0100h
    call expect_status
    cmp word [packet+12h],%1
    jne failure
    cmp word [rw_remaining],0
    jne failure
%endmacro
%macro CALLS 2
    cmp word [mock_multi_calls],%1
    jne failure
    cmp word [mock_calls],%2
    jne failure
%endmacro

test_start:
    push cs
    pop ds
    push cs
    pop es
    cld
    mov word [test_number],0

    NEXTCASE                     ; 01 default1 remains single-sector
    mov word [packet+12h],4
    call invoke_driver
    SUCCESS 4
    CALLS 0,4

    NEXTCASE                     ; 02 policy2 splits5 into2+2+1
    mov byte [max_read_batch],2
    mov word [packet+12h],5
    call invoke_driver
    SUCCESS 5
    CALLS 2,1
    cmp word [mock_log+2],2
    jne failure
    cmp word [mock_log+12],2
    jne failure
    cmp word [mock_log+22],1
    jne failure

    NEXTCASE                     ; 03 policy4 splits9 into4+4+1
    mov byte [max_read_batch],4
    mov word [packet+12h],9
    call invoke_driver
    SUCCESS 9
    CALLS 2,1

    NEXTCASE                     ; 04 policy8 splits18 into8+8+2
    mov byte [max_read_batch],8
    mov word [packet+12h],18
    call invoke_driver
    SUCCESS 18
    CALLS 3,0
    cmp word [mock_log+22],2
    jne failure

    NEXTCASE                     ; 05 full18-sector head usesonecommand
    mov byte [max_read_batch],18
    mov word [packet+12h],18
    call invoke_driver
    SUCCESS 18
    CALLS 1,0

    NEXTCASE                     ; 06 head boundary splits2+2
    mov byte [max_read_batch],18
    mov word [packet+12h],4
    mov word [packet+14h],16
    call invoke_driver
    SUCCESS 4
    CALLS 2,0
    cmp word [mock_log],16
    jne failure
    cmp word [mock_log+10],18
    jne failure
    cmp word [mock_log+2],2
    jne failure
    cmp word [mock_log+12],2
    jne failure

    NEXTCASE                     ; 07 cylinder boundary also splits2+2
    mov byte [max_read_batch],18
    mov word [packet+12h],4
    mov word [packet+14h],34
    call invoke_driver
    SUCCESS 4
    CALLS 2,0
    cmp word [mock_log+10],36
    jne failure

    NEXTCASE                     ; 08 720K head remainder clamps18 to9+9
    mov byte [max_read_batch],18
    mov word [packet+12h],18
    mov word [sectors_per_track],9
    mov word [total_sectors],1440
    call invoke_driver
    SUCCESS 18
    CALLS 2,0
    cmp word [mock_log+2],9
    jne failure
    cmp word [mock_log+12],9
    jne failure

    NEXTCASE                     ; 09 invalid policy0 selects single-sector
    mov byte [max_read_batch],0
    call invoke_driver
    SUCCESS 2
    CALLS 0,2

    NEXTCASE                     ; 0A invalid policy3 selects single-sector
    mov byte [max_read_batch],3
    call invoke_driver
    SUCCESS 2
    CALLS 0,2

    NEXTCASE                     ; 0B invalid policyFF selects single-sector
    mov byte [max_read_batch],0ffh
    call invoke_driver
    SUCCESS 2
    CALLS 0,2

    NEXTCASE                     ; 0C disk bounds reject whole request
    mov byte [max_read_batch],18
    mov word [packet+14h],2879
    call invoke_driver
    mov ax,8108h
    call expect_status
    CALLS 0,0
    cmp word [packet+12h],0
    jne failure

    NEXTCASE                     ; 0D failedbatch falls back sameLBA andbuffer
    mov byte [max_read_batch],4
    mov word [packet+12h],4
    mov byte [mock_batch_fail],1
    call invoke_driver
    SUCCESS 4
    CALLS 1,4
    cmp byte [max_read_batch],1
    jne failure
    mov ax,[mock_log]
    cmp ax,[mock_log+10]
    jne failure
    mov eax,[mock_log+4]
    cmp eax,[mock_log+14]
    jne failure

    NEXTCASE                     ; 0E fallback reports precise partial progress
    mov byte [max_read_batch],4
    mov word [packet+12h],4
    mov byte [mock_batch_fail],1
    mov word [mock_fail_lba],2
    call invoke_driver
    mov ax,810bh
    call expect_status
    CALLS 1,3
    cmp word [packet+12h],2
    jne failure
    cmp word [rw_remaining],2
    jne failure
    cmp word [rw_lba],2
    jne failure

    NEXTCASE                     ; 0F earlier successful chunk counted onlaterfail
    mov byte [max_read_batch],4
    mov word [packet+12h],8
    mov word [mock_batch_fail_lba],4
    mov word [mock_fail_lba],4
    call invoke_driver
    mov ax,810bh
    call expect_status
    CALLS 2,1
    cmp word [packet+12h],4
    jne failure
    cmp word [rw_remaining],4
    jne failure

    NEXTCASE                     ; 10 spans twoheads and advances36sectors
    mov byte [max_read_batch],18
    mov word [packet+12h],37
    call invoke_driver
    SUCCESS 37
    CALLS 2,1
    cmp word [mock_log],0
    jne failure
    cmp word [mock_log+10],18
    jne failure
    cmp word [mock_log+20],36
    jne failure
    mov eax,[mock_log+24]
    sub eax,[mock_log+4]
    cmp eax,36*512
    jne failure

    NEXTCASE                     ; 11 cursor crosses1MB withoutdereferencingHMA
    mov byte [max_read_batch],2
    mov word [packet+12h],3
    mov byte [mock_skip_copy],1
    mov word [packet+0eh],00ffh
    mov word [packet+10h],0fff0h
    call invoke_driver
    SUCCESS 3
    CALLS 1,1
    cmp dword [mock_log+4],000fffffh
    jne failure
    cmp dword [mock_log+14],001003ffh
    jne failure

    NEXTCASE                     ; 12 exact endHMA span and no unusedadvance
    mov byte [max_read_batch],2
    mov word [packet+12h],3
    mov byte [mock_skip_copy],1
    mov word [packet+0eh],0fa00h
    mov word [packet+10h],0ffffh
    call invoke_driver
    SUCCESS 3
    CALLS 1,1
    cmp dword [mock_log+4],0010f9f0h
    jne failure
    cmp dword [mock_log+14],0010fdf0h
    jne failure
    cmp word [rw_offset],0fe00h
    jne failure
    cmp word [rw_segment],0ffffh
    jne failure

    NEXTCASE                     ; 13 invalid endHMA span rejected beforecopy
    mov byte [max_read_batch],2
    mov word [packet+12h],3
    mov word [packet+0eh],0fa01h
    mov word [packet+10h],0ffffh
    call invoke_driver
    mov ax,8105h
    call expect_status
    CALLS 0,0

    NEXTCASE                     ; 14 writes ignore stalemulti chunkcount
    mov byte [max_read_batch],18
    mov word [hw_read_chunk_count],18
    mov byte [packet+2],8
    mov word [packet+14h],10
    call invoke_driver
    SUCCESS 2
    CALLS 0,2
    mov eax,[mock_log+14]
    sub eax,[mock_log+4]
    cmp eax,512
    jne failure
    cmp word [mock_log+8],1
    jne failure

    NEXTCASE                     ; 15 writeverify staysonewrite/onereadpersector
    mov byte [write_batch_limit],8
    mov byte [max_read_batch],18
    mov word [hw_read_chunk_count],18
    mov byte [packet+2],9
    mov word [packet+14h],10
    call invoke_driver
    SUCCESS 2
    CALLS 0,4
    cmp word [mock_log+8],1
    jne failure
    cmp word [mock_log+18],0
    jne failure
    cmp word [mock_log+28],1
    jne failure
    cmp word [mock_log+38],0
    jne failure
    mov eax,[mock_log+24]
    sub eax,[mock_log+4]
    cmp eax,512
    jne failure

    NEXTCASE                     ; 16 changedmedia blocks everyread
    mov byte [max_read_batch],18
    mov byte [mock_change],0ffh
    call invoke_driver
    mov ax,810fh
    call expect_status
    CALLS 0,0
    cmp byte [bpb_valid],0
    jne failure
    cmp byte [media_changed],1
    jne failure
    cmp byte [max_read_batch],1
    jne failure

    NEXTCASE                     ; 17 zero count causesno hardware
    mov byte [max_read_batch],18
    mov word [packet+12h],0
    call invoke_driver
    SUCCESS 0
    CALLS 0,0

    NEXTCASE                     ; 18 IOCTL61 groupsread andreturnswholecount
    mov byte [max_read_batch],4
    call io_test_clear_params
    mov word [io_test_params+7],8
    call io_test_buffer
    call io_test_packet
    mov byte [packet+0eh],61h
    call invoke_driver
    mov ax,0100h
    call expect_status
    CALLS 2,0
    cmp word [io_test_params+7],8
    jne failure
    mov eax,[mock_log+14]
    sub eax,[mock_log+4]
    cmp eax,4*512
    jne failure

    NEXTCASE                     ; 19 IOCTL41 stillsinglewrites
    mov byte [max_read_batch],18
    mov word [hw_read_chunk_count],18
    call io_test_clear_params
    mov word [io_test_params+7],2
    call io_test_buffer
    call io_test_packet
    mov byte [packet+0eh],41h
    call invoke_driver
    mov ax,0100h
    call expect_status
    CALLS 0,2
    cmp word [io_test_params+7],2
    jne failure
    mov eax,[mock_log+14]
    sub eax,[mock_log+4]
    cmp eax,512
    jne failure

    NEXTCASE                     ; 1A IOCTL61 fallbackpartialcount remains exact
    mov byte [max_read_batch],4
    mov byte [mock_batch_fail],1
    mov word [mock_fail_lba],2
    call io_test_clear_params
    mov word [io_test_params+7],4
    call io_test_buffer
    call io_test_packet
    mov byte [packet+0eh],61h
    call invoke_driver
    mov ax,810bh
    call expect_status
    CALLS 1,3
    cmp word [io_test_params+7],2
    jne failure

    NEXTCASE                     ; 1B directchunk rejects zeroremaining
    mov ax,3
    xor cx,cx
    mov di,test_buffer
    call hw_read_chunk
    jnc failure
    cmp al,5
    jne failure
    cmp word [hw_read_chunk_count],0
    jne failure
    CALLS 0,0

    NEXTCASE                     ; 1C absent geometry selects safe single-sector
    mov byte [max_read_batch],18
    mov word [sectors_per_track],0
    mov ax,37
    mov dx,0cafeh
    mov cx,4
    call select_read_batch
    cmp cx,1
    jne failure
    cmp ax,37
    jne failure
    cmp dx,0cafeh
    jne failure
    CALLS 0,0

    NEXTCASE                     ; 1D write8 emits4096bytes/count0FFF
    mov byte [max_read_batch],18
    mov byte [write_batch_limit],8
    mov byte [packet+2],8
    mov word [packet+12h],8
    call invoke_driver
    SUCCESS 8
    cmp word [mock_multi_write_calls],1
    jne failure
    cmp word [mock_calls],0
    jne failure
    cmp word [mock_write_bytes],4096
    jne failure
    cmp word [mock_write_count],0fffh
    jne failure
    cmp word [hw_transfer_sectors],1
    jne failure
    cmp word [hw_read_chunk_count],8
    jne failure

    NEXTCASE                     ; 1E writeheadboundary splits2+2
    mov byte [max_read_batch],18
    mov byte [write_batch_limit],8
    mov byte [packet+2],8
    mov word [packet+12h],4
    mov word [packet+14h],16
    call invoke_driver
    SUCCESS 4
    cmp word [mock_multi_write_calls],2
    jne failure
    cmp word [mock_calls],0
    jne failure
    cmp word [mock_log],16
    jne failure
    cmp word [mock_log+10],18
    jne failure
    cmp word [mock_log+2],2
    jne failure
    cmp word [mock_log+12],2
    jne failure

    NEXTCASE                     ; 1F failedwritebatch restoresfirstbuffer/LBA
    mov byte [max_read_batch],18
    mov byte [write_batch_limit],4
    mov byte [packet+2],8
    mov word [packet+12h],4
    mov byte [mock_write_fail],1
    mov word [mock_fail_lba],2
    call invoke_driver
    mov ax,810bh
    call expect_status
    cmp word [mock_multi_write_calls],1
    jne failure
    cmp word [mock_calls],3
    jne failure
    cmp word [packet+12h],2
    jne failure
    cmp word [rw_remaining],2
    jne failure
    cmp byte [write_batch_limit],1
    jne failure
    mov ax,[mock_log]
    cmp ax,[mock_log+10]
    jne failure
    mov eax,[mock_log+4]
    cmp eax,[mock_log+14]
    jne failure

    NEXTCASE                     ; 20 priorwritechunk counted beforelaterfailure
    mov byte [max_read_batch],18
    mov byte [write_batch_limit],8
    mov byte [packet+2],8
    mov word [packet+12h],12
    mov word [mock_write_fail_lba],8
    mov word [mock_fail_lba],8
    call invoke_driver
    mov ax,810bh
    call expect_status
    cmp word [mock_multi_write_calls],2
    jne failure
    cmp word [mock_calls],1
    jne failure
    cmp word [packet+12h],8
    jne failure
    cmp word [rw_remaining],4
    jne failure

    NEXTCASE                     ; 21 writecursor crosses1MB asvaluesonly
    mov byte [max_read_batch],18
    mov byte [write_batch_limit],2
    mov byte [packet+2],8
    mov word [packet+12h],3
    mov byte [mock_skip_copy],1
    mov word [packet+0eh],00ffh
    mov word [packet+10h],0fff0h
    call invoke_driver
    SUCCESS 3
    cmp word [mock_multi_write_calls],1
    jne failure
    cmp word [mock_calls],1
    jne failure
    cmp dword [mock_log+4],000fffffh
    jne failure
    cmp dword [mock_log+14],001003ffh
    jne failure

    NEXTCASE                     ; 22 readretry resets withoutwriteguard
    mov byte [retry_write],0
    mov byte [mock_change],0ffh
    mov word [hw_transfer_sectors],8
    call wb_guarded_reset
    jc failure
    cmp word [mock_resets],1
    jne failure
    cmp word [hw_transfer_sectors],8
    jne failure

    NEXTCASE                     ; 23 unchangedwrite retry resetsactivecountunchanged
    mov byte [retry_write],1
    mov word [hw_transfer_sectors],8
    mov byte [max_read_batch],18
    call wb_guarded_reset
    jc failure
    cmp word [mock_resets],1
    jne failure
    cmp word [hw_transfer_sectors],8
    jne failure
    cmp byte [max_read_batch],1
    jne failure

    NEXTCASE                     ; 24 changedwrite retry refusesresetandinvalidates
    mov byte [retry_write],1
    mov byte [mock_change],0ffh
    mov byte [max_read_batch],18
    mov byte [write_batch_limit],8
    mov word [hw_transfer_sectors],8
    call wb_guarded_reset
    jnc failure
    cmp al,0fh
    jne failure
    cmp byte [retry_error],0fh
    jne failure
    cmp word [mock_resets],0
    jne failure
    cmp byte [max_read_batch],1
    jne failure
    cmp byte [write_batch_limit],1
    jne failure
    cmp byte [bpb_valid],0
    jne failure
    cmp byte [media_changed],1
    jne failure
    cmp word [hw_transfer_sectors],8
    jne failure

    mov dx,passed_message
    mov ah,9
    int 21h
    mov ax,4c00h
    int 21h

batch_fixture:
    call clear_packet
    call set_buffer
    mov byte [packet+2],4
    mov word [packet+12h],2
    mov word [packet+14h],0
    mov word [total_sectors],2880
    mov word [sectors_per_track],18
    mov word [heads],2
    mov byte [format_override],0
    mov byte [disk_access_allowed],1
    mov byte [bpb_valid],1
    mov byte [media_changed],0
    mov byte [mock_change],1
    mov byte [max_read_batch],1
    mov byte [write_batch_limit],1
    mov word [hw_transfer_sectors],1
    mov word [mock_multi_write_calls],0
    mov byte [mock_write_fail],0
    mov word [mock_write_fail_lba],0ffffh
    mov word [mock_resets],0
    mov byte [retry_write],0
    mov word [hw_read_chunk_count],1
    mov word [mock_calls],0
    mov word [mock_multi_calls],0
    mov word [mock_log_count],0
    mov byte [mock_batch_fail],0
    mov word [mock_batch_fail_lba],0ffffh
    mov word [mock_fail_lba],0ffffh
    mov word [mock_shadow_lba],0ffffh
    mov byte [mock_skip_copy],0
    ret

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

passed_message: db 13,10,'TESTWRITE: PASS (36 actual-code RAM-only write-wrapper tests)',13,10,'$'
failed_test_message: db 13,10,'TESTWRITE: FAIL at test 0x','$'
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
test_buffer: times 19456 db 0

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
    inc word [mock_multi_calls]
    push dx
    mov dl,2
    call mock_record
    pop dx
    cmp byte [mock_batch_fail],0
    jne .fail
    cmp ax,[mock_batch_fail_lba]
    je .fail
    cmp byte [mock_skip_copy],0
    jne .good
    mov [mock_pattern_lba],ax
    mov [mock_pattern_remaining],cx
.next:
    mov ax,[mock_pattern_lba]
    mov cx,512
    cld
    rep stosb
    inc word [mock_pattern_lba]
    dec word [mock_pattern_remaining]
    jnz .next
.good:
    clc
    ret
.fail:
    ; Hardware failures may clobber every documented scratch register.
    mov ax,0beefh
    mov es,ax
    mov di,5678h
    mov cx,9abch
    mov dx,4321h
    mov al,0bh
    stc
    ret

; Record LBA,count,32-bitphysicalbuffer,type (read0/write1/multiple2).
mock_record:
    pushad
    mov bx,[mock_log_count]
    cmp bx,64
    jae .done
    imul bx,10
    mov [mock_log+bx],ax
    mov [mock_log+bx+2],cx
    movzx edx,dl
    mov [mock_log+bx+8],dx
    xor eax,eax
    mov ax,es
    shl eax,4
    movzx edx,di
    add eax,edx
    mov [mock_log+bx+4],eax
    inc word [mock_log_count]
.done:
    popad
    ret
mock_multi_calls: dw 0
mock_log_count: dw 0
mock_log: times 64*10 db 0
mock_batch_fail: db 0
mock_batch_fail_lba: dw 0ffffh
mock_skip_copy: db 0
mock_pattern_lba: dw 0
mock_pattern_remaining: dw 0

hw_rw_common:
    inc word [mock_multi_write_calls]
    mov cx,[hw_transfer_sectors]
    mov dl,1
    call mock_record
    push ax
    call wb_count_cx
    mov [mock_write_bytes],cx
    call wb_count_ax
    mov [mock_write_count],ax
    pop ax
    cmp byte [mock_write_fail],0
    jne .fail
    cmp ax,[mock_write_fail_lba]
    je .fail
    mov ax,0beefh
    mov es,ax
    mov di,5678h
    mov cx,9abch
    mov dx,4321h
    clc
    ret
.fail:
    mov ax,0beefh
    mov es,ax
    mov di,5678h
    mov cx,9abch
    mov dx,4321h
    mov al,0bh
    stc
    ret
fdc_reset:
    inc word [mock_resets]
    mov byte [max_read_batch],1
    clc
    ret
hw_transfer_sectors: dw 1
retry_write: db 0
retry_error: db 0
mock_multi_write_calls: dw 0
mock_write_bytes: dw 0
mock_write_count: dw 0
mock_write_fail: db 0
mock_write_fail_lba: dw 0ffffh
mock_resets: dw 0

hw_error: db 0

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
