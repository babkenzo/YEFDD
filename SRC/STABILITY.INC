; Read-only diagnostic ABI and last 32 completed DOS requests.
; No DOS, BIOS, card accesses, allocation or timing changes. The next index
; is committed last with interrupts masked; public control APIs are intact.
STABILITY_RECORD_SIZE equ 16
STABILITY_RECORD_COUNT equ 32
stability_record:
    pushf
    cli
    pushad
    push es
    movzx di,byte [stability_next]
    shl di,4
    add di,stability_records
    inc word [stability_sequence]
    mov dx,[stability_sequence]
    mov [di],dx
    mov [di+4],ax
    les bx,[request_ptr]
    mov al,[es:bx+2]
    mov [di+2],al
    mov ah,[es:bx]
    mov [di+3],ah
    mov word [di+6],0
    mov word [di+8],0
    cmp byte [request_valid],1
    jne .state
    cmp al,4
    je .rw
    cmp al,8
    je .rw
    cmp al,9
    je .rw
    cmp al,1ah
    je .rw
    cmp al,13h
    je .ioctl
    cmp al,19h
    jne .state
.ioctl:
    mov ax,[es:bx+0dh]
    mov [di+8],ax
    jmp .state
.rw:
    mov ax,[es:bx+12h]
    mov [di+6],ax
    mov ax,[es:bx+14h]
    mov [di+8],ax
.state:
    mov al,[bpb_valid]
    mov [di+10],al
    mov al,[media_changed]
    mov [di+11],al
    mov al,[motor_running]
    mov [di+12],al
    mov al,[format_override]
    mov [di+13],al
    mov al,[fdc_needs_reset]
    mov [di+14],al
    mov al,[timer_idle]
    mov [di+15],al
    cmp byte [stability_count],STABILITY_RECORD_COUNT
    jae .advance
    inc byte [stability_count]
.advance:
    inc byte [stability_next]
    and byte [stability_next],STABILITY_RECORD_COUNT-1
    pop es
    popad
    popf
    ret

align 2
stability_descriptor:
    db 'STAB'
    dw 1
    dw stability_descriptor_end-stability_descriptor
    dw resident_all_end
    dw STABILITY_RECORD_SIZE
    dw stability_records,stability_next,stability_count,stability_sequence
    dw motor_running,timer_idle,motor_request_active,fdc_needs_reset
    dw bpb_valid,media_changed,format_override,disk_access_allowed
    dw open_count,io_format_started
stability_descriptor_end:
stability_next: db 0
stability_count: db 0
stability_sequence: dw 0
stability_records: times STABILITY_RECORD_COUNT*STABILITY_RECORD_SIZE db 0
