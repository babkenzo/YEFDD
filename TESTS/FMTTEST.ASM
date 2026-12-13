; Safe mock: actual format.inc runs, but every IN/OUT is intercepted.
; NASM -I../src/ -f bin format_test.asm -o FMTTEST.COM
bits 16
cpu 386
org 100h
jmp start
fdc_needs_reset: db 0
fdc_ensure_ready:
 clc
 ret
%imacro out 2
 %ifidni %1,dx
  call mock_out
 %else
  nop ; recovery-port access, preserves registers and flags
 %endif
%endmacro
%imacro in 2
 call mock_in
%endmacro
%include "../SRC/FORMAT.INC"
%include "../SRC/RECOVERY.INC"
%unmacro out 2
%unmacro in 2
start:
 push cs
 pop ds
 cld
 mov dx,banner
 call puts
 call setup
 call invoke
 call expect_good
 call pass
 call setup
 mov word [arg_n],9
 mov word [sectors_per_track],9
 mov byte [fdc_rate],2
 mov word [arg_c],79
 mov byte [arg_h],0
 call build_ids
 call invoke
 call expect_good
 call pass
 call setup
 mov byte [m_changed],1
 call invoke
 call expect_good
 cmp word [m_clear],1
 jne fail
 call pass
 call setup
 mov byte [m_failonce],1
 call invoke
 call expect_good
 cmp word [m_resets],1
 jne fail
 cmp word [m_formats],2
 jne fail
 call pass
 call setup
 mov byte [m_wp],40h
 call invoke
 test word [actual_flags],1
 jz fail
 cmp byte [actual_error],0
 jne fail
 cmp word [m_commands_n],2
 jne fail
 cmp word [m_formats],0
 jne fail
 cmp word [m_payload_n],0
 jne fail
 cmp word [m_counts_n],0
 jne fail
 call pass
 call setup
 mov byte [input_ids+6],18
 call invoke
 mov al,8
 call expect_bad
 call pass
 call setup
 mov byte [input_ids+3],3
 call invoke
 mov al,8
 call expect_bad
 call pass
 call setup
 mov byte [input_ids],7
 call invoke
 mov al,8
 call expect_bad
 call pass
 call setup
 mov byte [input_ids+1],0
 call invoke
 mov al,8
 call expect_bad
 call pass
 call setup
 mov byte [input_ids+2],0
 call invoke
 mov al,8
 call expect_bad
 call pass
 call setup
 mov byte [input_ids+2],19
 call invoke
 mov al,8
 call expect_bad
 call pass
 call setup
 mov word [arg_c],80
 call invoke
 mov al,7
 call expect_bad
 call pass
 call setup
 mov byte [arg_h],2
 call invoke
 mov al,7
 call expect_bad
 call pass
 call setup
 mov word [arg_n],8
 call invoke
 mov al,7
 call expect_bad
 call pass
 call setup
 mov word [sectors_per_track],9
 call invoke
 mov al,7
 call expect_bad
 call pass
 call setup
 mov byte [fdc_rate],2
 call invoke
 mov al,7
 call expect_bad
 call pass
 call setup
 mov word [heads],1
 call invoke
 mov al,7
 call expect_bad
 call pass
 mov dx,all_pass
 call puts
 mov ax,4c00h
 int 21h
setup:
 push cs
 pop ds
 push cs
 pop es
 mov di,m_start
 mov cx,m_end-m_start
 xor ax,ax
 cld
 rep stosb
 mov word [hw_port],320h
 mov word [heads],2
 mov word [sectors_per_track],18
 mov byte [fdc_rate],0
 mov word [arg_c],6
 mov byte [arg_h],1
 mov word [arg_n],18
 call build_ids
 ret
build_ids:
 push cs
 pop es
 mov di,input_ids
 mov cx,[arg_n]
.record:
 mov al,[arg_c]
 stosb
 mov al,[arg_h]
 stosb
 mov al,cl
 stosb
 mov al,2
 stosb
 loop .record
 ret
invoke:
 push cs
 pop es
 mov di,input_ids
 mov ax,[arg_c]
 mov dl,[arg_h]
 mov cx,[arg_n]
 call hw_format_track
 mov [actual_error],al
 pushf
 pop word [actual_flags]
 push cs
 pop es
 ret
expect_bad:
 cmp al,[actual_error]
 jne fail
 test word [actual_flags],1
 jz fail
 cmp word [m_ports],0
 jne fail
 cmp word [m_commands_n],0
 jne fail
 cmp word [m_counts_n],0
 jne fail
 cmp word [m_payload_n],0
 jne fail
 cmp word [m_formats],0
 jne fail
 ret
expect_good:
 test word [actual_flags],1
 jnz fail
 cmp word [m_errors],0
 jne fail
 cmp word [m_commands_n],8
 jne fail
 mov al,[arg_h]
 shl al,2
 cmp byte [m_commands],4
 jne fail
 cmp al,[m_commands+1]
 jne fail
 cmp byte [m_commands+2],4dh
 jne fail
 cmp al,[m_commands+3]
 jne fail
 cmp byte [m_commands+4],2
 jne fail
 mov al,[arg_n]
 cmp al,[m_commands+5]
 jne fail
 mov al,6ch
 cmp word [arg_n],18
 je .gap
 mov al,50h
.gap:
 cmp al,[m_commands+6]
 jne fail
 cmp byte [m_commands+7],0f6h
 jne fail
 cmp word [m_counts_n],2
 jne fail
 mov ax,[arg_n]
 shl ax,2
 cmp ax,[m_payload_n]
 jne fail
 dec ax
 cmp ax,[m_counts]
 jne fail
 cmp ax,[m_counts+2]
 jne fail
 mov cx,[arg_n]
 shl cx,2
 mov si,input_ids
 mov di,m_payload
 cld
 repe cmpsb
 jne fail
 ret
pass:
 mov dx,pass_msg
 call puts
 mov al,[case_n]
 call hexbyte
 mov dx,cf_msg
 call puts
 mov ax,[actual_flags]
 and al,1
 call hexbyte
 mov dx,al_msg
 call puts
 mov al,[actual_error]
 call hexbyte
 mov dx,nl
 call puts
 inc byte [case_n]
 ret
fail:
 mov dx,fail_msg
 call puts
 mov al,[case_n]
 call hexbyte
 mov dx,cf_msg
 call puts
 mov ax,[actual_flags]
 and al,1
 call hexbyte
 mov dx,al_msg
 call puts
 mov al,[actual_error]
 call hexbyte
 mov dx,nl
 call puts
 mov ax,4c01h
 int 21h
; No actual I/O instructions in the helpers below.
mock_out:
 pushf
 pusha
 inc word [m_ports]
 mov bx,[hw_port]
 add bx,6
 cmp dx,bx
 jne .control
 mov bx,[m_payload_n]
 cmp bx,72
 jae .bad
 mov [m_payload+bx],al
 inc word [m_payload_n]
 jmp .done
.control:
 inc bx
 cmp dx,bx
 jne .bad
 cmp al,[fdc_rate]
 je .done
.bad:
 inc word [m_errors]
.done:
 popa
 popf
 ret
mock_in:
 pushf
 push bx
 mov bx,[hw_port]
 add bx,4
 cmp dx,bx
 jne .buffer_complete
 mov al,0d0h
 cmp word [m_input],8 ; SENSE byte plus seven FORMAT results
 jb .done
.buffer_complete:
 mov al,80h
.done:
 pop bx
 popf
 ret
hw_change:
 mov al,1
 cmp byte [m_changed],0
 je .done
 mov al,0ffh
.done:
 clc
 ret
fdc_clear_change:
 inc word [m_clear]
 mov byte [m_changed],0
 jmp mock_clobber
fdc_seek:
 inc word [m_seeks]
mock_clobber:
 mov ax,1234h
 mov es,ax
 mov si,5678h
 mov di,9abch
 mov cx,0def0h
 mov dx,1122h
 xor ax,ax
 clc
 ret
fdc_out:
 push bx
 mov bx,[m_commands_n]
 cmp bx,32
 jae .bad
 mov [m_commands+bx],al
 inc word [m_commands_n]
 cmp al,4dh
 jne .done
 inc word [m_formats]
 jmp .done
.bad:
 inc word [m_errors]
.done:
 pop bx
 clc
 ret
; Result FIFO handshake has its own actual-code tests.
fdc_result_in:
fdc_in:
 push bx
 mov bx,[m_input]
 xor al,al
 or bx,bx
 jnz .result
 mov al,[m_wp]
 jmp .done
.result:
 cmp bx,7
 jne .maybe_error
 mov al,2 ; result N for 512-byte sectors
 jmp .done
.maybe_error:
 cmp byte [m_failonce],0
 je .done
 cmp bx,1
 jne .st1
 mov al,40h
 jmp .done
.st1:
 cmp bx,2
 jne .done
 mov al,1
.done:
 inc word [m_input]
 pop bx
 clc
 ret
fdc_count:
 push bx
 mov bx,[m_counts_n]
 cmp bx,2
 jae .bad
 shl bx,1
 mov [m_counts+bx],ax
 inc word [m_counts_n]
 jmp .done
.bad:
 inc word [m_errors]
.done:
 pop bx
 ret
fdc_reset:
 inc word [m_resets]
 mov byte [m_failonce],0
 mov word [m_commands_n],0
 mov word [m_payload_n],0
 mov word [m_counts_n],0
 mov word [m_input],0
 jmp mock_clobber
hw_io_delay:
wait_begin:
 ret
wait_expired:
 clc
 ret
puts:
 push ax
 mov ah,9
 int 21h
 pop ax
 ret
putc:
 push ax
 push dx
 mov dl,al
 mov ah,2
 int 21h
 pop dx
 pop ax
 ret
hexbyte:
 push ax
 push bx
 mov bl,al
 shr al,4
 call nibble
 mov al,bl
 and al,0fh
 call nibble
 pop bx
 pop ax
 ret
nibble:
 add al,'0'
 cmp al,'9'
 jbe .emit
 add al,7
.emit:
 call putc
 ret
banner db 'FMTTEST: all hardware access mocked.',13,10,'$'
pass_msg db 'PASS case $'
fail_msg db 'FAIL case $'
cf_msg db ' CF=$'
al_msg db ' AL=$'
nl db 13,10,'$'
all_pass db 'PASS: all 17 low-level FORMAT tests.',13,10,'$'
case_n db 0
actual_error db 0
actual_flags dw 0
arg_c dw 6
arg_h db 1
arg_n dw 18
hw_port dw 320h
heads dw 2
sectors_per_track dw 18
fdc_rate db 0
hw_error db 0
rw_cylinder db 0
rw_head db 0
fdc_cylinder db 0
fdc_result times 7 db 0
fdc_bcsr db 0
fdc_msr db 0
input_ids times 72 db 0
m_start:
m_ports dw 0
m_commands_n dw 0
m_commands times 32 db 0
m_payload_n dw 0
m_payload times 72 db 0
m_counts_n dw 0
m_counts dw 0,0
m_input dw 0
m_wp db 0
m_changed db 0
m_failonce db 0
m_errors dw 0
m_resets dw 0
m_formats dw 0
m_clear dw 0
m_seeks dw 0
m_end:

; Cache invalidation is covered in TESTGUARD.
cache_invalidate: ret
