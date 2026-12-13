; Strict seven-byte READ/WRITE/FORMAT result reader.
; Generic fdc_in remains available for SENSE while a seek is active.
; No FIFO byte is consumed before two exactD0 status samples.
fdc_result_in:
    push dx
    call wait_begin
.poll:
    call hw_io_delay
    mov dx,[hw_port]
    add dx,4
    in al,dx
    cmp al,0d0h
    jne .not_ready
    call hw_io_delay
    in al,dx
    mov [fdc_last_msr],al
    cmp al,0d0h
    jne .not_ready
    call fdc_in_ready
    pop dx
    ret
.not_ready:
    mov ah,al
    and ah,0f0h
    cmp ah,0d0h
    jne .wait
    inc word [result_false_ready]
%ifdef YEFDD_SPEED_STATS
    inc dword [stats_false_ready]
%endif
.wait:
    call wait_expired
    jnc .poll
    mov byte [hw_error],2
    stc
    pop dx
    ret
result_false_ready: dw 0
