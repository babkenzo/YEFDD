; Coarse phase counters. All helpers preserve registers and incomingFLAGS.
; Samples use atomic16-bit BIOS tick reads, not DOS or timer reprogramming.
; Difference modulo65536 is valid for every bounded operation; a benchmark
; spanning BIOS midnight reset should be discarded and repeated.
speed_tick_sample:
    pushf
    cli
    push es
    mov ax,40h
    mov es,ax
    mov ax,[es:6ch]
    pop es
    popf
    ret

speed_transfer_begin:
    pushf
    push ax
    call speed_tick_sample
    mov [cs:speed_transfer_start],ax
    pop ax
    popf
    ret
speed_transfer_end:
    pushf
    push ax
    call speed_tick_sample
    sub ax,[cs:speed_transfer_start]
    add word [cs:stats_transfer_ticks],ax
    adc word [cs:stats_transfer_ticks+2],0
    pop ax
    popf
    ret
speed_buffer_begin:
    pushf
    push ax
    call speed_tick_sample
    mov [cs:speed_buffer_start],ax
    pop ax
    popf
    ret
speed_buffer_end:
    pushf
    push ax
    call speed_tick_sample
    sub ax,[cs:speed_buffer_start]
    add word [cs:stats_buffer_ticks],ax
    adc word [cs:stats_buffer_ticks+2],0
    pop ax
    popf
    ret
align 2
speed_transfer_start: dw 0
speed_buffer_start: dw 0
