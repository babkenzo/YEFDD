; FATBAD.COM -- read-only first-FAT bad-cluster inspection for YEFDD.
; Build: nasm -f bin fatbad.asm -o FATBAD.COM
; Usage: FATBAD D:
; Only INT21 IOCTL0860(parameters) and0861(read track) reach the drive.
; No write/format/port access or DOS drive-table changes. Temporary INT23/24
; handlers are restored before output/termination on every installed path.
bits 16
cpu 386
org 100h
    jmp start
start:
    cli
    mov ax,cs
    mov ss,ax
    mov sp,stack_top
    mov ds,ax
    mov es,ax
    cld
    sti
    call parse_drive
    jc usage
    call install_handlers
    mov dx,parameters
    movzx bx,byte [drive]
    mov cx,0860h
    mov ax,440dh
    int 21h
    push cs
    pop ds
    jc dos_failure
    call validate_geometry
    jc geometry_failure
    cmp byte [break_seen],0
    jne cancelled
    mov [read_buffer_segment],cs
    mov dx,read_packet
    movzx bx,byte [drive]
    mov cx,0861h
    mov ax,440dh
    int 21h
    push cs
    pop ds
    jc dos_failure
    cmp word [read_count],9
    jne short_failure
    cmp byte [critical_seen],0
    jne critical_failure
    cmp byte [break_seen],0
    jne cancelled
    call restore_handlers
    cmp byte [fat_buffer],0f0h
    jne fat_failure
    cmp word [fat_buffer+1],0ffffh
    jne fat_failure
    mov dx,title
    call puts
    mov word [cluster],2
.scan:
    mov ax,[cluster]
    mov si,fat_buffer
    call fat12_entry
    cmp ax,0ff7h
    jne .next
    inc word [bad_count]
    mov dx,msg_cluster
    call puts
    movzx eax,word [cluster]
    call print_u32
    mov dx,msg_lba
    call puts
    mov ax,[cluster]
    add ax,31                    ; data starts at33, cluster2
    mov [bad_lba],ax
    movzx eax,ax
    call print_u32
    mov dx,msg_head
    call puts
    mov ax,[bad_lba]
    xor dx,dx
    mov bx,18
    div bx
    mul bx
    movzx eax,ax
    call print_u32
    call newline
.next:
    inc word [cluster]
    cmp word [cluster],2848
    jbe .scan
    mov dx,msg_total
    call puts
    movzx eax,word [bad_count]
    call print_u32
    call newline
    mov ax,4c00h
    int 21h

parse_drive:
    xor cx,cx
    mov cl,[80h]
    cmp cx,127
    ja .bad
    mov si,81h
    call .spaces
    jcxz .bad
    lodsb
    dec cx
    and al,0dfh
    cmp al,'A'
    jb .bad
    cmp al,'Z'
    ja .bad
    sub al,'A'-1
    mov [drive],al
    jcxz .good
    cmp byte [si],':'
    jne .tail
    inc si
    dec cx
.tail:
    call .spaces
    or cx,cx
    jnz .bad
.good:
    clc
    ret
.spaces:
    jcxz .return
    cmp byte [si],' '
    je .skip
    cmp byte [si],9
    jne .return
.skip:
    inc si
    dec cx
    jmp .spaces
.return:
    ret
.bad:
    stc
    ret

validate_geometry:
    cmp word [parameters+7],512
    jne .bad
    cmp byte [parameters+9],1      ; sectors/cluster
    jne .bad
    cmp word [parameters+10],1     ; reserved
    jne .bad
    cmp byte [parameters+12],2     ; FAT copies
    jne .bad
    cmp word [parameters+13],224   ; root entries =>14 root sectors
    jne .bad
    cmp word [parameters+15],2880
    jne .bad
    cmp byte [parameters+17],0f0h
    jne .bad
    cmp word [parameters+18],9     ; FAT sectors
    jne .bad
    cmp word [parameters+20],18
    jne .bad
    cmp word [parameters+22],2
    jne .bad
    clc
    ret
.bad:
    stc
    ret

; Protect the short read window against both critical errors and an
; asynchronous Ctrl-C exit leaving a handler pointing to freed memory.
install_handlers:
    mov ax,3523h
    int 21h
    mov [old23],bx
    mov [old23+2],es
    mov ax,3524h
    int 21h
    mov [old24],bx
    mov [old24+2],es
    mov dx,break_handler
    mov ax,2523h
    int 21h
    mov byte [hook23],1
    mov dx,critical_handler
    mov ax,2524h
    int 21h
    mov byte [hook24],1
    ret
restore_handlers:
    cmp byte [hook24],0
    je .break
    push ds
    lds dx,[old24]
    mov ax,2524h
    int 21h
    pop ds
    mov byte [hook24],0
.break:
    cmp byte [hook23],0
    je .done
    push ds
    lds dx,[old23]
    mov ax,2523h
    int 21h
    pop ds
    mov byte [hook23],0
.done:
    ret
break_handler:
    mov byte [cs:break_seen],1
    iret
critical_handler:
    mov byte [cs:critical_seen],1
    mov [cs:critical_code],di
    mov al,3                      ; FAIL, never prompt/retry/write
    iret

usage:
    mov dx,msg_usage
    jmp error_exit
dos_failure:
    mov [dos_error],ax
    call restore_handlers
    mov dx,msg_dos_error
    call puts
    movzx eax,word [dos_error]
    call print_u32
    mov dx,msg_critical
    call puts
    movzx eax,word [critical_code]
    call print_u32
    call newline
    jmp exit_failed
geometry_failure:
    mov dx,msg_geometry
    jmp cleanup_error
short_failure:
    mov dx,msg_short
    jmp cleanup_error
critical_failure:
    mov dx,msg_critical_failure
    jmp cleanup_error
cancelled:
    mov dx,msg_cancelled
cleanup_error:
    push dx
    call restore_handlers
    pop dx
error_exit:
    call puts
exit_failed:
    mov ax,4c01h
    int 21h
fat_failure:
    mov dx,msg_fat
    jmp error_exit
puts:
    pushad
    mov ah,9
    int 21h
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
%include "FAT12.INC"

drive: db 0
cluster: dw 2
bad_lba: dw 0
bad_count: dw 0
dos_error: dw 0
old23: dd 0
old24: dd 0
hook23: db 0
hook24: db 0
break_seen: db 0
critical_seen: db 0
critical_code: dw 0
number_text: times 11 db 0
parameters:
    db 1                           ; current BPB
    times 127 db 0
read_packet:
    db 0
    dw 0,0,1                       ; head0,cylinder0,zero-based sector1=LBA1
read_count: dw 9
    dw fat_buffer
read_buffer_segment: dw 0
title: db 'FATBAD: first FAT, clusters2..2848, read-only.',13,10,'$'
msg_cluster: db 'cluster=', '$'
msg_lba: db ' LBA=', '$'
msg_head: db ' headbase=', '$'
msg_total: db 'FATBAD: marked bad clusters=', '$'
msg_usage: db 'Usage: FATBAD D:',13,10,'$'
msg_geometry: db 'FATBAD: requires FAT12 512/SPC1/res1/FATs2/FAT9/root224/2880/18/2.',13,10,'$'
msg_short: db 'FATBAD: short FAT read; no entries interpreted.',13,10,'$'
msg_fat: db 'FATBAD: FAT reserved prefix is not F0FFFF; no entries interpreted.',13,10,'$'
msg_dos_error: db 'FATBAD: DOS IOCTL error=', '$'
msg_critical: db ' critical_code=', '$'
msg_critical_failure: db 'FATBAD: critical error; no entries interpreted.',13,10,'$'
msg_cancelled: db 'FATBAD: cancelled after read; no entries interpreted.',13,10,'$'
msg_newline: db 13,10,'$'
align 2
fat_buffer: times 9*512 db 0
stack_space: times 2048 db 0
stack_top:
times -((stack_top-$$+100h+15)/10000h) db 0
