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
 jne usage
 inc si
 call skip_spaces
 cmp byte [si],13
 jne usage
 mov ax,cs
 mov [buffer_ptr+2],ax
 mov dx,banner
 call puts
 call now
 mov [start_tick],eax
.next:
 mov byte [phase],0
 mov word [track_head],0
 mov word [track_cylinder],0
 mov word [track_sector],0
 call read_one
 jc failed
 mov byte [phase],1
 mov word [track_head],1
 mov word [track_cylinder],38
 mov word [track_sector],8
 call read_one
 jc failed
 inc word [pairs]
 cmp word [pairs],16
 jb .next
 mov dx,passmsg
 call puts
 jmp report
usage:
 mov word [dos_error],0ffffh
 jmp failed
read_one:
 mov word [track_count],1
 mov dx,packet
 movzx bx,byte [drive]
 mov cx,0861h
 mov ax,440dh
 int 21h
 jc .out
 cmp word [track_count],1
 je .out
 mov ax,0fffeh
 stc
.out:
 ret
failed:
 mov [dos_error],ax
 mov byte [exitcode],1
 mov dx,failmsg
 call puts
report:
 call now
 mov edx,[start_tick]
 call elapsed
 mov [elapsed_ticks],eax
 mov dx,pairsmsg
 call puts
 movzx eax,word [pairs]
 call print_u32
 mov dx,phasemsg
 call puts
 movzx eax,byte [phase]
 call print_u32
 mov dx,ticksmsg
 call puts
 mov eax,[elapsed_ticks]
 call print_u32
 call print_errors
 call cleanup
 mov al,[exitcode]
 mov ah,4ch
 int 21h
packet db 0
track_head dw 0
track_cylinder dw 0
track_sector dw 0
track_count dw 1
buffer_ptr dw buffer,0
drive db 0
phase db 0
pairs dw 0
exitcode db 0
start_tick dd 0
elapsed_ticks dd 0
banner db 'SEEKTEST read-only: alternate LBA0 and1394(C38/H1/R9),16 pairs',13,10,'$'
passmsg db 'SEEKTEST PASS','$'
failmsg db 'SEEKTEST FAIL','$'
pairsmsg db ' pairs=','$'
phasemsg db ' phase=','$'
ticksmsg db ' ticks=','$'
%include 'BENCHLIB.INC'
align 4
buffer times 512 db 0
stack times 2048 db 0
stack_end:
