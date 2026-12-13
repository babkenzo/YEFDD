; SPDCFG.COM -- resident YEFDD SPD4 ABI2/3 statistics/policy control.
; Build: nasm -f bin spdcfg.asm -o SPDCFG.COM
; Genuine386 real-mode COM. No driver entry calls, I/O ports or disk I/O.
; Only descriptor-exported statistics/policy bytes are writable.
; All modifications and the snapshot use one short PUSHF/CLI/POPF block.
; No DOS/BIOS call occurs with interrupts excluded by this utility.
bits 16
cpu 386
org 100h

%define ABI_CLASSIC 2
%define ABI_BATCH 3
%define COUNTER_COUNT 22
%define STATS_BYTES (COUNTER_COUNT*4)
%define IMAGE_LIMIT 7000h       ; exclusive maximum resident SYS offset
%define FIRST_DATA 2eh         ; end of the complete SPD4 ABI2/3 descriptor
%define SET_MOTOR 1
%define SET_DELAY 2
%define SET_BULK 4
%define SET_BATCH 16
%define RESET_STATS 8
%define SET_WRITE 32
%define SET_CACHE 64
%define SET_CAP 128

%ifdef SPDCFG_TEST_ENTRY
    jmp SPDCFG_TEST_ENTRY
%else
    jmp start
%endif

start:
    cli
    mov ax,cs
    mov ss,ax
    mov sp,stack_top
    mov ds,ax
    mov es,ax
    cld
    sti
    call parse_arguments
    jc usage_error
    call find_driver
    jc discovery_error
    call validate_driver
    jc abi_error
    call apply_and_snapshot
    call report
    mov ax,4c00h
    int 21h

; Parse only private copies of the bounded PSP command tail. Nothing is
; written outside this process until discovery and all validation succeed.
parse_arguments:
    push cs
    pop es
    xor cx,cx
    mov cl,[80h]
    cmp cx,127
    ja .bad
    mov si,81h
    mov di,tail_copy
    cld
    rep movsb
    mov byte [di],0
    mov si,tail_copy
.next:
    call skip_spaces
    cmp byte [si],0
    je .good
    mov di,token
    xor cx,cx
.token:
    mov al,[si]
    cmp al,0
    je .token_end
    cmp al,' '
    je .token_end
    cmp al,9
    je .token_end
    cmp cx,12
    jae .bad
    cmp al,'a'
    jb .upper_done
    cmp al,'z'
    ja .upper_done
    sub al,'a'-'A'
.upper_done:
    stosb
    inc si
    inc cx
    jmp .token
.token_end:
    mov byte [di],0
    cmp byte [token],'/'
    jne .bad
    cmp word [token+1],'R' | ('E' << 8)
    je .reset                  ; /R:n reaches the batch option below
    cmp cx,5
    jne .not_mode
    cmp dword [token+1],'SAFE'
    je .safe
    cmp dword [token+1],'FAST'
    je .fast
.not_mode:
    cmp cx,7
    jb .not_cap
    cmp dword [token+1],'CAP:'
    je .capacity
.not_cap:
    cmp cx,6
    jne .not_short_cap
    cmp dword [token+1],'CAP:'
    je .capacity
.not_short_cap:
    cmp cx,4
    jb .bad
    cmp byte [token+2],':'
    jne .bad
    cmp byte [token+1],'M'
    je .motor
    cmp byte [token+1],'D'
    je .delay
    cmp byte [token+1],'B'
    je .bulk
    cmp byte [token+1],'R'
    je .read_batch
    cmp byte [token+1],'W'
    je .write_batch
    cmp byte [token+1],'C'
    je .cache_policy
    jmp .bad
.reset:
    cmp cx,6
    jne .bad
    cmp word [token+2],'E' | ('S' << 8)
    jne .bad
    cmp word [token+4],'E' | ('T' << 8)
    jne .bad
    test byte [change_flags],RESET_STATS
    jnz .bad
    or byte [change_flags],RESET_STATS
    jmp .next
.motor:
    cmp cx,4
    jne .bad
    mov al,[token+3]
    sub al,'0'
    cmp al,1
    ja .bad
    test byte [change_flags],SET_MOTOR
    jnz .bad
    mov [new_motor],al
    or byte [change_flags],SET_MOTOR
    jmp .next
.bulk:
    cmp cx,4
    jne .bad
    mov al,[token+3]
    sub al,'0'
    cmp al,1
    ja .bad
    test byte [change_flags],SET_BULK
    jnz .bad
    mov [new_bulk],al
    or byte [change_flags],SET_BULK
    jmp .next
.delay:
    cmp cx,6
    ja .bad
    test byte [change_flags],SET_DELAY
    jnz .bad
    call parse_decimal
    jc .bad
    cmp bx,32
    je .delay_ok
    cmp bx,128
    je .delay_ok
    cmp bx,512
    jne .bad
.delay_ok:
    mov [new_delay],bx
    or byte [change_flags],SET_DELAY
    jmp .next
.read_batch:
    cmp cx,5
    ja .bad
    test byte [change_flags],SET_BATCH
    jnz .bad
    call parse_decimal
    jc .bad
    cmp bx,1
    je .batch_ok
    cmp bx,2
    je .batch_ok
    cmp bx,4
    je .batch_ok
    cmp bx,8
    je .batch_ok
    cmp bx,18
    jne .bad
.batch_ok:
    mov [new_batch],bl
    or byte [change_flags],SET_BATCH
    jmp .next
.write_batch:
    cmp cx,4
    jne .bad
    test byte [change_flags],SET_WRITE
    jnz .bad
    mov al,[token+3]
    sub al,'0'
    cmp al,1
    je .write_ok
    cmp al,2
    je .write_ok
    cmp al,4
    je .write_ok
    cmp al,8
    jne .bad
.write_ok:
    mov [new_write],al
    or byte [change_flags],SET_WRITE
    jmp .next
.cache_policy:
    cmp cx,4
    jne .bad
    test byte [change_flags],SET_CACHE
    jnz .bad
    mov al,[token+3]
    sub al,'0'
    cmp al,1
    ja .bad
    mov [new_cache],al
    or byte [change_flags],SET_CACHE
    jmp .next
.capacity:
    cmp cx,6
    je .cap9
    cmp cx,7
    jne .bad
    cmp word [token+5],'18'
    jne .bad
    mov al,18
    jmp .cap_ok
.cap9:
    cmp byte [token+5],'9'
    jne .bad
    mov al,9
.cap_ok:
    test byte [change_flags],SET_CAP
    jnz .bad
    mov [new_cap],al
    or byte [change_flags],SET_CAP
    jmp .next
.safe:
    mov al,1
    jmp .mode
.fast:
    mov al,2
.mode:
    cmp byte [profile_mode],0
    jne .bad
    mov [profile_mode],al
    jmp .next
.bad:
    stc
    ret
.good:
    cmp byte [profile_mode],0
    je .done
    test byte [change_flags],0f7h ; modes may combine only with /RESET
    jnz .bad
    or byte [change_flags],0f7h
    mov byte [new_motor],1
    mov word [new_delay],512
    mov byte [new_bulk],1
    mov byte [new_batch],1
    mov byte [new_write],1
    mov byte [new_cache],0
    mov byte [new_cap],1
    cmp byte [profile_mode],1
    je .done
    mov byte [new_batch],18
    mov byte [new_write],8
    mov byte [new_cache],1
    mov byte [new_cap],18
.done:
    clc
    ret
; CX=token length, BX=unsigned decimal after the option colon.
parse_decimal:
    push si
    mov si,token+3
    sub cx,3
    xor bx,bx
.digit:
    mov al,[si]
    sub al,'0'
    cmp al,9
    ja .bad
    xor ah,ah
    imul bx,bx,10
    add bx,ax
    inc si
    loop .digit
    pop si
    clc
    ret
.bad:
    pop si
    stc
    ret
skip_spaces:
    cmp byte [si],' '
    je .skip
    cmp byte [si],9
    jne .done
.skip:
    inc si
    jmp skip_spaces
.done:
    ret

; Follow only the bounded DOS device-header chain. The candidate is not
; accessed as an SPD4 descriptor until traversal proves exactly one match.
; discovery_reason:1 absent,2 malformed/cyclic chain,3 multiple YEFDDs.
find_driver:
    mov byte [discovery_reason],2
    mov byte [candidate_count],0
    mov ah,52h
    int 21h
    push cs
    pop ds
    mov ax,es
    or ax,bx
    jz .bad
    cmp bx,0ffcah
    ja .bad
    test word [es:bx+26h],8000h
    jz .bad
    cmp word [es:bx+2ch],554eh
    jne .bad
    cmp word [es:bx+2eh],204ch
    jne .bad
    mov di,bx
    add di,22h
    mov bp,128
.next:
    cmp di,0ffeeh
    ja .bad
    mov ax,es
    or ax,di
    jz .bad
    cmp word [es:di+0bh],4559h       ; YE
    jne .follow
    cmp word [es:di+0dh],4446h       ; FD
    jne .follow
    cmp byte [es:di+0fh],'D'
    jne .follow
    cmp byte [es:di+11h],' '
    jne .follow
    inc byte [candidate_count]
    cmp byte [candidate_count],1
    jne .duplicate
    mov [header_offset],di
    mov [driver_segment],es
.follow:
    cmp word [es:di],0ffffh
    je .end
    les di,[es:di]
    dec bp
    jnz .next
.bad:
    stc
    ret
.duplicate:
    mov byte [discovery_reason],3
    stc
    ret
.end:
    cmp byte [candidate_count],1
    je .good
    mov byte [discovery_reason],1
    stc
    ret
.good:
    clc
    ret

; ABI2 data and code pointers are all relative to the driver's segment.
; This utility accepts only a raw-offset-zero YEFDD block header and the
; exact known version/length. ABI3 also requires RDM1/001Ah metadata.
; All access ends before IMAGE_LIMIT; /R is refused for ABI2.
validate_driver:
    mov byte [validation_reason],0
    mov word [range_count],0
    mov byte [has_cache],0
    mov byte [has_profile],0
    cmp word [header_offset],0
    jne .bad
    mov ax,[driver_segment]
    or ax,ax
    jz .bad
    mov es,ax
    cmp word [es:4],28c0h
    jne .bad
    cmp byte [es:0ah],1
    jne .bad
    cmp dword [es:12h],'YEFD'
    jne .bad
    cmp dword [es:18h],'E365'
    jne .bad
    cmp dword [es:1eh],'SPD4'
    jne .bad
    mov word [header_end],2eh
    mov byte [abi_version],2
    cmp word [es:22h],2
    je .header_ready
    cmp word [es:22h],3
    je .extended_header
    cmp word [es:22h],4
    jne .bad
.extended_header:
    cmp dword [es:30h],'RDM1'
    jne .bad
    cmp word [es:34h],1ah
    jne .bad
    mov al,[es:22h]
    mov [abi_version],al
    mov word [header_end],36h
    cmp dword [es:36h],'CAC1'
    jne .no_cache_header
    mov byte [has_cache],1
    mov word [header_end],3ch
.no_cache_header:
    cmp dword [es:3ch],'PRF1'
    jne .header_ready
    cmp byte [has_cache],1
    jne .bad
    mov byte [has_profile],1
    mov word [header_end],42h
.header_ready:
    cmp word [es:26h],STATS_BYTES
    jne .bad
    mov ax,[es:1ch]
    mov [config_offset],ax
    mov dx,8
    call add_range
    jc .bad
    mov ax,[es:24h]
    mov [stats_offset],ax
    mov dx,STATS_BYTES
    call add_range
    jc .bad
    mov ax,[es:28h]
    mov [motor_offset],ax
    mov dx,1
    call add_range
    jc .bad
    mov ax,[es:2ah]
    mov [delay_offset],ax
    mov dx,2
    call add_range
    jc .bad
    mov ax,[es:2ch]
    mov [bulk_offset],ax
    mov dx,1
    call add_range
    jc .bad
    mov word [read_batch_offset],0
    cmp byte [abi_version],3
    jb .no_batch
    mov ax,[es:2eh]
    mov [read_batch_offset],ax
    mov dx,1
    call add_range
    jc .bad
.no_batch:
    test byte [change_flags],SET_BATCH
    jz .extensions
    cmp byte [abi_version],3
    jb .bad
.extensions:
    cmp byte [has_cache],1
    jne .profile
    mov bx,[es:3ah]
    mov ax,bx
    mov [cache_descriptor_offset],ax
    mov dx,1eh
    call add_range
    jc .bad
    cmp dword [es:bx],'CACH'
    jne .bad
    cmp word [es:bx+4],1
    jne .bad
    cmp word [es:bx+6],1eh
    jne .bad
    cmp word [es:bx+14h],32
    jne .bad
    cmp word [es:bx+1ch],18*512
    jne .bad
%macro CACHE_RANGE 3
    mov ax,[es:bx+%1]
    mov [%2],ax
    mov dx,%3
    call add_range
    jc .bad
%endmacro
    CACHE_RANGE 8,cache_policy_offset,1
    CACHE_RANGE 0ah,cache_cap_offset,1
    CACHE_RANGE 0ch,cache_valid_offset,1
    CACHE_RANGE 0eh,cache_lba_offset,2
    CACHE_RANGE 10h,cache_spt_offset,2
    CACHE_RANGE 12h,cache_stats_offset,32
    CACHE_RANGE 16h,cache_buffer_offset,18*512
    CACHE_RANGE 18h,cache_before_offset,16
    CACHE_RANGE 1ah,cache_after_offset,16
%unmacro CACHE_RANGE 3
    mov ax,[cache_before_offset]
    add ax,16
    cmp ax,[cache_buffer_offset]
    jne .bad
    add ax,18*512
    cmp ax,[cache_after_offset]
    jne .bad
.profile:
    cmp byte [has_profile],1
    jne .controls
    mov bx,[es:40h]
    mov ax,bx
    mov [profile_descriptor_offset],ax
    mov dx,1ch
    call add_range
    jc .bad
    cmp dword [es:bx],'PROF'
    jne .bad
    cmp word [es:bx+4],1
    jne .bad
    cmp word [es:bx+6],1ch
    jne .bad
    mov ax,[config_offset]
    add ax,3
    cmp ax,[es:bx+8]
    jne .bad
    mov [options_offset],ax
%macro PROFILE_RANGE 3
    mov ax,[es:bx+%1]
    mov [%2],ax
    mov dx,%3
    call add_range
    jc .bad
%endmacro
    PROFILE_RANGE 0ah,quarantine_offset,1
    PROFILE_RANGE 0ch,write_offset,1
    PROFILE_RANGE 12h,controller_offset,1
    cmp word [es:bx+16h],16
    jne .bad
    PROFILE_RANGE 14h,write_stats_offset,16
%unmacro PROFILE_RANGE 3
    mov ax,[es:bx+0eh]
    cmp ax,[cache_policy_offset]
    jne .bad
    mov ax,[es:bx+10h]
    cmp ax,[cache_cap_offset]
    jne .bad
    mov ax,[es:bx+18h]
    cmp ax,[cache_stats_offset]
    jne .bad
    cmp word [es:bx+1ah],32
    jne .bad
.controls:
    test byte [change_flags],SET_WRITE|SET_CACHE|SET_CAP
    jnz .need_profile
    cmp byte [profile_mode],0
    je .latch
.need_profile:
    cmp byte [has_profile],1
    jne .bad
    cmp byte [profile_mode],2
    jne .latch
    jmp .code                 ; explicit selection requires PRF1 metadata
.latch:
    cmp byte [has_profile],1
    jne .code
    mov bx,[options_offset]
    test byte [es:bx],1
    jnz .conservative
    mov bx,[quarantine_offset]
    cmp byte [es:bx],0
    je .code
.conservative:
    mov byte [validation_reason],1
    test byte [change_flags],SET_BATCH
    jz .latch_write
    cmp byte [new_batch],1
    jne .bad
.latch_write:
    test byte [change_flags],SET_WRITE
    jz .latch_cache
    cmp byte [new_write],1
    jne .bad
.latch_cache:
    test byte [change_flags],SET_CACHE
    jz .latch_cap
    cmp byte [new_cache],0
    jne .bad
.latch_cap:
    test byte [change_flags],SET_CAP
    jz .latch_delay
    cmp byte [new_cap],1
    jne .bad
.latch_delay:
    test byte [change_flags],SET_DELAY
    jz .latch_bulk
    cmp word [new_delay],512
    jne .bad
.latch_bulk:
    test byte [change_flags],SET_BULK
    jz .code
    cmp byte [new_bulk],1
    jne .bad
.code:
    cmp byte [profile_mode],2
    jne .code_ready
    mov bx,[controller_offset]
    cmp byte [es:bx],1
    je .code_ready
    mov byte [new_cache],0      ; generic FAST avoids speculative media reads
.code_ready:
    mov byte [validation_reason],0
    mov ax,[es:6]
    call validate_code
    jc .bad
    mov ax,[es:8]
    call validate_code
    jc .bad
    mov ax,[es:16h]
    call validate_code
    jc .bad
    clc
    ret
.bad:
    stc
    ret

; Each exported region is bounded and disjoint. Intentional PROF aliases
; into config/cache are checked for exact equality rather than added twice.
; Preserves AX/BX/DX and all other registers; only CF reports validation.
add_range:
    push bx
    push cx
    push si
    push di
    cmp ax,[header_end]
    jb .bad
    or dx,dx
    jz .bad
    mov bx,ax
    add bx,dx
    jc .bad
    cmp bx,IMAGE_LIMIT
    ja .bad
    cmp word [range_count],32
    jae .bad
    mov cx,[range_count]
    mov si,range_table
.scan:
    jcxz .insert
    cmp ax,[si+2]
    jae .next
    cmp bx,[si]
    jbe .next
    jmp .bad
.next:
    add si,4
    loop .scan
.insert:
    mov [si],ax
    mov [si+2],bx
    inc word [range_count]
    pop di
    pop si
    pop cx
    pop bx
    clc
    ret
.bad:
    pop di
    pop si
    pop cx
    pop bx
    stc
    ret
validate_code:
    cmp ax,[header_end]
    jb .bad
    cmp ax,IMAGE_LIMIT
    jae .bad
    mov cx,[range_count]
    mov si,range_table
.scan:
    jcxz .good
    cmp ax,[si]
    jb .next
    cmp ax,[si+2]
    jb .bad
.next:
    add si,4
    loop .scan
.good:
    clc
    ret
.bad:
    stc
    ret

; A short atomic update/snapshot of only known exported variables.
; PUSHF/POPF preserve IF and DF. No DOS, BIOS, driver call or port access.
apply_and_snapshot:
    mov ax,[driver_segment]
    mov es,ax
    pushf
    cli
    cld
    test byte [change_flags],SET_MOTOR
    jz .delay
    mov bx,[motor_offset]
    mov al,[new_motor]
    mov [es:bx],al
.delay:
    test byte [change_flags],SET_DELAY
    jz .bulk
    mov bx,[delay_offset]
    mov ax,[new_delay]
    mov [es:bx],ax
.bulk:
    test byte [change_flags],SET_BULK
    jz .batch
    mov bx,[bulk_offset]
    mov al,[new_bulk]
    mov [es:bx],al
.batch:
    test byte [change_flags],SET_BATCH
    jz .extended
    mov bx,[read_batch_offset]
    mov al,[new_batch]
    mov [es:bx],al
.extended:
    cmp byte [has_profile],1
    jne .reset
    test byte [change_flags],SET_WRITE
    jz .cache_policy
    mov bx,[write_offset]
    mov al,[new_write]
    mov [es:bx],al
.cache_policy:
    test byte [change_flags],SET_CACHE
    jz .capacity
    mov bx,[cache_policy_offset]
    mov al,[new_cache]
    mov [es:bx],al
.capacity:
    test byte [change_flags],SET_CAP
    jz .profile_mode
    mov bx,[cache_cap_offset]
    mov al,[new_cap]
    mov [es:bx],al
.profile_mode:
    cmp byte [profile_mode],0
    je .invalidate_cache
    mov bx,[options_offset]
    cmp byte [profile_mode],1
    jne .fast_mode
    or byte [es:bx],1
    jmp .quarantine
.fast_mode:
    and byte [es:bx],0feh
    cmp byte [abi_version],4
    jb .quarantine
    or byte [es:bx],2          ; keep selection through BPB refresh
.quarantine:
    mov bx,[quarantine_offset]
    mov byte [es:bx],0
.invalidate_cache:
    test byte [change_flags],0f7h
    jz .reset
    mov bx,[cache_valid_offset]
    mov byte [es:bx],0
.reset:
    test byte [change_flags],RESET_STATS
    jz .snapshot
    mov di,[stats_offset]
    xor eax,eax
    mov cx,COUNTER_COUNT
    rep stosd
    cmp byte [has_profile],1
    jne .snapshot
    mov di,[write_stats_offset]
    mov cx,4
    rep stosd
    mov di,[cache_stats_offset]
    mov cx,8
    rep stosd
.snapshot:
    mov si,[stats_offset]
    mov di,stats_snapshot
    mov cx,COUNTER_COUNT
.copy:
    mov eax,[es:si]
    mov [di],eax
    add si,4
    add di,4
    loop .copy
    mov bx,[motor_offset]
    mov al,[es:bx]
    mov [snapshot_motor],al
    mov bx,[delay_offset]
    mov ax,[es:bx]
    mov [snapshot_delay],ax
    mov bx,[bulk_offset]
    mov al,[es:bx]
    mov [snapshot_bulk],al
    mov byte [snapshot_batch],0
    cmp byte [abi_version],ABI_BATCH
    jb .done
    mov bx,[read_batch_offset]
    mov al,[es:bx]
    mov [snapshot_batch],al
.done:
    cmp byte [has_profile],1
    jne .snapshot_done
%macro SNAP_BYTE 2
    mov bx,[%1]
    mov al,[es:bx]
    mov [%2],al
%endmacro
    SNAP_BYTE write_offset,snapshot_write
    SNAP_BYTE cache_policy_offset,snapshot_cache
    SNAP_BYTE cache_cap_offset,snapshot_cap
    SNAP_BYTE cache_valid_offset,snapshot_valid
    SNAP_BYTE options_offset,snapshot_options
    SNAP_BYTE quarantine_offset,snapshot_quarantine
    SNAP_BYTE controller_offset,snapshot_controller
%unmacro SNAP_BYTE 2
    mov si,[write_stats_offset]
    mov di,write_snapshot
    mov cx,4
.copy_write:
    mov eax,[es:si]
    mov [di],eax
    add si,4
    add di,4
    loop .copy_write
    mov si,[cache_stats_offset]
    mov di,cache_snapshot
    mov cx,8
.copy_cache:
    mov eax,[es:si]
    mov [di],eax
    add si,4
    add di,4
    loop .copy_cache
.snapshot_done:
    popf
    ret

report:
    mov dx,msg_title
    call puts
    mov ax,[driver_segment]
    call print_hex16
    mov dx,msg_abi_version
    call puts
    movzx eax,byte [abi_version]
    call print_u32
    call newline
    mov dx,msg_motor
    call puts
    movzx eax,byte [snapshot_motor]
    call print_u32
    mov dx,msg_delay
    call puts
    movzx eax,word [snapshot_delay]
    call print_u32
    mov dx,msg_effective
    call puts
    movzx eax,word [snapshot_delay]
    test eax,eax
    jnz .effective
    mov eax,512
.effective:
    call print_u32
    mov dx,msg_bulk
    call puts
    movzx eax,byte [snapshot_bulk]
    call print_u32
    cmp byte [abi_version],ABI_BATCH
    jb .no_batch
    mov dx,msg_read_batch
    call puts
    movzx eax,byte [snapshot_batch]
    call print_u32
.no_batch:
    call newline
    cmp byte [change_flags],0
    je .counters
    mov dx,msg_updated
    call puts
.counters:
    mov si,counter_names
    mov bx,stats_snapshot
    mov cx,COUNTER_COUNT
.next:
    mov dx,[si]
    call puts
    mov eax,[bx]
    call print_u32
    call newline
    add si,2
    add bx,4
    loop .next
    cmp byte [has_profile],1
    jne .done
%macro REPORT_BYTE 2
    mov dx,%1
    call puts
    movzx eax,byte [%2]
    call print_u32
%endmacro
    REPORT_BYTE msg_write,snapshot_write
    REPORT_BYTE msg_cache,snapshot_cache
    REPORT_BYTE msg_cap,snapshot_cap
    REPORT_BYTE msg_cache_valid,snapshot_valid
    call newline
    REPORT_BYTE msg_options,snapshot_options
    REPORT_BYTE msg_quarantine,snapshot_quarantine
    REPORT_BYTE msg_controller,snapshot_controller
    call newline
%unmacro REPORT_BYTE 2
    mov si,write_names
    mov bx,write_snapshot
    mov cx,4
.write:
    mov dx,[si]
    call puts
    mov eax,[bx]
    call print_u32
    call newline
    add si,2
    add bx,4
    loop .write
    mov si,cache_names
    mov bx,cache_snapshot
    mov cx,8
.cache:
    mov dx,[si]
    call puts
    mov eax,[bx]
    call print_u32
    call newline
    add si,2
    add bx,4
    loop .cache
.done:
    ret

usage_error:
    mov dx,msg_usage
    jmp error_exit
discovery_error:
    mov dx,msg_bad_chain
    cmp byte [discovery_reason],1
    jne .duplicate
    mov dx,msg_absent
    jmp error_exit
.duplicate:
    cmp byte [discovery_reason],3
    jne error_exit
    mov dx,msg_duplicate
    jmp error_exit
abi_error:
    mov dx,msg_latched
    cmp byte [validation_reason],1
    je error_exit
    mov dx,msg_fast_refused
    cmp byte [validation_reason],2
    je error_exit
    mov dx,msg_abi
error_exit:
    call puts
    mov ax,4c01h
    int 21h
puts:
    pushad
    push ds
    mov ah,9
    int 21h
    pop ds
    popad
    ret
newline:
    push dx
    mov dx,msg_newline
    call puts
    pop dx
    ret
print_u32:
    pushad
    mov di,number_text+10
    mov byte [di],'$'
    mov ebx,10
.next:
    xor edx,edx
    div ebx
    add dl,'0'
    dec di
    mov [di],dl
    test eax,eax
    jnz .next
    mov dx,di
    call puts
    popad
    ret
print_hex16:
    pusha
    mov bx,ax
    mov di,hex_text
    mov cx,4
.next:
    rol bx,4
    mov al,bl
    and al,15
    add al,'0'
    cmp al,'9'
    jbe .store
    add al,7
.store:
    mov [di],al
    inc di
    loop .next
    mov dx,hex_text
    call puts
    popa
    ret

change_flags: db 0
new_motor: db 0
new_delay: dw 512
new_bulk: db 1
new_batch: db 1
discovery_reason: db 0
candidate_count: db 0
header_offset: dw 0
driver_segment: dw 0
config_offset: dw 0
stats_offset: dw 0
motor_offset: dw 0
delay_offset: dw 0
bulk_offset: dw 0
read_batch_offset: dw 0
header_end: dw FIRST_DATA
abi_version: db 0
snapshot_motor: db 0
snapshot_delay: dw 0
snapshot_bulk: db 0
snapshot_batch: db 0
new_write: db 1
new_cache: db 0
new_cap: db 1
profile_mode: db 0
validation_reason: db 0
has_cache: db 0
has_profile: db 0
cache_descriptor_offset: dw 0
profile_descriptor_offset: dw 0
cache_policy_offset: dw 0
cache_cap_offset: dw 0
cache_valid_offset: dw 0
cache_lba_offset: dw 0
cache_spt_offset: dw 0
cache_stats_offset: dw 0
cache_buffer_offset: dw 0
cache_before_offset: dw 0
cache_after_offset: dw 0
options_offset: dw 0
quarantine_offset: dw 0
write_offset: dw 0
controller_offset: dw 0
write_stats_offset: dw 0
range_count: dw 0
range_table: times 32 dw 0,0
snapshot_write: db 0
snapshot_cache: db 0
snapshot_cap: db 0
snapshot_valid: db 0
snapshot_options: db 0
snapshot_quarantine: db 0
snapshot_controller: db 0
write_snapshot: times 4 dd 0
cache_snapshot: times 8 dd 0
stats_snapshot: times COUNTER_COUNT dd 0
tail_copy: times 128 db 0
token: times 13 db 0
number_text: times 11 db 0
hex_text: db '0000','$'
msg_title: db 'SPDCFG: YEFDD SPD4 ABI2/3/4 driver segment=', '$'
msg_motor: db 'motor_policy=', '$'
msg_delay: db ' delay_iterations=', '$'
msg_effective: db ' effective=', '$'
msg_bulk: db ' bulk_delay=', '$'
msg_read_batch: db ' read_batch=', '$'
msg_abi_version: db ' ABI=', '$'
msg_updated: db 'Selected exported settings/counters updated.',13,10,'$'
msg_usage: db 'Usage: SPDCFG [/RESET] [/SAFE|/FAST] or /M:0|1 /D:32|128|512 /B:0|1 /R:1|2|4|8|18 /W:1|2|4|8 /C:0|1 /CAP:9|18',13,10,'$'
msg_absent: db 'SPDCFG: no mounted YEFDD driver found.',13,10,'$'
msg_bad_chain: db 'SPDCFG: invalid or cyclic DOS device chain; no changes.',13,10,'$'
msg_duplicate: db 'SPDCFG: multiple YEFDD drivers found; no changes.',13,10,'$'
msg_abi: db 'SPDCFG: unsupported or invalid YEFDD metadata; no changes.',13,10,'$'
msg_latched: db 'SPDCFG: SAFE or quarantine blocks faster settings; no changes.',13,10,'$'
msg_fast_refused: db 'SPDCFG: FAST requires validated Cirrus profile; no changes.',13,10,'$'
msg_write: db 'write_batch=','$'
msg_cache: db ' cache_policy=','$'
msg_cap: db ' capability=','$'
msg_cache_valid: db ' valid=','$'
msg_options: db ' options=','$'
msg_quarantine: db ' quarantine=','$'
msg_controller: db ' controller=','$'
msg_newline: db 13,10,'$'
counter_names: dw name_requests,name_read_requests,name_write_requests,name_verify_requests,name_requested_sectors,name_read_attempts,name_write_attempts,name_transfer_success,name_transfer_failures,name_retry_resets,name_resets,name_seeks,name_recalibrations,name_motor_starts,name_motor_stops,name_motor_wait_ticks,name_io_delay_calls,name_wait_polls,name_false_ready,name_io_delay_ticks,name_transfer_ticks,name_buffer_ticks
name_requests: db 'requests=','$'
name_read_requests: db 'read_requests=','$'
name_write_requests: db 'write_requests=','$'
name_verify_requests: db 'verify_requests=','$'
name_requested_sectors: db 'requested_sectors=','$'
name_read_attempts: db 'read_attempts=','$'
name_write_attempts: db 'write_attempts=','$'
name_transfer_success: db 'transfer_success=','$'
name_transfer_failures: db 'transfer_failures=','$'
name_retry_resets: db 'retry_resets=','$'
name_resets: db 'resets=','$'
name_seeks: db 'seeks=','$'
name_recalibrations: db 'recalibrations=','$'
name_motor_starts: db 'motor_starts=','$'
name_motor_stops: db 'motor_stops=','$'
name_motor_wait_ticks: db 'motor_wait_ticks=','$'
name_io_delay_calls: db 'io_delay_calls=','$'
name_wait_polls: db 'wait_polls=','$'
name_false_ready: db 'false_ready=','$'
name_io_delay_ticks: db 'io_delay_ticks=','$'
name_transfer_ticks: db 'transfer_ticks=','$'
name_buffer_ticks: db 'buffer_ticks=','$'
write_names: dw name_write_batch_attempts,name_write_batch_success,name_write_batch_fallbacks,name_write_guard_failures
name_write_batch_attempts: db 'write_batch_attempts=','$'
name_write_batch_success: db 'write_batch_success=','$'
name_write_batch_fallbacks: db 'write_batch_fallbacks=','$'
name_write_guard_failures: db 'write_guard_failures=','$'
cache_names: dw name_cache_lookups,name_cache_hits,name_cache_fill_attempts,name_cache_fill_failures,name_cache_served_sectors,name_cache_invalidations,name_cache_single_fallbacks,name_cache_guard_failures
name_cache_lookups: db 'cache_lookups=','$'
name_cache_hits: db 'cache_hits=','$'
name_cache_fill_attempts: db 'cache_fill_attempts=','$'
name_cache_fill_failures: db 'cache_fill_failures=','$'
name_cache_served_sectors: db 'cache_served_sectors=','$'
name_cache_invalidations: db 'cache_invalidations=','$'
name_cache_single_fallbacks: db 'cache_single_fallbacks=','$'
name_cache_guard_failures: db 'cache_guard_failures=','$'
align 2
stack_space: times 2048 db 0
stack_top:
