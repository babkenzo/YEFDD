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
 mov [file1],al
 mov [file2],al
 mov [dir1],al
 cmp byte [si],':'
 jne usage
 inc si
 call skip_spaces
 cmp byte [si],13
 jne usage
 mov byte [stage],1
 mov dx,file1
 xor cx,cx
 mov ax,5b00h
 int 21h
 jc fail
 mov [handle],ax
 mov byte [owned],1
 mov word [mask],0a55ah
 call pattern
 call write_buffer
 jc fail
 call close_handle
 jc fail
 call read_compare
 jc fail
 ; Only the file exclusively created above is reopened for replacement.
 mov byte [stage],2
 mov dx,file1
 mov ax,3d02h
 int 21h
 jc fail
 mov [handle],ax
 mov word [mask],05aa5h
 call pattern
 call write_buffer
 jc fail
 call close_handle
 jc fail
 mov ah,0dh
 int 21h
 call read_compare
 jc fail
 mov byte [stage],3
 push cs
 pop es
 mov dx,file1
 mov di,file2
 mov ah,56h
 int 21h
 jc fail
 mov byte [renamed],1
 mov dx,file2
 mov ah,41h
 int 21h
 jc fail
 mov byte [owned],0
 mov byte [stage],4
 mov dx,dir1
 mov ah,39h
 int 21h
 jc fail
 mov byte [dir_owned],1
 mov dx,dir1
 mov ah,3ah
 int 21h
 jc fail
 mov byte [dir_owned],0
 cmp byte [critical_seen],0
 jne mismatch
 cmp byte [break_seen],0
 jne mismatch
 mov dx,passmsg
 call puts
 call cleanup
 mov ax,4c00h
 int 21h
pattern:
 push cs
 pop es
 mov di,buffer
 xor bx,bx
 mov cx,8192
.p:
 mov ax,bx
 imul ax,73
 xor ax,[mask]
 stosw
 inc bx
 loop .p
 ret
write_buffer:
 mov bx,[handle]
 mov dx,buffer
 mov cx,16384
 mov ah,40h
 int 21h
 jc .done
 cmp ax,16384
 jne .short
 clc
.done: ret
.short:
 mov ax,0fffeh
 stc
 ret
close_handle:
 mov bx,[handle]
 mov word [handle],-1
 mov ah,3eh
 int 21h
 ret
read_compare:
 mov dx,file1
 mov ax,3d00h
 int 21h
 jc .done
 mov [handle],ax
 mov bx,ax
 mov dx,readbuf
 mov cx,16384
 mov ah,3fh
 int 21h
 jc .done
 cmp ax,16384
 jne .bad
 push cs
 pop es
 mov si,buffer
 mov di,readbuf
 mov cx,8192
 cld
 repe cmpsw
 jne .bad
 mov bx,[handle]
 mov dx,extra
 mov cx,1
 mov ah,3fh
 int 21h
 jc .done
 test ax,ax
 jnz .bad
 call close_handle
.done: ret
.bad:
 mov ax,0fffdh
 stc
 ret
usage:
 mov ax,0ffffh
 jmp fail
mismatch:
 mov ax,0fffdh
fail:
 mov [dos_error],ax
 mov bx,[handle]
 cmp bx,-1
 je .closed
 mov ah,3eh
 int 21h
.closed:
 mov dx,failmsg
 call puts
 movzx eax,byte [stage]
 call print_u32
 call print_errors
 call cleanup
 mov ax,4c01h
 int 21h
handle dw -1
mask dw 0
stage db 0
owned db 0
renamed db 0
dir_owned db 0
extra db 0
file1 db 'D:\SPD_COH.BIN',0
file2 db 'D:\SPD_CO2.BIN',0
dir1 db 'D:\SPD_DIR',0
passmsg db 'FINALCHK PASS: 16K create/read, replacement/read, rename/delete, mkdir/rmdir.',13,10,'$'
failmsg db 'FINALCHK FAIL stage=$'
%include 'BENCHLIB.INC'
align 4
buffer times 16384 db 0
readbuf times 16384 db 0
stack times 2048 db 0
stack_end:
