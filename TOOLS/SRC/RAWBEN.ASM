; RAWBEN.COM -- read-only track IOCTL performance benchmark.
; Build: nasm -f bin rawben.asm -o RAWBEN.COM
; Usage: RAWBEN D:
; No port access, raw writes, format requests, driver entry calls, or DOS
; reentrancy. Every read goes through INT 21h AX=440Dh CX=0861h.
; Requires current 1.44 MB geometry: 512 bytes, 18 sectors, 2 heads, 2880 total.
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
    call skip_spaces
    lodsb
    and al,0dfh
    cmp al,'A'
    jb usage
    cmp al,'Z'
    ja usage
    sub al,'A'-1
    mov [drive],al
    cmp byte [si],':'
    jne .drive_done
    inc si
.drive_done:
    call skip_spaces
    cmp byte [si],13
    jne usage
    mov dx,msg_start
    call puts
    mov ax,cs
    mov [packet_buffer+2],ax
    mov dx,params
    movzx bx,byte [drive]
    mov cx,0860h
    mov ax,440dh
    int 21h
    jc io_failure
    cmp word [params+7],512
    jne geometry_error
    cmp word [params+15],2880
    jne geometry_error
    cmp word [params+20],18
    jne geometry_error
    cmp word [params+22],2
    jne geometry_error
    mov byte [phase],1
    mov word [remaining],16
    mov word [packet_count],1
    call now
    mov [phase_start],eax
.single:
    cmp byte [break_seen],0
    jne cancelled
    mov word [packet_head],0
    mov word [packet_cylinder],0
    mov word [packet_sector],0
    mov word [packet_count],1
    call read_packet
    jc io_failure
    mov eax,[single_crc]
    mov si,buffer
    mov cx,512
    call crc_update
    mov [single_crc],eax
    add dword [single_bytes],512
    dec word [remaining]
    jnz .single
    call now
    mov edx,[phase_start]
    call elapsed
    mov [single_ticks],eax
    mov dx,msg_single
    call puts
    call print_single
    call newline
    mov byte [phase],2
    mov word [remaining],256
    mov word [lba],0
    call now
    mov [phase_start],eax
.sequential:
    cmp byte [break_seen],0
    jne cancelled
    mov ax,[lba]
    xor dx,dx
    mov bx,18
    div bx
    mov [packet_sector],dx
    mov bx,dx
    xor dx,dx
    mov cx,2
    div cx
    mov [packet_cylinder],ax
    mov [packet_head],dx
    mov ax,18
    sub ax,bx
    cmp ax,[remaining]
    jbe .count_ok
    mov ax,[remaining]
.count_ok:
    mov [requested],ax
    mov [packet_count],ax
    call read_packet
    jc io_failure
    mov ax,[requested]
    shl ax,9
    mov cx,ax
    movzx edx,ax
    add [sequential_bytes],edx
    mov eax,[sequential_crc]
    mov si,buffer
    call crc_update
    mov [sequential_crc],eax
    mov ax,[requested]
    add [lba],ax
    sub [remaining],ax
    jnz .sequential
    call now
    mov edx,[phase_start]
    call elapsed
    mov [sequential_ticks],eax
    cmp byte [critical_seen],0
    jne critical_failure
    mov dx,msg_done
    call puts
    jmp report
; Keep packet-count validation separate from DOS carry/error reporting.
read_packet:
    mov dx,packet
    movzx bx,byte [drive]
    mov cx,0861h
    mov ax,440dh
    int 21h
    jc .done
    cmp byte [phase],1
    jne .many
    cmp word [packet_count],1
    jne .short
    clc
    ret
.many:
    mov ax,[packet_count]
    cmp ax,[requested]
    jne .short
    clc
.done:
    ret
.short:
    mov ax,0fffeh
    stc
    ret
usage:
    mov dx,msg_usage
    call puts
    mov word [dos_error],0ffffh
    jmp failed
geometry_error:
    mov word [dos_error],0fffdh
    jmp failed
critical_failure:
    mov word [dos_error],0fffch
    jmp failed
cancelled:
    mov word [dos_error],0fffbh
    jmp failed
io_failure:
    mov [dos_error],ax
failed:
    mov byte [exit_code],1
    cmp byte [phase],0
    je .no_phase
    call now
    mov edx,[phase_start]
    call elapsed
    cmp byte [phase],1
    jne .phase2
    mov [single_ticks],eax
    jmp .no_phase
.phase2:
    mov [sequential_ticks],eax
.no_phase:
    mov dx,msg_fail
    call puts
report:
    call print_single
    mov dx,msg_seq
    call puts
    mov eax,[sequential_bytes]
    call print_u32
    mov dx,msg_ticks
    call puts
    mov eax,[sequential_ticks]
    call print_u32
    mov dx,msg_crc
    call puts
    mov eax,[sequential_crc]
    not eax
    call print_hex32
    mov dx,msg_phase
    call puts
    movzx eax,byte [phase]
    call print_u32
    mov dx,msg_cylinder
    call puts
    movzx eax,word [packet_cylinder]
    call print_u32
    mov dx,msg_head
    call puts
    movzx eax,word [packet_head]
    call print_u32
    mov dx,msg_sector
    call puts
    movzx eax,word [packet_sector]
    call print_u32
    mov dx,msg_completed
    call puts
    movzx eax,word [packet_count]
    call print_u32
    call print_errors
    call cleanup
    mov al,[exit_code]
    mov ah,4ch
    int 21h
print_single:
    mov dx,msg_single_bytes
    call puts
    mov eax,[single_bytes]
    call print_u32
    mov dx,msg_ticks
    call puts
    mov eax,[single_ticks]
    call print_u32
    mov dx,msg_crc
    call puts
    mov eax,[single_crc]
    not eax
    call print_hex32
    ret
exit_code db 0
drive db 0
phase db 0
remaining dw 0
requested dw 0
lba dw 0
phase_start dd 0
single_ticks dd 0
sequential_ticks dd 0
single_bytes dd 0
sequential_bytes dd 0
single_crc dd 0ffffffffh
sequential_crc dd 0ffffffffh
packet:
    db 0
packet_head dw 0
packet_cylinder dw 0
packet_sector dw 0
packet_count dw 0
packet_buffer dw buffer,0
params:
    db 1
    times 127 db 0
msg_start db 'RAWBEN START read-only: 16 repeated sectors, then 256 sequential sectors',13,10,'$'
msg_single db 'RAWBEN single phase complete$'
msg_done db 'RAWBEN DONE PASS$'
msg_fail db 'RAWBEN DONE FAIL$'
msg_single_bytes db ' single_bytes=$'
msg_seq db ' seq_bytes=$'
msg_ticks db ' ticks=$'
msg_crc db ' crc32=$'
msg_phase db ' phase=$'
msg_cylinder db ' cylinder=$'
msg_head db ' head=$'
msg_sector db ' sector0=$'
msg_completed db ' packet_count=$'
msg_usage db 'Usage: RAWBEN D:',13,10,'Error 65535=arguments, 65534=short read, 65533=geometry, 65532=critical error, 65531=cancelled.',13,10,'$'
%include 'BENCHLIB.INC'
align 4
buffer times 18*512 db 0
stack_space times 2048 db 0
stack_end:
