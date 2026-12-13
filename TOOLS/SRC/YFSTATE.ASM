; YFSTATE: inspect YEFDD6 state and request history. No hardware access.
bits 16
cpu 386
org 100h
jmp start
banner db 'YEFDD ThinkPad DOS Stability - read-only state',13,10,'$'
missing db 'YFSTATE: no compatible resident YEFDD6 driver found.',13,10,'$'
invalid db 'YFSTATE: invalid diagnostic descriptor; nothing read.',13,10,'$'
columns db 13,10,'Seq  Cmd Len Status Count LBA/Fn BPB Chg Mot Fmt Rst Tmr',13,10,'$'
newline db 13,10,'$'
s_motor db 'Motor=$'
s_idle db ' Idle ticks=$'
s_busy db ' Active request=$'
s_reset db ' Needs reset=$'
s_bpb db 13,10,'BPB valid=$'
s_change db ' Changed=$'
s_format db ' FORMAT override=$'
s_access db ' Access=$'
s_open db 13,10,'Open count=$'
s_started db ' FORMAT started=$'
fields:
 dw s_motor
 db 20,1
 dw s_idle
 db 22,2
 dw s_busy
 db 24,1
 dw s_reset
 db 26,1
 dw s_bpb
 db 28,1
 dw s_change
 db 30,1
 dw s_format
 db 32,1
 dw s_access
 db 34,1
 dw s_open
 db 36,2
 dw s_started
 db 38,1
fields_end:
descriptor dw 0
resident_end dw 0
ring dw 0
ring_index dw 0
remaining dw 0
start:
 push cs
 pop ds
 cld
 mov dx,banner
 call puts
 mov ah,52h
 int 21h
 add bx,22h
 jc not_found
 mov di,bx
 mov cx,128
.scan:
 cmp di,0ffeeh
 ja not_found
 test word [es:di+4],8000h
 jnz .next
 or di,di
 jnz .next
 cmp word [es:0bh],4559h
 jne .next
 cmp word [es:0dh],4446h
 jne .next
 cmp word [es:0fh],3644h     ; 'D6'
 jne .next
 cmp dword [es:42h],31425453h ; STB1
 je .found
.next:
 cmp word [es:di],0ffffh
 je not_found
 les di,[es:di]
 loop .scan
 jmp not_found
.found:
 mov bx,[es:46h]
 cmp bx,48h
 jb bad_descriptor
 cmp bx,0ffd7h
 ja bad_descriptor
 cmp dword [es:bx],42415453h ; STAB
 jne bad_descriptor
 cmp word [es:bx+4],1
 jne bad_descriptor
 cmp word [es:bx+6],40
 jne bad_descriptor
 cmp word [es:bx+10],16
 jne bad_descriptor
 mov [descriptor],bx
 mov dx,[es:bx+8]
 mov [resident_end],dx
 mov ax,bx
 add ax,40
 cmp ax,dx
 ja bad_descriptor
 mov ax,[es:bx+12]
 mov [ring],ax
 add ax,512
 jc bad_descriptor
 cmp ax,dx
 ja bad_descriptor
 mov si,14
.check_pointer:
 mov di,[es:bx+si]
 cmp di,48h
 jb bad_descriptor
 inc di
 cmp di,dx
 jae bad_descriptor
 add si,2
 cmp si,40
 jb .check_pointer
 mov di,[es:bx+14]
 mov al,[es:di]
 cmp al,32
 jae bad_descriptor
 xor ah,ah
 mov [ring_index],ax
 mov di,[es:bx+16]
 mov al,[es:di]
 cmp al,32
 ja bad_descriptor
 mov [remaining],ax
 cmp al,32
 je .print
 mov word [ring_index],0
.print:
 mov si,fields
.field:
 lodsw
 mov dx,ax
 call puts
 lodsb
 xor ah,ah
 mov bx,[descriptor]
 add bx,ax
 mov di,[es:bx]
 lodsb
 cmp al,2
 mov ax,[es:di]
 je .word
 call hexbyte
 jmp .next_field
.word:
 call hexword
.next_field:
 cmp si,fields_end
 jb .field
 mov dx,columns
 call puts
.record:
 cmp word [remaining],0
 je success
 mov di,[ring_index]
 shl di,4
 add di,[ring]
 mov ax,[es:di]
 call hexword
 call space
 mov al,[es:di+2]
 call hexbyte
 call space
 mov al,[es:di+3]
 call hexbyte
 call space
 mov bx,4
.word_column:
 mov ax,[es:di+bx]
 call hexword
 call space
 add bx,2
 cmp bx,10
 jb .word_column
.byte_column:
 mov al,[es:di+bx]
 call hexbyte
 call space
 inc bx
 cmp bx,16
 jb .byte_column
 mov dx,newline
 call puts
 inc word [ring_index]
 and word [ring_index],31
 dec word [remaining]
 jmp .record
success:
 mov ax,4c00h
 int 21h
bad_descriptor:
 mov dx,invalid
 jmp error_exit
not_found:
 mov dx,missing
error_exit:
 call puts
 mov ax,4c01h
 int 21h
puts:
 push ax
 push es
 mov ah,9
 int 21h
 pop es
 pop ax
 ret
space:
 push ax
 push dx
 mov dl,' '
 mov ah,2
 int 21h
 pop dx
 pop ax
 ret
hexword:
 push ax
 mov al,ah
 call hexbyte
 pop ax
hexbyte:
 push ax
 shr al,4
 call nibble
 pop ax
 and al,15
nibble:
 push ax
 push dx
 cmp al,10
 sbb al,69h
 das
 mov dl,al
 mov ah,2
 int 21h
 pop dx
 pop ax
 ret
