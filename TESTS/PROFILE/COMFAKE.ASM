; RAM-only embedded SYS for TESTCOM.COM. NEVER install this stub in DOS.
; nasm -f bin comfake.asm -o COMFAKE.SYS
bits 16
cpu 386
org 0
    dd 0ffffffffh
    dw 028c0h
    dw fake_strategy, fake_interrupt
    db 1,'YEFDD2 '
    db 'YEFD'
    dw fake_cleanup
    db 'E365'
    dw fake_config
fake_flags: db 0                    ; raw1E, test INIT byte+5
fake_init_calls: db 0               ; raw1F
fake_cleanup_calls: db 0            ; raw20
fake_config: times 8 db 0
fake_strategy:
    retf
fake_interrupt:
    pusha
    inc byte [cs:fake_init_calls]
    mov al,[es:bx+5]
    mov [cs:fake_flags],al
    mov word [es:bx+3],0100h
    mov byte [es:bx+0dh],1
    mov word [es:bx+0eh],fake_end
    mov [es:bx+10h],cs
    mov word [es:bx+12h],fake_bpb_array
    mov [es:bx+14h],cs
    test al,1
    jz .units
    mov word [es:bx+3],810ch
.units:
    test al,2
    jz .end
    mov byte [es:bx+0dh],2
.end:
    test al,4
    jz .bpb
    mov word [es:bx+0eh],fake_end+1
.bpb:
    test al,8
    jz .snapshot
    mov word [es:bx+12h],fake_bad_bpb_array
.snapshot:
    test al,20h
    jz .done
    mov si,[es:bx+6]                 ; fixture-owned LoL offset
    inc byte [es:si+20h]
.done:
    popa
    retf
fake_cleanup:
    inc byte [cs:fake_cleanup_calls]
    test byte [cs:fake_flags],10h
    jnz .failed
    clc
    retf
.failed:
    stc
    retf
fake_bpb_array: dw fake_bpb
fake_bad_bpb_array: dw fake_bad_bpb
fake_bpb:
    dw 512
    db 1
    dw 1
    db 2
    dw 224,2880
    db 0f0h
    dw 9,18,2
    dd 0,0
fake_bad_bpb:
    dw 1024
    db 1
    dw 1
    db 2
    dw 224,2880
    db 0f0h
    dw 9,18,2
    dd 0,0
fake_end:
