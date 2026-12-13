; YEFDD: genuine COM runtime loader for Microsoft DOS 6.22 or 7.10.
; NASM -f bin loader-com.asm -o YEFDD.COM
; Assemble beside the matching root-provided YEFDD.SYS.
; Optional NASM define YEFDD_SYS_FILE changes only the embedded SYS path.
; Standard COM entry: IP=0100h and CS=PSP. No MZ header or relocation table.
; The embedded driver has a separate paragraph-aligned segment inside our
; DOS-owned COM block. All loader data offsets include the 0100h COM origin.
; KEEP_PARAS includes the PSP exactly once. No unload API.
; /D validates tables and reports the prospective letter without enabling.
; /SAFE selects conservative policies; /FAST explicitly enables batched I/O.
; point_config options bit0=SAFE, bit1=FAST; SAFE has priority.
;
; Structure references and all safety/preflight logic retained from v3:
; https://fd.lod.bz/rbil/interrup/dos_kernel/2152.html
; https://fd.lod.bz/rbil/interrup/dos_kernel/2153.html
; https://github.com/FDOS/devload/blob/master/devload.asm

bits 16
cpu 386
org 100h

%ifndef YEFDD_SYS_FILE
%define YEFDD_SYS_FILE 'YEFDD.SYS'
%endif

%ifdef YEFDD_TEST_ENTRY
    ; Test builds enter their RAM-only harness; production entry is unchanged.
    jmp YEFDD_TEST_ENTRY
%else
    jmp loader_start
%endif

loader_start:
    mov dx,cs                 ; a genuine COM starts in its PSP segment
    cli
    mov ax,cs
    mov ss,ax
    mov sp,loader_stack_top
    mov ds,ax
    mov es,ax
    mov [psp_segment],dx
    mov fs,dx
    cld
    sti
    mov si,80h
    mov di,command_tail
    mov cx,128
.copy_tail:
    mov al,[fs:si]
    stosb
    inc si
    loop .copy_tail
    ; Explicit profiles only: retain classic DOS6 and the observed DOS7.10
    ; extended DPB layout. Windows must be absent before socket access.
    mov ax,3306h
    int 21h
    cmp bx,1606h
    je .version_ready
    cmp bx,0a07h
    jne bad_version
    mov byte [dos_profile],1
.version_ready:
    call check_real_dos
    jc bad_windows
    call parse_tail
    jc bad_arguments
    call check_owned_memory
    jc bad_memory
    call check_driver_image
    jc bad_image
    mov ah,52h
    int 21h
    mov [lol_ptr],bx
    mov [lol_ptr+2],es
    mov dx,es
    or dx,bx
    jz bad_tables
    cmp bx,0ffcah              ; LoL fields through actual NUL header fit
    ja bad_tables
    cmp word [es:bx+10h],512
    jb bad_tables
    mov al,[es:bx+20h]
    mov [old_block_count],al
    cmp al,26
    jae no_letter
    mov ah,[es:bx+21h]
    mov [raw_last_drive],ah
    cmp ah,al
    jb bad_tables
    cmp ah,2
    jb bad_tables
    cmp byte [dos_profile],0
    je .classic_lastdrive
    cmp ah,32
    ja bad_tables
    cmp ah,26
    jbe .lastdrive_ready
    mov ah,26                 ; DOS7 can reserve 32 CDS slots; A..Z only
    jmp .lastdrive_ready
.classic_lastdrive:
    cmp ah,26
    ja bad_tables
.lastdrive_ready:
    mov [last_drive],ah
    ; Validate NUL's known layout before following any linked structures.
    test word [es:bx+26h],8000h
    jz bad_tables
    cmp word [es:bx+2ch],0554eh ; "NU"
    jne bad_tables
    cmp word [es:bx+2eh],0204ch ; "L "
    jne bad_tables
    mov ax,[es:bx+22h]
    mov [old_device_next],ax
    mov ax,[es:bx+24h]
    mov [old_device_next+2],ax
    call find_unused_cds
    jc no_letter
    call examine_device_chain
    jc bad_or_duplicate
    call examine_dpb_chain
    jc bad_tables
    call prepare_dpb
    jc bad_tables
    call prepare_cds
    ; All table checks and BPB->DPB translation have completed. The /D
    ; path makes no hardware calls and changes no global DOS structures.
    call check_point_hardware
    jc bad_controller
    call report_plan
    cmp byte [dry_run],0
    jne exit_success
    ; Free only this process's environment, before the hardware is enabled.
    ; Driver callbacks will refer exclusively to the retained COM image.
    call release_own_environment
    jc bad_memory
    ; A Ctrl-C during the driver's INIT print must not release callback RAM.
    mov ax,3523h
    int 21h
    mov [old_break_vector],bx
    mov [old_break_vector+2],es
    mov dx,ignore_break
    mov ax,2523h
    int 21h
    mov byte [break_masked],1
    call invoke_init
    call verify_init_result
    jc init_failed
    ; The tables should still match our preflight snapshots. No external
    ; program can run during this loader, but reject unexpected TSR changes.
    call recheck_snapshots
    jc init_failed
    call restore_break_vector
    ; Commit consists only of copying our prepared CDS and setting the
    ; two chain links, NUL link, and block count, with interrupts excluded.
    cli
    les di,[selected_cds]
    mov si,new_cds
    mov cx,58h/2
    cld
    rep movsw
    les di,[last_dpb]
    mov word [es:di+19h],new_dpb
    mov [es:di+1bh],cs
    les bx,[lol_ptr]
    mov ax,[driver_segment]
    mov word [es:bx+22h],0
    mov [es:bx+24h],ax
    inc byte [es:bx+20h]
    sti
    mov dx,KEEP_PARAS
    mov ax,3100h
    int 21h
    ; DOS's TSR service never returns.
    hlt

; A request is passed in ES:BX to the driver's saved FAR entries.
invoke_init:
    mov al,[selected_drive]
    mov [init_packet+16h],al
    mov ax,cs
    mov [init_packet+14h],ax
    mov word [init_packet+12h],driver_command
    push cs
    pop es
    mov bx,init_packet
    call far [driver_strategy]
    call far [driver_interrupt]
    push cs
    pop ds
    cld
    ret

verify_init_result:
    cmp word [init_packet+3],0100h
    jne .bad
    cmp byte [init_packet+0dh],1
    jne .bad
    mov ax,[driver_segment]
    cmp [init_packet+10h],ax
    jne .bad
    cmp word [init_packet+0eh],SYS_SIZE
    ja .bad
    cmp word [init_packet+0eh],24
    jb .bad
    ; The dedicated loader's bootstrap BPB must match the installed unit.
    ; No disk access is needed: INIT intentionally succeeds with no media.
    cmp [init_packet+14h],ax
    jne .bad
    mov es,ax
    mov bx,[init_packet+12h]
    cmp bx,SYS_SIZE-2
    ja .bad
    mov si,[es:bx]
    cmp si,SYS_SIZE-25
    ja .bad
    mov di,bootstrap_bpb
    mov cx,25
.compare:
    mov al,[es:si]
    cmp al,[di]
    jne .bad
    inc si
    inc di
    loop .compare
    clc
    ret
.bad:
    stc
    ret

; INT2F detection permits real DOS with EMM386/JEMM, but rejects an
; active Windows environment before the direct socket enabler can run.
check_real_dos:
    mov ax,1600h
    int 2fh
    push cs
    pop ds
    and al,7fh                ; 00h or obsolete XMS80h means no Windows
    jnz .bad
    mov ax,160ah
    int 2fh
    push cs
    pop ds
    or ax,ax                  ; supported identification means Windows
    jz .bad
    clc
    ret
.bad:
    stc
    ret

check_owned_memory:
    mov ax,[psp_segment]
    dec ax
    mov es,ax
    mov al,[es:0]
    cmp al,'M'
    je .signature_ok
    cmp al,'Z'
    jne .bad
.signature_ok:
    mov ax,[psp_segment]
    cmp [es:1],ax
    jne .bad
    cmp word [es:3],KEEP_PARAS
    jb .bad
    mov ax,KEEP_PARAS
    cmp ax,1000h
    jae .bad
    clc
    ret
.bad:
    stc
    ret

check_driver_image:
    cmp byte [point_config+3],3
    ja .bad
    mov ax,cs
    add ax,DRIVER_PARAGRAPH
    mov [driver_segment],ax
    mov [driver_strategy+2],ax
    mov [driver_interrupt+2],ax
    mov [driver_cleanup+2],ax
    mov es,ax
    cmp word [es:0],0ffffh
    jne .bad
    cmp word [es:2],0ffffh
    jne .bad
    cmp word [es:4],028c0h
    jne .bad
    cmp byte [es:0ah],1
    jne .bad
    cmp word [es:12h],04559h   ; private API signature YEFD
    jne .bad
    cmp word [es:14h],04446h
    jne .bad
    mov ax,[es:6]
    cmp ax,24
    jb .bad
    cmp ax,SYS_SIZE
    jae .bad
    mov [driver_strategy],ax
    mov ax,[es:8]
    cmp ax,24
    jb .bad
    cmp ax,SYS_SIZE
    jae .bad
    mov [driver_interrupt],ax
    mov ax,[es:16h]
    cmp ax,24
    jb .bad
    cmp ax,SYS_SIZE
    jae .bad
    mov [driver_cleanup],ax
    cmp word [es:18h],03345h
    jne .bad
    cmp word [es:1ah],03536h
    jne .bad
    mov di,[es:1ch]
    cmp di,SYS_SIZE-8
    ja .bad
    mov si,point_config
    mov cx,8
    cld
    rep movsb
    clc
    ret
.bad:
    stc
    ret

find_unused_cds:
    les bx,[lol_ptr]
    les di,[es:bx+16h]
    mov ax,es
    or ax,di
    jz .bad
    cmp di,0ffffh
    je .bad
    mov [cds_array],di
    mov [cds_array+2],es
    xor ax,ax
    mov al,[old_block_count]
    cmp al,2
    jae .first
    mov al,2                  ; never repurpose the BIOS A:/B: slots
.first:
    mov [selected_drive],al
    mov cx,58h
    mul cx
    add di,ax
    jc .bad
.scan:
    mov al,[selected_drive]
    cmp al,[last_drive]
    jae .bad
    cmp di,0ffa7h             ; a complete 58h-byte CDS must fit
    ja .bad
    cmp word [es:di+43h],0    ; accept only an entirely unused slot
    je .found
    inc byte [selected_drive]
    add di,58h
    jc .bad
    jmp .scan
.found:
    mov [selected_cds],di
    mov [selected_cds+2],es
    clc
    ret
.bad:
    stc
    ret

examine_device_chain:
    les di,[lol_ptr]
    add di,22h
    mov cx,128                ; bounded traversal: reject a cycle/corruption
.next:
    cmp di,0ffeeh
    ja .bad
    cmp word [es:di+0bh],04559h
    jne .follow
    cmp word [es:di+0dh],04446h
    jne .follow
    cmp byte [es:di+0fh],'D'
    jne .follow
    cmp byte [es:di+11h],' '
    jne .follow
    mov byte [duplicate_driver],1
    jmp .bad
.follow:
    cmp word [es:di],0ffffh
    je .good
    les di,[es:di]
    mov ax,es
    or ax,di
    jz .bad
    loop .next
.bad:
    stc
    ret
.good:
    clc
    ret

examine_dpb_chain:
    les di,[lol_ptr]
    les di,[es:di]
    xor cx,cx
.next:
    mov ax,0ffdfh             ; 21h-byte DOS6 DPB
    cmp byte [dos_profile],0
    je .range_ready
    mov ax,0ffc3h             ; 3Dh-byte DOS7.10 DPB
.range_ready:
    cmp di,ax
    ja .bad
    mov ax,es
    or ax,di
    jz .bad
    cmp byte [es:di],26
    jae .bad
    or cx,cx
    jnz .seed_ready
    mov al,[es:di]
    mov [conversion_drive],al  ; AH53 OSR2 requires an existing valid drive
.seed_ready:
    mov al,[selected_drive]
    cmp [es:di],al
    je .bad                    ; inconsistent: DPB already owns free CDS
    inc cx
    cmp cx,26
    ja .bad
    cmp word [es:di+19h],0ffffh
    je .last
    les di,[es:di+19h]
    jmp .next
.last:
    xor ax,ax
    mov al,[old_block_count]
    cmp cx,ax
    jne .bad                   ; narrow loader rejects unfamiliar layouts
    mov [last_dpb],di
    mov [last_dpb+2],es
    mov ax,[es:di+1bh]
    mov [old_dpb_end_segment],ax
    clc
    ret
.bad:
    stc
    ret

prepare_dpb:
    push cs
    pop es
    mov di,new_dpb_guard
    mov al,0a5h
    mov cx,16
    cld
    rep stosb
    mov bp,new_dpb
    mov al,[selected_drive]
    cmp byte [dos_profile],0
    je .seed_ready
    mov al,[conversion_drive]  ; conversion only; selected letter set below
.seed_ready:
    mov [new_dpb],al
    mov si,bootstrap_bpb
    xor cx,cx
    xor dx,dx
    cmp byte [dos_profile],0
    je .translate
    mov cx,4558h
    mov dx,4152h
.translate:
    mov ah,53h
    int 21h
    push cs
    pop ds
    cld
    mov si,new_dpb_guard
    mov cx,16
.guard:
    cmp byte [si],0a5h
    jne .bad
    inc si
    loop .guard
    ; Check the expected FAT12 conversion before touching the hardware.
    cmp word [new_dpb+2],512
    jne .bad
    cmp word [new_dpb+4],0
    jne .bad
    cmp word [new_dpb+6],1
    jne .bad
    cmp byte [new_dpb+8],2
    jne .bad
    cmp word [new_dpb+9],224
    jne .bad
    cmp word [new_dpb+0bh],33
    jne .bad
    cmp word [new_dpb+0dh],2848
    jne .bad
    cmp word [new_dpb+0fh],9
    jne .bad
    cmp word [new_dpb+11h],19
    jne .bad
    cmp byte [dos_profile],0
    je .profile_checked
    ; Exact extended FAT12 values observed from this DOS7.10 kernel
    ; (TABLEPRO.TXT). Preserve kernel-generated fields after validation.
    cmp word [new_dpb+21h],0ffffh
    jne .bad
    cmp word [new_dpb+23h],0
    jne .bad
    cmp word [new_dpb+25h],0
    jne .bad
    cmp word [new_dpb+27h],0
    jne .bad
    cmp dword [new_dpb+29h],33
    jne .bad
    cmp dword [new_dpb+2dh],2848
    jne .bad
    cmp dword [new_dpb+31h],9
    jne .bad
    cmp dword [new_dpb+35h],0
    jne .bad
    cmp dword [new_dpb+39h],0
    jne .bad
.profile_checked:
    mov al,[selected_drive]
    mov [new_dpb],al
    mov byte [new_dpb+1],0
    mov word [new_dpb+13h],0
    mov ax,[driver_segment]
    mov [new_dpb+15h],ax
    mov byte [new_dpb+17h],0f0h
    mov byte [new_dpb+18h],0ffh
    mov word [new_dpb+19h],0ffffh
    mov word [new_dpb+1bh],0ffffh
    mov word [new_dpb+1dh],0
    mov word [new_dpb+1fh],0ffffh
    clc
    ret
.bad:
    stc
    ret

prepare_cds:
    mov al,[selected_drive]
    add al,'A'
    mov [new_cds],al
    mov word [new_cds+1],05c3ah ; ":\\"
    mov word [new_cds+43h],4000h
    mov word [new_cds+45h],new_dpb
    mov [new_cds+47h],cs
    mov word [new_cds+49h],0ffffh
    mov word [new_cds+4bh],0ffffh
    mov word [new_cds+4dh],0ffffh
    mov word [new_cds+4fh],2
    ret

recheck_snapshots:
    les bx,[lol_ptr]
    mov al,[old_block_count]
    cmp [es:bx+20h],al
    jne .bad
    mov al,[raw_last_drive]
    cmp [es:bx+21h],al
    jne .bad
    mov ax,[old_device_next]
    cmp [es:bx+22h],ax
    jne .bad
    mov ax,[old_device_next+2]
    cmp [es:bx+24h],ax
    jne .bad
    les di,[last_dpb]
    cmp word [es:di+19h],0ffffh
    jne .bad
    mov ax,[old_dpb_end_segment]
    cmp [es:di+1bh],ax
    jne .bad
    les di,[selected_cds]
    cmp word [es:di+43h],0
    jne .bad
    ; Prepare our new driver's device-chain link in our own resident image.
    mov ax,[driver_segment]
    mov es,ax
    mov ax,[old_device_next]
    mov [es:0],ax
    mov ax,[old_device_next+2]
    mov [es:2],ax
    clc
    ret
.bad:
    stc
    ret

release_own_environment:
    mov ax,[psp_segment]
    mov fs,ax
    mov ax,[fs:2ch]
    or ax,ax
    jz .good
    mov es,ax
    dec ax
    mov fs,ax
    mov ax,[psp_segment]
    cmp [fs:1],ax
    jne .good                  ; never free a parent/shared environment
    mov ah,49h
    int 21h
    jc .bad
    mov ax,[psp_segment]
    mov fs,ax
    mov word [fs:2ch],0
.good:
    clc
    ret
.bad:
    stc
    ret

restore_break_vector:
    cmp byte [break_masked],0
    je .done
    push ds
    lds dx,[old_break_vector]
    mov ax,2523h
    int 21h
    pop ds
    mov byte [break_masked],0
.done:
    ret
ignore_break:
    iret


check_point_hardware:
    pushf
    cli
    mov al,[point_config+2]
    shl al,6
    mov dx,[point_config]
    out dx,al
    inc dx
    in al,dx
    mov [controller_id],al
    dec dx
    mov al,[point_config+2]
    shl al,6
    inc al
    out dx,al
    inc dx
    in al,dx
    mov [controller_status],al
    popf
    mov al,[controller_id]
    and al,0f0h
    cmp al,80h
    jne .bad
    mov al,[controller_status]
    and al,0ch
    cmp al,0ch
    jne .bad
    clc
    ret
.bad:
    stc
    ret
bad_controller:
    mov dx,controller_message
    jmp error_exit
controller_message: db 'YEFDD: no detected PC Card at selected 82365-compatible socket.',13,10,'$'

parse_tail:
    xor cx,cx
    mov cl,[command_tail]
    cmp cx,127
    ja .bad
    cmp byte [point_config+3],3
    ja .bad
    mov si,command_tail+1
.space:
    test cx,cx
    jz near .good
    lodsb
    dec cx
    cmp al,' '
    je .space
    cmp al,9
    je .space
    cmp al,'/'
    jne .bad
    test cx,cx
    jz near .bad
    lodsb
    dec cx
    and al,0dfh
    cmp al,'D'
    je .dry
    cmp al,'?'
    je .help
    cmp al,'F'
    je .fast
    cmp al,'S'
    jne .bad
    test cx,cx
    jz near .bad
    cmp byte [si],':'
    je .socket
    ; /SAFE is one complete token, with case-insensitive A/F/E.
    cmp cx,3
    jb .bad
    lodsb
    dec cx
    and al,0dfh
    cmp al,'A'
    jne .bad
    lodsb
    dec cx
    and al,0dfh
    cmp al,'F'
    jne .bad
    lodsb
    dec cx
    and al,0dfh
    cmp al,'E'
    jne .bad
    test byte [point_config+3],2
    jnz .bad
    or byte [point_config+3],1
    jmp .option_end
.fast:
    cmp cx,3
    jb .bad
    lodsb
    dec cx
    and al,0dfh
    cmp al,'A'
    jne .bad
    lodsb
    dec cx
    and al,0dfh
    cmp al,'S'
    jne .bad
    lodsb
    dec cx
    and al,0dfh
    cmp al,'T'
    jne .bad
    test byte [point_config+3],1
    jnz .bad
    or byte [point_config+3],2
    jmp .option_end
.socket:
    cmp cx,2
    jb .bad
    inc si
    dec cx
    lodsb
    dec cx
    sub al,'0'
    cmp al,3
    ja .bad
    mov [point_config+2],al
    jmp .option_end
.dry:
    mov byte [dry_run],1
.option_end:
    test cx,cx
    jz near .good
    cmp byte [si],' '
    je .space
    cmp byte [si],9
    je .space
    jmp .bad
.help:
    mov dx,usage_message
    jmp error_exit
.bad:
    stc
    ret
.good:
    clc
    ret

report_plan:
    mov dx,profile6_message
    cmp byte [dos_profile],0
    je .profile_chosen
    mov dx,profile7_message
.profile_chosen:
    mov ah,9
    int 21h
    mov al,[selected_drive]
    add al,'A'
    mov [plan_letter],al
    mov dx,plan_message
    mov ah,9
    int 21h
    mov dx,lol_message
    mov ah,9
    int 21h
    mov si,lol_ptr
    call print_far_pointer
    mov dx,cds_message
    mov ah,9
    int 21h
    mov si,selected_cds
    call print_far_pointer
    mov dx,dpb_message
    mov ah,9
    int 21h
    mov si,last_dpb
    call print_far_pointer
    mov dx,driver_message
    mov ah,9
    int 21h
    mov ax,[driver_segment]
    call print_hex_word
    mov dx,newline_message
    mov ah,9
    int 21h
    test byte [point_config+3],1
    jz .report_fast
    mov dx,safe_message
    mov ah,9
    int 21h
    jmp .profile_reported
.report_fast:
    test byte [point_config+3],2
    jz .profile_reported
    mov dx,fast_message
    mov ah,9
    int 21h
.profile_reported:
    cmp byte [dry_run],0
    je .done
    mov dx,dry_message
    mov ah,9
    int 21h
.done:
    ret
print_far_pointer:
    push si
    mov ax,[si+2]
    call print_hex_word
    mov dl,':'
    mov ah,2
    int 21h
    pop si
    mov ax,[si]
    call print_hex_word
    ret
print_hex_word:
    push ax
    push bx
    push cx
    push dx
    mov bx,ax
    mov cx,4
.digit:
    rol bx,4
    mov dl,bl
    and dl,15
    add dl,'0'
    cmp dl,'9'
    jbe .out
    add dl,7
.out:
    mov ah,2
    int 21h
    loop .digit
    pop dx
    pop cx
    pop bx
    pop ax
    ret

init_failed:
    ; No DOS data structures point to the image yet. Restore the socket
    ; before allowing DOS to free this COM allocation.
    call far [driver_cleanup]
    jc cleanup_incomplete
    push cs
    pop ds
    call restore_break_vector
    mov dx,init_failure_message
    jmp error_exit
cleanup_incomplete:
    ; If socket rollback cannot complete, retain the SYS image.
    ; Keep its DOS-owned memory even though no device/DPB/CDS was linked.
    push cs
    pop ds
    call restore_break_vector
    mov dx,cleanup_failure_message
    call bios_message          ; redirected DOS output must not abort here
    mov dx,KEEP_PARAS
    mov ax,3101h
    int 21h
    hlt
bios_message:
    pusha
    push ds
    mov si,dx
.next:
    lodsb
    cmp al,'$'
    je .done
    mov ah,0eh
    xor bx,bx
    mov bl,7
    push ds
    push si
    int 10h
    pop si
    pop ds
    jmp .next
.done:
    pop ds
    popa
    ret
bad_windows:
    mov dx,windows_message
    jmp error_exit
bad_version:
    mov dx,version_message
    jmp error_exit
bad_arguments:
    mov dx,usage_message
    jmp error_exit
bad_memory:
    mov dx,memory_message
    jmp error_exit
bad_image:
    mov dx,image_message
    jmp error_exit
bad_tables:
    mov dx,tables_message
    jmp error_exit
no_letter:
    mov dx,no_letter_message
    jmp error_exit
bad_or_duplicate:
    mov dx,tables_message
    cmp byte [duplicate_driver],0
    je error_exit
    mov dx,duplicate_message
error_exit:
    push cs
    pop ds
    mov ah,9
    int 21h
    mov ax,4c01h
    int 21h
exit_success:
    mov ax,4c00h
    int 21h

align 2
psp_segment: dw 0
point_config: dw 03e0h
    db 0,0                     ; socket, options bit0=SAFE, bit1=explicit FAST
    dw 0d000h,0320h
command_tail: times 128 db 0
controller_id: db 0
controller_status: db 0
lol_ptr: dd 0
cds_array: dd 0
selected_cds: dd 0
last_dpb: dd 0
old_device_next: dd 0
old_break_vector: dd 0
old_dpb_end_segment: dw 0
driver_segment: dw 0
driver_strategy: dd 0
driver_interrupt: dd 0
driver_cleanup: dd 0
dos_profile: db 0             ; 0=DOS6.22, 1=DOS7.10
conversion_drive: db 0
raw_last_drive: db 0
old_block_count: db 0
last_drive: db 0
selected_drive: db 0
dry_run: db 0
duplicate_driver: db 0
break_masked: db 0

bootstrap_bpb:
    dw 512
    db 1
    dw 1
    db 2
    dw 224,2880
    db 0f0h
    dw 9,18,2
    dd 0,0
    dd 0                     ; FAT32 fields unused for the FAT12 bootstrap
    dw 0,0
    dd 0
    dw 0ffffh,0ffffh
    times 12 db 0            ; full35h-byte extended BPB
new_dpb: times 3dh db 0
new_dpb_guard: times 16 db 0a5h
new_cds: times 58h db 0
init_packet:
    db 30,0,0
    dw 0
    times 25 db 0
driver_command: db 'YEFDD.SYS ',13,10,0

profile6_message: db 13,10,'YEFDD profile: Microsoft DOS6.22',13,10,'$'
profile7_message: db 13,10,'YEFDD profile: Microsoft DOS7.10',13,10,'$'
plan_message: db 'YEFDD: DOS table checks passed; next floppy drive '
plan_letter: db '?',':',13,10,'$'
lol_message: db 'LoL=', '$'
cds_message: db ' CDS=', '$'
dpb_message: db ' lastDPB=', '$'
driver_message: db ' driverSeg=', '$'
newline_message: db 13,10,'$'
dry_message: db 'Dry run: no socket configuration, disk writes, or DOS table changes.',13,10,'$'
windows_message: db 'YEFDD: active Windows detected; boot to a real DOS command prompt.',13,10,'$'
version_message: db 'YEFDD requires Microsoft DOS6.22 or the validated DOS7.10 layout.',13,10,'$'
safe_message: db 'YEFDD: /SAFE requested; read1/write1/cache off.',13,10,'$'
fast_message: db 'YEFDD: explicit /FAST; batched I/O after valid 1.44MB BPB.',13,10,'$'
usage_message: db 'Usage: YEFDD [/S:0..3] [/D] [/SAFE|/FAST]. Index3E0 I/O320 excluded-memory D000.',13,10,'$'
memory_message: db 'YEFDD: DOS-owned resident memory check failed.',13,10,'$'
image_message: db 'YEFDD: embedded YEFDD image/API check failed.',13,10,'$'
tables_message: db 'YEFDD: unfamiliar/inconsistent DOS tables; no driver attached.',13,10,'$'
no_letter_message: db 'YEFDD: no unused CDS slot; increase LASTDRIVE at next boot.',13,10,'$'
duplicate_message: db 'YEFDD: YEFDD is already in the DOS device chain.',13,10,'$'
init_failure_message: db 'YEFDD: INIT validation failed; resources released, no drive added.',13,10,'$'
cleanup_failure_message: db 'YEFDD: Socket rollback failed; resident memory retained.',13,10,'No drive added. Reboot before retrying YEFDD.',13,10,'$'

align 16, db 0
driver_image:
    incbin YEFDD_SYS_FILE
driver_image_end:
align 2
loader_stack: times 2048 db 0
loader_stack_top:
resident_end:

; $$ is offset 0100h for this flat COM section. The SYS segment must
; include that origin; using the old EXE expression would point 100h low.
DRIVER_PARAGRAPH equ (driver_image-$$+100h)/16
SYS_SIZE equ driver_image_end-driver_image
; AH31 DX counts paragraphs from PSP, which is also our CS.
KEEP_PARAS equ (resident_end-$$+100h+15)/16
COM_FILE_BYTES equ resident_end-$$
; Negative TIMES rejects images extending beyond offset FFF0h; the
; private stack and every loader pointer must fit in the COM segment.
times -((resident_end-$$+100h+15)/10000h) db 0
