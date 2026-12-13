; Common support for standalone 386 real-mode DOS benchmark tools.
; INT 24h is converted to FAIL; the old vector and verify flag are restored.
setup:
    push cs
    pop ds
    push cs
    pop es
    mov ah,54h
    int 21h
    mov [old_verify],al
    mov ax,3524h
    int 21h
    mov [old24],bx
    mov [old24+2],es
    push cs
    pop es
    mov dx,critical_handler
    mov ax,2524h
    int 21h
    mov ax,3523h
    int 21h
    mov [old23],bx
    mov [old23+2],es
    push cs
    pop es
    mov dx,break_handler
    mov ax,2523h
    int 21h
    mov byte [hooked],1
    call make_crc_table
    ret
cleanup:
    cmp byte [hooked],0
    je .done
    mov al,[old_verify]
    mov ah,2eh
    int 21h
    push ds
    lds dx,[old24]
    mov ax,2524h
    int 21h
    pop ds
    push ds
    lds dx,[old23]
    mov ax,2523h
    int 21h
    pop ds
    mov byte [hooked],0
.done:
    ret
break_handler:
    mov byte [cs:break_seen],1
    iret
critical_handler:
    mov byte [cs:critical_seen],1
    mov [cs:critical_error],di
    mov [cs:critical_drive],al
    mov al,3
    iret
; Read the BIOS tick counter atomically without disturbing 32-bit registers.
now:
    push es
    push dx
    mov dx,40h
    mov es,dx
    pushf
    cli
    mov eax,[es:6ch]
    popf
    pop dx
    pop es
    ret
; EAX=current ticks, EDX=start ticks. Accounts for one midnight rollover.
elapsed:
    sub eax,edx
    jnc .done
    add eax,1800b0h
.done:
    ret
make_crc_table:
    pushad
    xor ebx,ebx
.outer:
    mov eax,ebx
    mov cx,8
.bit:
    shr eax,1
    jnc .next
    xor eax,0edb88320h
.next:
    loop .bit
    mov [crc_table+ebx*4],eax
    inc ebx
    cmp ebx,256
    jb .outer
    popad
    ret
; Input/output EAX=uncomplemented CRC32; input DS:SI bytes, CX length.
crc_update:
    push ebx
    push ecx
    push esi
    jcxz .done
.loop:
    mov bl,[si]
    xor bl,al
    movzx ebx,bl
    shr eax,8
    xor eax,[crc_table+ebx*4]
    inc si
    loop .loop
.done:
    pop esi
    pop ecx
    pop ebx
    ret
puts:
    push ax
    mov ah,9
    int 21h
    pop ax
    ret
newline:
    push dx
    mov dx,newline_text
    call puts
    pop dx
    ret
; EAX as unsigned decimal; preserve all general registers.
print_u32:
    pushad
    mov di,number_text+10
    mov byte [di],'$'
    mov ebx,10
.more:
    xor edx,edx
    div ebx
    add dl,'0'
    dec di
    mov [di],dl
    test eax,eax
    jnz .more
    mov dx,di
    call puts
    popad
    ret
print_hex32:
    pushad
    mov ebx,eax
    mov cx,8
.more:
    rol ebx,4
    mov dl,bl
    and dl,15
    add dl,'0'
    cmp dl,'9'
    jbe .emit
    add dl,7
.emit:
    mov ah,2
    int 21h
    loop .more
    popad
    ret
; Print common error diagnostics; caller prints its DONE line first.
print_errors:
    mov dx,msg_dos_error
    call puts
    movzx eax,word [dos_error]
    call print_u32
    mov dx,msg_critical
    call puts
    movzx eax,byte [critical_seen]
    call print_u32
    mov dx,msg_crit_code
    call puts
    movzx eax,word [critical_error]
    call print_u32
    mov dx,msg_crit_drive
    call puts
    movzx eax,byte [critical_drive]
    call print_u32
    mov dx,msg_break
    call puts
    movzx eax,byte [break_seen]
    call print_u32
    mov dx,msg_verify
    call puts
    movzx eax,byte [old_verify]
    call print_u32
    call newline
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
; Parse a short DOS filename, accepting an optional pair of quotes.
; DS:SI command tail; DS:DI 128-byte output. CF on empty/overlong input.
parse_path:
    call skip_spaces
    xor bx,bx
    xor cx,cx
    cmp byte [si],34
    jne .loop
    inc si
    inc bl
.loop:
    mov al,[si]
    cmp al,13
    je .endline
    test al,al
    jz .endline
    test bl,bl
    jz .unquoted
    cmp al,34
    je .quote_end
    jmp .copy
.unquoted:
    cmp al,' '
    je .finish
    cmp al,9
    je .finish
.copy:
    cmp cx,126
    jae .bad
    mov [di],al
    inc di
    inc si
    inc cx
    jmp .loop
.quote_end:
    inc si
    jmp .finish
.endline:
    test bl,bl
    jnz .bad
.finish:
    mov byte [di],0
    test cx,cx
    jz .bad
    clc
    ret
.bad:
    stc
    ret
old24 dd 0
old23 dd 0
break_seen db 0
old_verify db 0
hooked db 0
critical_seen db 0
critical_error dw 0
critical_drive db 0ffh
dos_error dw 0
newline_text db 13,10,'$'
number_text times 11 db 0
msg_dos_error db ' dos_error=$'
msg_critical db ' critical=$'
msg_crit_code db ' critical_code=$'
msg_crit_drive db ' critical_drive=$'
msg_break db ' break=$'
msg_verify db ' verify=$'
align 4
crc_table times 256 dd 0
