; Non-destructive FORMAT capability/current-geometry/status query.
; Adapted from the previously exercised v3 FMTQUERY, adding drive argument
; parsing and matching 720K/1.44M geometry checks. Never sends actualformat.
; NASM -f bin fmtquery.asm -o FMTQUERY.COM
bits 16
cpu 386
org 100h
start:
    push cs
    pop ds
    cld
    xor cx,cx
    mov cl,[80h]
    mov si,81h
.skip:
    test cx,cx
    jz near usage
    lodsb
    dec cx
    cmp al,' '
    je .skip
    cmp al,9
    je .skip
    and al,0dfh
    cmp al,'A'
    jb usage
    cmp al,'Z'
    ja usage
    mov [letter],al
    sub al,'A'-1
    xor ah,ah
    mov [drive_number],ax
    jcxz .parsed
    cmp byte [si],':'
    jne .trailing
    inc si
    dec cx
.trailing:
    jcxz .parsed
    lodsb
    dec cx
    cmp al,' '
    je .trailing
    cmp al,9
    je .trailing
    jmp usage
.parsed:
    mov byte [stage],1
    mov ax,4411h
    mov bx,[drive_number]
    mov cx,0842h
    int 21h
    jc fail
    mov [cap_ax],ax
    or al,al                    ; DOS7 may leave AH scratch
    jnz fail
    mov byte [stage],2
    mov byte [params],1         ; current BPB; no set-parameters request
    mov dx,params
    mov ax,440dh
    mov bx,[drive_number]
    mov cx,0860h
    int 21h
    jc fail
    cmp byte [params+1],7
    jne bad_geometry
    cmp word [params+4],80
    jne bad_geometry
    cmp word [params+7],512
    jne bad_geometry
    cmp word [params+22],2
    jne bad_geometry
    cmp word [params+20],18
    je .hd
    cmp word [params+20],9
    jne bad_geometry
    cmp word [params+15],1440
    jne bad_geometry
    mov word [density],3237h
    mov byte [density+2],'0'
    mov byte [density+3],'K'
    mov byte [density+4],'$'
    jmp .query
.hd:
    cmp word [params+15],2880
    jne bad_geometry
.query:
    mov byte [stage],3
    mov byte [status],1         ; 0842 special bit0=1: STATUS ONLY
    mov dx,status
    mov ax,440dh
    mov bx,[drive_number]
    mov cx,0842h
    int 21h
    jc fail
    cmp byte [status],0
    jne bad_status
    mov dx,passmsg
    mov ah,9
    int 21h
    mov dx,density
    mov ah,9
    int 21h
    mov dx,pass_tail
    mov ah,9
    int 21h
    mov bx,[cap_ax]
    call hexword
    mov dx,nl
    mov ah,9
    int 21h
    mov ax,4c00h
    int 21h
bad_geometry:
    mov ax,0fffeh
    jmp fail
bad_status:
    mov ax,0fffdh
fail:
    mov [err],ax
    mov dx,failmsg
    mov ah,9
    int 21h
    xor bx,bx
    mov bl,[stage]
    call hexword
    mov bx,[err]
    call hexword
    mov dx,nl
    mov ah,9
    int 21h
    mov ax,4c01h
    int 21h
usage:
    mov dx,usage_msg
    mov ah,9
    int 21h
    mov ax,4c01h
    int 21h
hexword:
    mov cx,4
.hex:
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
    loop .hex
    mov dl,' '
    int 21h
    ret
passmsg: db 'PASS: '
letter: db '?',': FORMAT capability/current '
    db '$'
density: db '1.44M','$'
pass_tail: db ' parameters/status query. No format performed. Capability AX=','$'
failmsg: db 'FAIL: FORMAT query stage/AX=','$'
usage_msg: db 'Usage: FMTQUERY D:',13,10,'STATUS ONLY; no formatting or sector writes.',13,10,'$'
nl: db 13,10,'$'
drive_number: dw 0
stage: db 0
err: dw 0
cap_ax: dw 0
params: times 112 db 0
status: db 1
    dw 0,0
