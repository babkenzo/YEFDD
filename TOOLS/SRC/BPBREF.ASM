bits 16
cpu 386
org 100h
jmp start
driver_strategy dd 0
driver_interrupt dd 0
packet times 30 db 0
start:
 push cs
 pop ds
 push cs
 pop es
 cld
 call find_driver
 jc failed
 mov al,2
 xor cx,cx
 xor dx,dx
 xor di,di
 call prepare_packet
 call invoke
 cmp ax,0100h
 jne failed
 mov dx,passmsg
 mov ah,9
 int 21h
 mov ax,4c00h
 int 21h
failed:
 mov dx,failmsg
 mov ah,9
 int 21h
 mov ax,4c01h
 int 21h
passmsg db 'BPBREF PASS: resident BUILD BPB completed.',13,10,'$'
failmsg db 'BPBREF FAIL: driver missing or BUILD BPB failed.',13,10,'$'
find_driver:
    mov ah,52h
    int 21h
    add bx,22h
    jc .bad
    mov bp,128
.next:
    cmp bx,0ffc9h
    ja .bad
    test word [es:bx+4],8000h
    jnz .advance
    cmp dword [es:bx+0bh],'YEFD'
    jne .advance
    cmp dword [es:bx+1eh],'SPD4'
    jne .advance
    cmp word [es:bx+22h],3
    je .abi_ok
    cmp word [es:bx+22h],4
    jne .advance
.abi_ok:
    cmp dword [es:bx+30h],'RDM1'
    jne .advance
    cmp word [es:bx+34h],1ah
    jne .advance
    mov ax,[es:bx+6]
    mov [driver_strategy],ax
    mov [driver_strategy+2],es
    mov ax,[es:bx+8]
    mov [driver_interrupt],ax
    mov [driver_interrupt+2],es
    clc
    ret
.advance:
    mov ax,[es:bx]
    mov dx,[es:bx+2]
    cmp ax,0ffffh
    je .bad
    mov es,dx
    mov bx,ax
    dec bp
    jnz .next
.bad:
    stc
    ret

prepare_packet:
    push ax
    push cx
    push dx
    push di
    push cs
    pop es
    mov di,packet
    mov cx,30
    xor ax,ax
    rep stosb
    pop di
    pop dx
    pop cx
    pop ax
    mov byte [packet],30
    mov [packet+2],al
    mov [packet+0eh],di
    mov [packet+10h],cs
    mov [packet+12h],cx
    mov [packet+14h],dx
    ret
invoke:
    push cs
    pop es
    mov bx,packet
    call far [driver_strategy]
    call far [driver_interrupt]
    mov ax,[packet+3]
    ret

