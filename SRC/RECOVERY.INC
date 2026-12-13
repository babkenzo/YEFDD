; FIFO and pseudo-DMA recovery for the direct Y-E DATA driver.
; Included in the reserved126-byte region so resident symbols stay fixed.
fdc_out_ready:
    inc dx
    mov al,bl
    call hw_io_delay
    out dx,al
    call hw_io_delay
    clc
    ret
fdc_in_ready:
    inc dx
    call hw_io_delay
    in al,dx
    call hw_io_delay
    clc
    ret
hw_read_buffer:
%ifdef YEFDD_SPEED_STATS
    call speed_buffer_begin
%endif
.next:
    in al,dx
%ifdef YEFDD_SPEED_STATS
    cmp byte [cs:bulk_delay_enabled],0
    je .paced
%endif
    out 0edh,al
.paced:
    stosb
    loop .next
%ifdef YEFDD_SPEED_STATS
    call speed_buffer_end
%endif
    ret
hw_write_buffer:
%ifdef YEFDD_SPEED_STATS
    call speed_buffer_begin
%endif
.next:
    lodsb
    out dx,al
%ifdef YEFDD_SPEED_STATS
    cmp byte [cs:bulk_delay_enabled],0
    je .paced
%endif
    out 0edh,al
.paced:
    loop .next
%ifdef YEFDD_SPEED_STATS
    call speed_buffer_end
%endif
    ret
; JMP target: DX is still saved on the caller stack.
fdc_count_finish:
    out dx,al
    out 0edh,al
    pop dx
    ret
fdc_status_address:
    out 0edh,al
    add dx,4
    ret
; ZF=1 only for a complete seven-byte result, with FIFO empty afterward.
; AX and DX may be clobbered. N must be2 for our512-byte media.
fdc_result_valid:
    cmp byte [fdc_result+6],2
    jne .bad
    test byte [fdc_result],3
    jnz .bad
    call hw_io_delay
    mov dx,[hw_port]
    add dx,4
    in al,dx
    and al,0f0h
    cmp al,80h
    jne .bad
    test byte [fdc_result],0c0h
    ret
.bad:
    mov al,1
    or al,al
    ret
