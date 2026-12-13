; FILEBEN.COM -- verified DOS file copy benchmark (no overwrite).
; Build: nasm -f bin fileben.asm -o FILEBEN.COM
; Usage: FILEBEN source destination
; Destination is always INT 21h/5B00 create-exclusive. Partial files remain
; on failure for inspection. No existing file is deleted or overwritten.
bits 16
cpu 386
org 100h
jmp start
start:
    cli
    mov ax,cs
    mov ss,ax
    mov sp,stack_end
    sti
    call setup
    mov si,81h
    mov di,source_path
    call parse_path
    jc usage
    mov di,dest_path
    call parse_path
    jc usage
    call skip_spaces
    cmp byte [si],13
    jne usage
    mov dx,msg_start
    call puts
    call now
    mov [copy_start],eax
    mov dx,source_path
    mov ax,3d00h
    int 21h
    jc io_failure
    mov [source_handle],ax
    mov dx,dest_path
    xor cx,cx
    mov ax,5b00h
    int 21h
    jc io_failure
    mov [dest_handle],ax
.copy:
    cmp byte [break_seen],0
    jne cancelled
    mov bx,[source_handle]
    mov dx,buffer
    mov cx,8192
    mov ah,3fh
    int 21h
    jc io_failure
    test ax,ax
    jz .copy_done
    mov [chunk],ax
    movzx eax,ax
    add [copy_bytes],eax
    mov eax,[source_crc]
    mov si,buffer
    mov cx,[chunk]
    call crc_update
    mov [source_crc],eax
    mov bx,[dest_handle]
    mov dx,buffer
    mov cx,[chunk]
    mov ah,40h
    int 21h
    jc io_failure
    cmp ax,[chunk]
    jne short_write
    jmp .copy
.copy_done:
    mov bx,[source_handle]
    mov ah,3eh
    int 21h
    mov word [source_handle],-1
    jc io_failure
    mov bx,[dest_handle]
    mov ah,3eh
    int 21h
    mov word [dest_handle],-1
    jc io_failure
    call now
    mov edx,[copy_start]
    call elapsed
    mov [copy_ticks],eax
    mov dx,msg_readback
    call puts
    call now
    mov [verify_start],eax
    mov dx,dest_path
    mov ax,3d00h
    int 21h
    jc io_failure
    mov [dest_handle],ax
.verify:
    cmp byte [break_seen],0
    jne cancelled
    mov bx,[dest_handle]
    mov dx,buffer
    mov cx,8192
    mov ah,3fh
    int 21h
    jc io_failure
    test ax,ax
    jz .verify_done
    mov cx,ax
    movzx eax,ax
    add [verify_bytes],eax
    mov eax,[dest_crc]
    mov si,buffer
    call crc_update
    mov [dest_crc],eax
    jmp .verify
.verify_done:
    mov bx,[dest_handle]
    mov ah,3eh
    int 21h
    mov word [dest_handle],-1
    jc io_failure
    call now
    mov edx,[verify_start]
    call elapsed
    mov [verify_ticks],eax
    mov eax,[copy_bytes]
    cmp eax,[verify_bytes]
    jne mismatch
    mov eax,[source_crc]
    cmp eax,[dest_crc]
    jne mismatch
    cmp byte [critical_seen],0
    jne mismatch
    cmp byte [break_seen],0
    jne cancelled
    mov dx,msg_done
    call puts
    jmp report
usage:
    mov dx,msg_usage
    call puts
    mov word [dos_error],0ffffh
    jmp failed
short_write:
    mov word [dos_error],0fffeh
    jmp failed
mismatch:
    mov word [dos_error],0fffdh
    jmp failed
cancelled:
    mov word [dos_error],0fffch
    jmp failed
io_failure:
    mov [dos_error],ax
failed:
    mov byte [exit_code],1
    ; If copy did not finish, report elapsed ticks up to the failure.
    cmp dword [copy_start],0
    je .got_ticks
    cmp dword [copy_ticks],0
    jne .got_ticks
    call now
    mov edx,[copy_start]
    call elapsed
    mov [copy_ticks],eax
.got_ticks:
    mov dx,msg_fail
    call puts
report:
    mov dx,msg_bytes
    call puts
    mov eax,[copy_bytes]
    call print_u32
    mov dx,msg_ticks
    call puts
    mov eax,[copy_ticks]
    call print_u32
    mov dx,msg_crc
    call puts
    mov eax,[source_crc]
    not eax
    call print_hex32
    mov dx,msg_vbytes
    call puts
    mov eax,[verify_bytes]
    call print_u32
    mov dx,msg_vticks
    call puts
    mov eax,[verify_ticks]
    call print_u32
    mov dx,msg_vcrc
    call puts
    mov eax,[dest_crc]
    not eax
    call print_hex32
    call print_errors
    ; Close all handles before restoring INT 24h, including failure paths.
    mov bx,[source_handle]
    cmp bx,-1
    je .closed_source
    mov ah,3eh
    int 21h
.closed_source:
    mov bx,[dest_handle]
    cmp bx,-1
    je .closed_dest
    mov ah,3eh
    int 21h
.closed_dest:
    call cleanup
    mov al,[exit_code]
    mov ah,4ch
    int 21h
source_handle dw -1
dest_handle dw -1
chunk dw 0
exit_code db 0
copy_start dd 0
verify_start dd 0
copy_ticks dd 0
verify_ticks dd 0
copy_bytes dd 0
verify_bytes dd 0
source_crc dd 0ffffffffh
dest_crc dd 0ffffffffh
msg_start db 'FILEBEN START copy; exclusive destination; CRC32 verification',13,10,'$'
msg_readback db 'FILEBEN readback verification',13,10,'$'
msg_done db 'FILEBEN DONE PASS$'
msg_fail db 'FILEBEN DONE FAIL$'
msg_bytes db ' bytes=$'
msg_ticks db ' ticks=$'
msg_crc db ' crc32=$'
msg_vbytes db ' readback_bytes=$'
msg_vticks db ' readback_ticks=$'
msg_vcrc db ' readback_crc32=$'
msg_usage db 'Usage: FILEBEN source destination',13,10,'Destination must not exist. Error 65535=arguments, 65534=short write, 65533=verification, 65532=cancelled.',13,10,'$'
source_path times 128 db 0
dest_path times 128 db 0
%include 'BENCHLIB.INC'
align 4
buffer times 8192 db 0
stack_space times 2048 db 0
stack_end:
