; EXPERIMENT ONLY: private read-only command1Ah, never dispatched by DOS.
; Packet length>=26, unit0; buffer+0Eh, count+12h, LBA+14h.
; Count must be2/4/8/18 and stay within one physical head's track.
; Return: normal DOS status; count0 on failure or the full count on success.
; Driver request entry already owns its stack and holds the motor busy flag.
block_diagnostic_read:
    cmp byte [es:bx],26
    jb .bad_packet
    mov ax,[es:bx+12h]
    mov word [es:bx+12h],0
    mov [diagnostic_count],ax
    cmp ax,2
    je .count_ok
    cmp ax,4
    je .count_ok
    cmp ax,8
    je .count_ok
    cmp ax,18
    jne .bad_count
.count_ok:
    cmp byte [format_override],0
    jne .not_ready
    cmp byte [disk_access_allowed],0
    je .not_ready
    cmp byte [bpb_valid],1
    jne .changed
    cmp byte [media_changed],0
    jne .changed
    mov [rw_remaining],ax
    mov ax,[es:bx+14h]
    mov [diagnostic_lba],ax
    cmp ax,[total_sectors]
    jae .bad_count
    add ax,[diagnostic_count]
    jc .bad_count
    cmp ax,[total_sectors]
    ja .bad_count
    mov ax,[diagnostic_lba]
    xor dx,dx
    div word [sectors_per_track]
    add dx,[diagnostic_count]
    cmp dx,[sectors_per_track]
    ja .bad_count
    ; Preserve the exact validated far span, including valid HMA buffers.
    call hma_block_normalize
    jc block_error
    call hw_change
    jc block_error
    cmp al,0ffh
    je .changed
    mov ax,[rw_segment]
    mov es,ax
    mov di,[rw_offset]
    mov ax,[diagnostic_lba]
    mov cx,[diagnostic_count]
    call hw_read_multiple
    jc block_error
    les bx,[request_ptr]
    mov ax,[diagnostic_count]
    mov [es:bx+12h],ax
    jmp block_done
.bad_packet:
    mov al,5
    jmp block_error
.bad_count:
    mov al,8
    jmp block_error
.changed:
    mov al,0fh
    jmp block_error
.not_ready:
    mov al,2
    jmp block_error
align 2
diagnostic_count: dw 0
diagnostic_lba: dw 0
