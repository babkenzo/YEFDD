; Read-only chunk selection and safe one-sector fallback.
; Included separately so RAM tests can mock only the two hardware calls.
; AX LBA, CX remaining, ES:DI buffer. Return CF/AL and hw_read_chunk_count.
; No progress is published until a complete physical command has succeeded.
uncached_read_chunk:
    mov word [hw_read_chunk_count],0
    jcxz .empty
    mov [chunk_saved_lba],ax
    mov [chunk_saved_buffer],di
    mov [chunk_saved_buffer+2],es
    call select_read_batch
    mov [hw_read_chunk_count],cx
    cmp cx,1
    je .single
    call hw_read_multiple
    jnc .done
    ; A failed batch has not copied any data from the card buffer. Disable
    ; further batches and retry this exact first sector through the original
    ; one-sector API, which permits precise DOS partial-completion counts.
    mov byte [max_read_batch],1
    mov word [hw_read_chunk_count],1
    mov ax,[chunk_saved_lba]
    les di,[chunk_saved_buffer]
.single:
    xor dl,dl
    call hw_rw
.done:
    ret
.empty:
    mov al,5
    stc
    ret

; AX/CX/ES:DI as above; returns CX=min(policy,remaining,head remainder).
; Invalid policy values and absent geometry choose the safe one-sector path.
; AX and DX are preserved; BX and FLAGS may change.
select_read_batch:
    push ax
    push dx
    movzx bx,byte [max_read_batch]
    cmp bx,2
    je .bounded
    cmp bx,4
    je .bounded
    cmp bx,8
    je .bounded
    cmp bx,18
    jne .single
.bounded:
    cmp bx,cx
    jbe .geometry
    mov bx,cx
.geometry:
    cmp word [sectors_per_track],0
    je .single
    xor dx,dx
    div word [sectors_per_track]
    mov ax,[sectors_per_track]
    sub ax,dx
    cmp bx,ax
    jbe .selected
    mov bx,ax
.selected:
    mov cx,bx
    pop dx
    pop ax
    ret
.single:
    mov cx,1
    pop dx
    pop ax
    ret
align 2
hw_read_chunk_count: dw 1
chunk_saved_lba: dw 0
chunk_saved_buffer: dd 0


hw_read_chunk:
    jmp uncached_read_chunk
