; TESTFIFO: actual strict result reader, RAM-only I/O protocol tests.
; NASM -I../src/ -f bin TESTFIFO.ASM -o TESTFIFO.COM
; Every IN/OUT is replaced at assembly time. No disk/controller access.
bits 16
cpu 386
org 100h
%define YEFDD_SPEED_STATS 1
    jmp test_start

%imacro in 2
    %ifidni %1,al
        %ifidni %2,dx
            call mock_in
        %else
            %error Unexpected_IN_port
        %endif
    %else
        %error Unexpected_IN_register
    %endif
%endmacro
%imacro out 2
    ; No real output instruction is assembled.
%endmacro

%include "../SRC/RECOVERY.INC"
%include "../SRC/RESULTIO.INC"

hw_io_delay:
    ret                         ; preserves AX and all caller registers
wait_begin:
    mov word [wait_remaining],4
    ret
wait_expired:
    dec word [wait_remaining]
    jz .timeout
    clc
    ret
.timeout:
    stc
    ret

; Behave like IN AL,DX: preserve all registers except AL and all FLAGS.
mock_in:
    pushf
    push ax
    push bx
    push si
    mov bx,[hw_port]
    add bx,4
    cmp dx,bx
    je .status
    inc bx
    cmp dx,bx
    je .fifo
    inc word [unexpected_reads]
    xor al,al
    jmp .done
.status:
    inc word [status_reads]
    mov si,[status_index]
    cmp si,[status_length]
    jae .default
    inc word [status_index]
    add si,[status_pointer]
    mov al,[si]
    jmp .done
.default:
    mov al,0                    ; a finite stream becomes not ready
    jmp .done
.fifo:
    inc word [data_reads]
    mov al,[data_value]
.done:
    mov [mock_value],al
    pop si
    pop bx
    pop ax
    mov al,[mock_value]
    popf
    ret

hw_port: dw 0320h
fdc_result: times 7 db 0
fdc_last_msr: db 0
hw_error: db 0
status_pointer: dw 0
status_length: dw 0
status_index: dw 0
status_reads: dw 0
data_reads: dw 0
unexpected_reads: dw 0
wait_remaining: dw 0
data_value: db 0
mock_value: db 0
expected_cf: db 0
expected_data_reads: db 0
expected_al: db 0
expected_status_reads: dw 0
expected_false_ready: dw 0
returned_al: db 0
returned_flags: dw 0
case_pointer: dw cases
test_number: db 1

s_valid: db 0d0h,0d0h
s_dddf: db 0ddh,0dfh,0d0h,0d0h
s_exec: db 0f0h,0d0h,0d0h
s_second: db 0d0h,0ddh,0d0h,0d0h
s_repeat_second: db 0d0h,0f0h,0d0h,0f0h,0d0h,0f0h,0d0h,0f0h
s_d1: db 0d1h,0d0h,0d0h
s_two_second: db 0d0h,0dfh,0d0h,0ddh,0d0h,0d0h
s_ff: db 0ffh,0d0h,0d0h

; stream, length, status reads, false-ready count; CF, FIFO reads, value, AL
cases:
    dw s_valid,2,2,0
    db 0,1,5ah,5ah             ; two D0 samples read precisely one byte
    dw s_dddf,4,4,2
    db 0,1,0a9h,0a9h           ; reject DD/DF prefixes, then accept D0/D0
    dw s_exec,3,3,0
    db 0,1,33h,33h             ; F0 execution phase cannot consume FIFO
    dw s_second,4,4,1
    db 0,1,44h,44h             ; second sample invalid; poll again
    dw s_valid,0,4,0
    db 1,0,55h,0               ; never ready: bounded timeout, no FIFO read
    dw s_repeat_second,8,8,0
    db 1,0,66h,0               ; unstable second samples also time out
    dw s_d1,3,3,1
    db 0,1,77h,77h             ; exact D0 required, even one active-unit bit
    dw s_two_second,6,6,2
    db 0,1,88h,88h             ; two rejected second samples, then success
    dw s_ff,3,3,0
    db 0,1,99h,99h             ; FF bus value is not result-ready
    dw s_valid,2,2,0
    db 0,1,0d0h,0d0h           ; returned data D0 must survive delay/mock
cases_end:
CASE_COUNT equ (cases_end-cases)/12
passed_message: db 'TESTFIFO: PASS (10 actual-code RAM-only FIFO tests)',13,10,'$'
failed_message: db 'TESTFIFO: FAIL at test 0x','$'
newline_message: db 13,10,'$'

test_start:
    push cs
    pop ds
    push cs
    pop es
    cld
.next_case:
    mov si,[case_pointer]
    mov ax,[si]
    mov [status_pointer],ax
    mov ax,[si+2]
    mov [status_length],ax
    mov ax,[si+4]
    mov [expected_status_reads],ax
    mov ax,[si+6]
    mov [expected_false_ready],ax
    mov al,[si+8]
    mov [expected_cf],al
    mov al,[si+9]
    mov [expected_data_reads],al
    mov al,[si+10]
    mov [data_value],al
    mov al,[si+11]
    mov [expected_al],al
    mov word [status_index],0
    mov word [status_reads],0
    mov word [data_reads],0
    mov word [unexpected_reads],0
    mov word [result_false_ready],0
    mov dword [stats_false_ready],0
    mov byte [hw_error],0ffh
    mov byte [fdc_last_msr],0ffh
    mov cx,0cafeh
    mov di,4567h
    mov dx,0beefh
    mov ax,0b800h
    mov es,ax
    call fdc_result_in
    mov [cs:returned_al],al
    pushf
    pop word [cs:returned_flags]
    mov ax,ds
    mov bx,cs
    cmp ax,bx
    jne failure
    mov ax,es
    cmp ax,0b800h
    jne failure
    cmp cx,0cafeh
    jne failure
    cmp di,4567h
    jne failure
    cmp dx,0beefh
    jne failure
    mov ax,[returned_flags]
    and al,1
    cmp al,[expected_cf]
    jne failure
    cmp word [unexpected_reads],0
    jne failure
    mov ax,[status_reads]
    cmp ax,[expected_status_reads]
    jne failure
    mov ax,[result_false_ready]
    cmp ax,[expected_false_ready]
    jne failure
    movzx eax,word [expected_false_ready]
    cmp eax,[stats_false_ready]
    jne failure
    xor ax,ax
    mov al,[expected_data_reads]
    cmp ax,[data_reads]
    jne failure
    cmp byte [expected_cf],0
    jne .timeout_case
    mov al,[returned_al]
    cmp al,[expected_al]
    jne failure
    cmp byte [fdc_last_msr],0d0h
    jne failure
    cmp byte [hw_error],0ffh
    jne failure
    jmp .case_passed
.timeout_case:
    cmp byte [hw_error],2
    jne failure
.case_passed:
    add word [case_pointer],12
    inc byte [test_number]
    cmp byte [test_number],CASE_COUNT+1
    jb .next_case
    mov dx,passed_message
    mov ah,9
    int 21h
    mov ax,4c00h
    int 21h
failure:
    push cs
    pop ds
    mov dx,failed_message
    mov ah,9
    int 21h
    mov al,[test_number]
    shr al,4
    call hex_digit
    mov al,[test_number]
    and al,15
    call hex_digit
    mov dx,newline_message
    mov ah,9
    int 21h
    mov ax,4c01h
    int 21h
hex_digit:
    and al,15
    add al,'0'
    cmp al,'9'
    jbe .out
    add al,7
.out:
    mov dl,al
    mov ah,2
    int 21h
    ret

stats_false_ready: dd 0

; Uncalled bulk routines share RECOVERY.INC; only strictFIFO is exercised.
speed_buffer_begin:
speed_buffer_end:
    ret
bulk_delay_enabled: db 1
