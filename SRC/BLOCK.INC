; YEFDD - DOS 3.3+ block device interface (NASM, 16-bit, 80186+).
; Include this file first in a flat SYS image assembled with ORG 0.
; Original implementation; no code copied from PCMCIAFD.SYS.
;
; Hardware functions (all preserve DS=CS, SS:SP):
;   hw_init: ES:BX -> INIT packet; CF=error, AL=DOS device error.
;   hw_change: CF=error/AL=error, else AL=FF changed,0 unknown,1 same.
;   hw_media: read boot sector to sector_buffer, try 500 then 250 kbps.
;   hw_rw: AX=LBA, DL=0 read /1 write, ES:DI=normalized 512-byte buffer.
;          CF=error, AL=DOS error; all other registers may be clobbered.
;   hw_shutdown_motor: does not perform media writes.
; Root defines resident_all_end after all resident code/data.
;
; DOS request layout/attributes checked against Microsoft MS-DOS sources:
; https://github.com/microsoft/MS-DOS/blob/main/v4.0/src/INC/DEVSYM.INC
; https://github.com/microsoft/MS-DOS/blob/main/v2.0/source/DEVDRIV.txt
;
; One unit, assigned the next DOS drive letter. Supports FAT12 720K/1.44M
; media, read, write, write+readback verify, media change, open/close and
; removable query and DOS FORMAT/track IOCTL. Writes are synchronous.

driver_header:
    dd 0ffffffffh
    dw 028c0h                    ; block, own BPB, open/close + generic IOCTL
    dw strategy
    dw interrupt_entry
header_units:
    db 1
    db 'YEFDD6 '

; Private loader API, outside the 18-byte DOS device header.
; Raw offset12h: signature; raw offset16h: FAR cleanup entry offset.
; Cleanup preserves registers and incoming FLAGS except CF, which reports
; an outstanding Card Services resource. CF set means retain the image.
; YELOAD only accepts this exact API when embedding a SYS image.
    db 'YEFD'
    dw driver_release
    db 'E365'                   ; raw18h direct Intel82365 settings API
    dw exca_config              ; root direct-controller module owns this

; Read-only speed diagnostics descriptor, offsets relative to driver CS.
; raw1Eh SPD4,22h version,24h stats offset,26h bytes,28h policy offset.
; ABI2 adds2Ah delay-iteration word offset and2Ch bulk-pacing byte offset.
    db 'SPD4'
    dw 4
    dw speed_stats_start
    dw speed_stats_end-speed_stats_start
    dw motor_policy
    dw hw_delay_iterations
    dw bulk_delay_enabled
    dw max_read_batch
; Experimental read-only diagnostic marker, checked by MULTIRD.COM.
    db 'RDM1'
    dw 001ah
; Optional cache metadata; existing SPD4/RDM1 fields remain unchanged.
    db 'CAC1'                  ; raw36h
    dw cache_descriptor        ; raw3Ah, descriptor relative to driver CS
    db 'PRF1'                  ; raw3Ch final profile controls
    dw profile_descriptor       ; raw40h
    db 'STB1'                  ; raw42h stability diagnostics, ABI1
    dw stability_descriptor    ; raw46h; preceding APIs remain unchanged

driver_release:
    pushf
    pusha
    push ds
    push es
    push cs
    pop ds
    cld
    sti
    call hw_release
    jc .failed
    pop es
    pop ds
    popa
    popf
    clc
    retf
.failed:
    pop es
    pop ds
    popa
    popf
    stc
    retf

strategy:
    mov [cs:strategy_ptr],bx
    mov [cs:strategy_ptr+2],es
    retf

interrupt_entry:
    pushf
    cli
    pushad                      ; preserve high halves for 386 DOS clients
    push ds
    push es
    push fs
    push gs
    les bx,[cs:strategy_ptr]
    ; A nested request must not overwrite the active pointer or private
    ; stack. Reject it on the caller's stack, with the outer request intact.
    cmp byte [cs:motor_request_active],0
    jne .reject_nested
    cmp bx,0fffbh              ; status WORD must fit before any write
    ja .return_caller
    cmp byte [es:bx],5
    jb .return_caller
    mov [cs:request_ptr],bx
    mov [cs:request_ptr+2],es
    mov byte [cs:motor_request_active],1
    mov byte [cs:motor_activity],0
    mov byte [cs:request_valid],0
    inc dword [cs:stats_requests]
    mov [cs:caller_ss],ss
    mov [cs:caller_sp],sp
    mov ax,cs
    mov ss,ax
    mov sp,driver_stack_top
    mov ds,ax
    cld
    sti                         ; disk/timer work must permit interrupts
    les bx,[request_ptr]
    call block_check_packet
    jc block_error
    mov al,[es:bx+2]
    or al,al
    jz block_init
    cmp byte [es:bx+1],0
    jne block_bad_unit
    cmp al,1
    je block_media_check
    cmp al,2
    je block_build_bpb
    cmp al,4
    je block_read_write
    cmp al,8
    je block_read_write
    cmp al,9
    je block_read_write
    cmp al,0bh                  ; synchronous output flush
    je block_done
    cmp al,0dh                  ; open
    je block_open
    cmp al,0eh                  ; close
    je block_close
    cmp al,0fh                  ; removable: BUSY clear means removable
    je block_done
    cmp al,13h                  ; generic block IOCTL (DOS3.2+)
    je block_generic_ioctl
    cmp al,19h                  ; query generic IOCTL capability (DOS5+)
    je block_generic_ioctl
    cmp al,17h                  ; one physical/logical unit; no aliases
    je block_logical_map
    cmp al,18h
    je block_logical_map
    cmp al,1ah
    je block_diagnostic_read
    mov al,3                    ; unsupported command
    jmp block_error
.reject_nested:
    cmp bx,0fffbh
    ja .return_caller
    cmp byte [es:bx],5
    jb .return_caller
    mov word [es:bx+3],810ch   ; synchronous driver is already executing
.return_caller:
    pop gs
    pop fs
    pop es
    pop ds
    popad
    popf
    retf

; Check the entire request and command-specific fields before using them.
; DOS packets do not wrap a 64K segment. Optional volume/huge-LBA tails
; retain their existing individual checks. AL=5 on malformed input.
block_check_packet:
    movzx dx,byte [es:bx]
    cmp dx,13
    jb .bad
    mov ax,dx
    dec ax
    add ax,bx
    jc .bad
    mov al,[es:bx+2]
    cmp al,1ah
    ja .good                   ; dispatcher returns unknown-command
    xor ah,ah
    mov si,ax
    mov al,[packet_minimum+si]
    cmp dl,al
    jb .bad
.good:
    mov byte [request_valid],1
    clc
    ret
.bad:
    mov al,5
    stc
    ret
packet_minimum:
    db 23,15,22,13,22,13,13,13,22,22,13,13,13,13
    db 13,13,13,13,13,15,13,13,13,13,13,15,22

block_bad_unit:
    mov al,1
    jmp block_error
block_done:
    mov ax,0100h
    jmp block_finish
block_error:
    call cache_invalidate
    cmp al,0fh
    jne .status
    mov byte [max_read_batch],1
    mov byte [bpb_valid],0
    mov byte [media_changed],1
    mov byte [format_override],0
    ; 0Fh requires a volume pointer at +16h on normal read/write.
    ; DOS 7 issues 16h-byte packets. It would read past those packets
    ; and display unrelated memory as the expected volume. IOCTL has
    ; no such return field either. Preserve the latch and fail closed.
    les bx,[request_ptr]
    cmp byte [es:bx],26
    jb .not_ready
    cmp byte [es:bx+2],4
    je .status
    cmp byte [es:bx+2],8
    je .status
    cmp byte [es:bx+2],9
    je .status
.not_ready:
    mov al,2
.status:
    xor ah,ah
    or ax,08100h
block_finish:
    push ax
    test ax,8000h
    jz .idle
    ; Failed/aborted commands must not leave the motor running while DOS
    ; displays a critical-error dialog. A later request starts it normally.
    mov word [timer_idle],0
    call hw_motor_off_now
    jmp .motor_done
.idle:
    call hw_shutdown_motor
.motor_done:
    pop ax
    call stability_record
    les bx,[request_ptr]
    mov [es:bx+3],ax
    cli
    mov byte [motor_request_active],0
    mov ax,[caller_ss]
    mov bx,[caller_sp]
    mov ss,ax
    mov sp,bx
    pop gs
    pop fs
    pop es
    pop ds
    popad
    popf
    retf

block_init:
    ; Save input command line before request+12h becomes BPB array pointer.
    mov ax,[es:bx+12h]
    mov [init_config_ptr],ax
    mov ax,[es:bx+14h]
    mov [init_config_ptr+2],ax
    mov al,[es:bx+16h]
    mov [dos_drive],al
    cmp al,25
    ja .bad_letter
    call profile_validate_options
    jnc .profile_options_valid
    mov al,0ch
    jmp .failed
.profile_options_valid:
    call hw_init
    jc .failed
    les bx,[request_ptr]
    mov byte [es:bx+0dh],1
    mov word [es:bx+0eh],resident_all_end
    mov [es:bx+10h],cs
    mov word [es:bx+12h],bpb_array
    mov [es:bx+14h],cs
    mov byte [header_units],1
    mov byte [bpb_valid],0       ; allow installation with no disk inserted
    mov byte [media_changed],0
    mov al,[dos_drive]
    add al,'A'
    mov [installed_letter],al
    mov dx,installed_message
    call block_init_print      ; BIOS output cannot trigger DOS INT24 Abort
    jmp block_done
.bad_letter:
    mov al,0ch
.failed:
    mov [last_error],al
    les bx,[request_ptr]
    mov byte [es:bx+0dh],0
    mov byte [header_units],0
    mov word [es:bx+0eh],0
    mov [es:bx+10h],cs
    mov dx,failed_message
    call block_init_print
    mov al,[last_error]
    jmp block_error

; INIT-only diagnostic output. Avoid DOS output after a Card Services
; callback has been registered: redirected stdout can raise INT24 Abort
; and otherwise free callback memory before cleanup has run.
block_init_print:
    push ds
    push cs
    pop ds
    mov si,dx
.next:
    lodsb
    cmp al,'$'
    je .done
    mov ah,0eh
    xor bx,bx
    mov bl,7
    push si
    push ds
    int 10h
    pop ds
    pop si
    jmp .next
.done:
    pop ds
    ret

block_media_check:
    cmp byte [format_override],0
    je .ordinary
    cmp byte [io_format_started],0
    je .format_same
    call hw_change
    jc block_error
    cmp al,0ffh
    je .changed
    les bx,[request_ptr]
.format_same:
    mov byte [es:bx+0eh],1     ; FORMAT's declared fake BPB stays in force
    jmp block_done
.ordinary:
    call hw_change
    jc block_error
    mov dl,al
    cmp byte [bpb_valid],0
    je .changed
    les bx,[request_ptr]
    mov al,[es:bx+0dh]
    cmp al,[current_bpb+10]
    jne .changed
    cmp dl,0ffh
    jne .return
.changed:
    call cache_invalidate
    mov byte [max_read_batch],1
    mov byte [bpb_valid],0
    mov byte [media_changed],1
    mov byte [format_override],0
    ; Check presence while still handling MEDIA CHECK. A real step
    ; acknowledges the physical latch, never the software change latch.
    ; An empty drive leaves DIR high and must fail here, before DOS
    ; takes its BUILD BPB error path. Preserve the changed indication.
    les bx,[request_ptr]
    mov byte [es:bx+0eh],0ffh
    call fdc_clear_change
    jc block_error
    mov dl,0ffh
.return:
    les bx,[request_ptr]
    mov [es:bx+0eh],dl
    cmp dl,0ffh
    jne block_done
    ; DOS 3+ can use the previous volume label in a disk-change prompt.
    cmp byte [es:bx],19
    jb block_done
    mov word [es:bx+0fh],volume_label
    mov [es:bx+11h],cs
    jmp block_done

block_build_bpb:
    cmp byte [format_override],0
    jne .return_pointer
    call block_read_bpb
    jc block_error
.return_pointer:
    les bx,[request_ptr]
    mov word [es:bx+12h],current_bpb
    mov [es:bx+14h],cs
    jmp block_done

block_open:
    cmp word [open_count],0ffffh
    je block_done
    inc word [open_count]
    jmp block_done
block_close:
    cmp word [open_count],0
    je block_done
    dec word [open_count]
    jmp block_done

block_read_write:
    cmp al,4
    je .cache_read
    call cache_invalidate      ; every write8/9 attempt, even if rejected
.cache_read:
    ; Counters distinguish DOS request shape from physical transfer work.
    cmp al,4
    jne .count_write
    inc dword [stats_read_requests]
    jmp .count_sectors
.count_write:
    inc dword [stats_write_requests]
    cmp al,9
    jne .count_sectors
    inc dword [stats_verify_requests]
.count_sectors:
    push eax
    movzx eax,word [es:bx+12h]
    add [stats_requested_sectors],eax
    pop eax
    ; Save all request arguments before a hardware routine can clobber them.
    mov [rw_command],al
    mov ax,[es:bx+12h]
    mov [rw_remaining],ax
    mov word [rw_completed],0
    mov word [es:bx+12h],0
    or ax,ax
    jz block_done
    mov ax,[es:bx+14h]
    cmp ax,0ffffh
    jne .lba_ok
    ; Accept the DOS 3.31 huge-sector form only when the packet contains it.
    cmp byte [es:bx],30
    jb .bad_sector
    cmp word [es:bx+1ch],0
    jne .bad_sector
    mov ax,[es:bx+1ah]
.lba_ok:
    mov [rw_lba],ax
.hma_normalize_patch:
    call hma_block_normalize
    jc .io_error
    times 24-($-.hma_normalize_patch) db 90h
    cmp byte [format_override],0
    jne .check_bounds          ; formatter explicitly installed a fake BPB
    cmp byte [disk_access_allowed],0
    je .not_ready
    ; Never write cached filesystem sectors onto a disk swapped after the
    ; last DOS media check. A change stays latched until BUILD BPB succeeds.
    cmp byte [media_changed],0
    jne .changed
    call hw_change
    jc .io_error
    cmp al,0ffh
    jne .check_bpb
    cmp byte [bpb_valid],0
    jne .changed
.check_bpb:
    cmp byte [bpb_valid],0
    jne .check_bounds
    cmp byte [rw_command],4
    jne .changed                ; writes need a BPB validated by DOS first
    call block_read_bpb
    jc .io_error
.check_bounds:
    mov ax,[rw_lba]
    cmp ax,[total_sectors]
    jae .bad_sector
    add ax,[rw_remaining]
    jc .bad_sector
    cmp ax,[total_sectors]
    ja .bad_sector
.next_sector:
    ; Recheck before every chunk, including single-sector WRITE VERIFY.
    ; Never let a seek clear a new change latch and then write stale data.
    call hw_change
    jc .io_error
    cmp al,0ffh
    je .changed
    mov ax,[rw_segment]
    mov es,ax
    mov di,[rw_offset]
    mov ax,[rw_lba]
    xor dx,dx
    cmp byte [rw_command],4
    je .transfer
    inc dl
.transfer:
    cmp byte [rw_command],4
    jne .single_transfer
    mov cx,[rw_remaining]
    call hw_read_chunk
    jmp .transfer_return
.single_transfer:
    call wb_block_write_hook
.transfer_return:
    jc .io_error
    cmp byte [rw_command],9
    jne .sector_ok
    ; Write-with-verify means read back and compare, not a write alias.
    push cs
    pop es
    mov di,verify_buffer
    mov ax,[rw_lba]
    xor dx,dx
    call hw_rw
    jc .io_error
    push ds
    mov ax,[rw_segment]
    mov ds,ax
    mov si,[cs:rw_offset]
    push cs
    pop es
    mov di,verify_buffer
    mov cx,256
    cld
    repe cmpsw
    pop ds
    jne .verify_error
.sector_ok:
    mov ax,[hw_read_chunk_count]
    add [rw_completed],ax
    add [rw_lba],ax
    ; The full request span was checked before the first transfer.
.hma_advance_patch:
    call hma_block_advance
    times 5-($-.hma_advance_patch) db 90h
    sub [rw_remaining],ax
    jnz .next_sector
    les bx,[request_ptr]
    mov ax,[rw_completed]
    mov [es:bx+12h],ax
    jmp block_done
.verify_error:
    mov al,0ah                  ; write fault
    jmp .io_error
.bad_sector:
    mov al,8                    ; sector not found; nothing transferred
    jmp .io_error
.changed:
    mov al,0fh                  ; invalid disk change
    jmp .io_error
.not_ready:
    mov al,2
.io_error:
    mov [last_error],al
    les bx,[request_ptr]
    cmp al,0fh
    jne .count
    mov byte [bpb_valid],0
    mov byte [media_changed],1
    cmp byte [es:bx],26
    jb .count
    mov word [es:bx+16h],volume_label
    mov [es:bx+18h],cs
.count:
    mov ax,[rw_completed]
    mov [es:bx+12h],ax
    mov al,[last_error]
    jmp block_error

%include "MULTIREAD.INC"

; Read/validate a boot BPB before publishing any changed geometry to DOS.
; Strictly accepts ordinary FAT12 80-cylinder double-sided 720K/1.44M
; layouts. Nonstandard BPBs are refused before filesystem writes occur.
block_read_bpb:
    call cache_invalidate
    ; Failed format/rate probing must not silently change the last known
    ; geometry. Leave it invalid until a full BPB has been accepted.
    push word [total_sectors]
    push word [sectors_per_track]
    push word [heads]
    mov byte [bpb_valid],0
    call hw_media
    jc .error_restore
    call block_validate_bpb
    jc .error_restore
    add sp,6
    push cs
    pop es
    mov si,sector_buffer+11
    mov di,current_bpb
    mov cx,17                    ; DOS 3.2's small BPB is sufficient
    cld
    rep movsb
    ; Some older floppy boot sectors have code in the later extended-BPB
    ; fields. This is an unpartitioned disk, so synthesize those as zero.
    xor ax,ax
    stosw
    stosw
    stosw
    stosw
    mov ax,[current_bpb+8]
    mov [total_sectors],ax
    mov ax,[current_bpb+13]
    mov [sectors_per_track],ax
    mov ax,[current_bpb+15]
    mov [heads],ax
    ; Preserve a stable, ASCIIZ label for removable-media error prompts.
    mov si,default_label
    cmp byte [sector_buffer+38],29h
    jne .copy_label
    mov si,sector_buffer+43
.copy_label:
    mov di,volume_label
    mov cx,11
    rep movsb
    mov byte [volume_label+11],0
    mov byte [bpb_valid],1
    mov byte [media_changed],0
    mov byte [io_format_started],0
    call profile_apply_valid_media
    clc
    ret
.error_restore:
    pop word [heads]
    pop word [sectors_per_track]
    pop word [total_sectors]
    stc
    ret

block_validate_bpb:
    cmp word [sector_buffer+11],512
    jne .invalid
    cmp word [sector_buffer+14],1
    jne .invalid
    cmp byte [sector_buffer+16],2
    jne .invalid
    cmp word [sector_buffer+26],2
    jne .invalid
    cmp word [sector_buffer+19],2880
    je .hd
    cmp word [sector_buffer+19],1440
    jne .invalid
    cmp byte [sector_buffer+13],2
    jne .invalid
    cmp word [sector_buffer+17],112
    jne .invalid
    cmp byte [sector_buffer+21],0f9h
    jne .invalid
    cmp word [sector_buffer+22],3
    jne .invalid
    cmp word [sector_buffer+24],9
    jne .invalid
    clc
    ret
.hd:
    cmp byte [sector_buffer+13],1
    jne .invalid
    cmp word [sector_buffer+17],224
    jne .invalid
    cmp byte [sector_buffer+21],0f0h
    jne .invalid
    cmp word [sector_buffer+22],9
    jne .invalid
    cmp word [sector_buffer+24],18
    jne .invalid
    clc
    ret
.invalid:
    mov byte [bpb_valid],0
    mov al,7                    ; unknown media
    stc
    ret

%include "IOCTL.INC"

; ABI v2: packed DWORD counters in descriptor order. Unsigned modulo2^32.
align 4
speed_stats_start:
stats_requests:             dd 0
stats_read_requests:        dd 0
stats_write_requests:       dd 0
stats_verify_requests:      dd 0
stats_requested_sectors:    dd 0
stats_read_attempts:        dd 0
stats_write_attempts:       dd 0
stats_transfer_success:     dd 0
stats_transfer_failures:    dd 0
stats_retry_resets:         dd 0
stats_resets:               dd 0
stats_seeks:                dd 0
stats_recalibrations:       dd 0
stats_motor_starts:         dd 0
stats_motor_stops:          dd 0
stats_motor_wait_ticks:     dd 0
stats_io_delay_calls:       dd 0
stats_wait_polls:           dd 0
stats_false_ready:          dd 0
stats_io_delay_ticks:       dd 0
stats_transfer_ticks:       dd 0
stats_buffer_ticks:         dd 0
speed_stats_end:
;0 reproduces the prior immediate-off policy;1 uses a54-tick idle hold.
; Change only while the driver is idle. It does not change I/O timings.
motor_policy:               db 1
motor_request_active:       db 0
motor_activity:             db 0 ; physical motor/seek work in this request
request_valid:              db 0 ; permits bounded trace-tail inspection
; Initial hardware timing remains identical to the working driver.
align 2
hw_delay_iterations:        dw 512
bulk_delay_enabled:         db 1
max_read_batch:             db 1 ; opt-in only after MULTIRD comparison passes

align 2
request_ptr:       dd 0
strategy_ptr:      dd 0
init_config_ptr:   dd 0
caller_ss:         dw 0
caller_sp:         dw 0
open_count:        dw 0
dos_drive:         db 0
bpb_valid:         db 0
media_changed:     db 0
last_error:        db 0
rw_command:        db 0
rw_lba:            dw 0
rw_remaining:      dw 0
rw_completed:      dw 0
rw_segment:        dw 0
rw_offset:         dw 0
total_sectors:     dw 2880
sectors_per_track: dw 18
heads:             dw 2

bpb_array:         dw current_bpb
current_bpb:
    dw 512
    db 1
    dw 1
    db 2
    dw 224
    dw 2880
    db 0f0h
    dw 9
    dw 18
    dw 2
    dd 0
    dd 0

default_label: db 'NO NAME    '
volume_label:  db 'NO NAME    ',0
installed_message: db 13,10,'YEFDD6 RC3: Y-E DATA external floppy installed as '
installed_letter: db '?',':',13,10,'$'
failed_message: db 13,10,'YEFDD6: installation failed; no drive added.',13,10,'$'

align 2
sector_buffer: times 512 db 0
verify_buffer: times 512 db 0
align 2
driver_stack: times 2048 db 0
driver_stack_top:
