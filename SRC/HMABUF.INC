; HMA-safe far-buffer trampolines for the DOS request and IOCTL layers.
; EAX linear addresses are bounded by the final representable byte10FFEFh.
; Ordinary pointers use offset0..15; high pointers use FFFF:offset.
; All external spans are checked before their first memory/disk transfer.

hma_linear_address:
    movzx eax,ax
    movzx edx,dx
    shl edx,4
    add eax,edx
    ret
hma_check_span:
    test ecx,ecx
    jz .bad
    mov edx,eax
    add edx,ecx
    jc .bad
    dec edx
    cmp edx,0010ffefh
    ja .bad
    clc
    ret
.bad:
    stc
    ret
hma_encode_pointer:
    cmp eax,000ffff0h
    jbe .ordinary
    sub eax,000ffff0h
    mov dx,0ffffh
    ret
.ordinary:
    mov edx,eax
    shr edx,4
    and ax,15
    ret

hma_block_normalize:
    pushad                     ; preserve this helper's complete register contract
    mov ax,[es:bx+0eh]
    mov dx,[es:bx+10h]
    call hma_linear_address
    movzx ecx,word [rw_remaining]
    shl ecx,9
    call hma_check_span
    jc .bad
    call hma_encode_pointer
    mov [rw_offset],ax
    mov [rw_segment],dx
    popad
    clc
    ret
.bad:
    popad
    mov al,5
    stc
    ret
hma_block_advance:
    pushad                     ; preserve this helper's complete register contract
    mov ax,[hw_read_chunk_count]
    cmp [rw_remaining],ax
    jbe .done                  ; no unused pointer beyond the final chunk
    mov ax,[rw_offset]
    mov dx,[rw_segment]
    call hma_linear_address
    movzx ecx,word [hw_read_chunk_count]
    shl ecx,9
    add eax,ecx
    call hma_encode_pointer
    mov [rw_offset],ax
    mov [rw_segment],dx
.done:
    popad
    ret

hma_track_normalize:
    pushad                     ; preserve this helper's complete register contract
    mov ax,[es:bx+9]
    mov dx,[es:bx+11]
    call hma_linear_address
    movzx ecx,word [io_remaining]
    shl ecx,9
    call hma_check_span
    jc .bad
    call hma_encode_pointer
    mov [io_cursor_offset],ax
    mov [io_cursor_segment],dx
    popad
    clc
    ret
.bad:
    popad
    mov al,5
    stc
    ret
hma_track_advance:
    pushad                     ; preserve this helper's complete register contract
    mov ax,[hw_read_chunk_count]
    cmp [io_remaining],ax
    jbe .done
    mov ax,[io_cursor_offset]
    mov dx,[io_cursor_segment]
    call hma_linear_address
    movzx ecx,word [hw_read_chunk_count]
    shl ecx,9
    add eax,ecx
    call hma_encode_pointer
    mov [io_cursor_offset],ax
    mov [io_cursor_segment],dx
.done:
    popad
    ret

hma_parameter_normalize:
    pushad                     ; preserve this helper's complete register contract
    mov ax,[es:bx+13h]
    mov dx,[es:bx+15h]
    call hma_linear_address
    test eax,eax
    jz .bad
    mov ecx,2                  ; access flag and sense-media packets
    mov dl,[io_function]
    cmp dl,40h
    je .set_params
    cmp dl,60h
    je .get_params
    cmp dl,41h
    je .track
    cmp dl,61h
    je .track
    cmp dl,42h
    je .format
    cmp dl,62h
    je .verify
    cmp dl,46h
    je .media_id
    cmp dl,66h
    je .media_id
    jmp .check
.set_params:
    mov ecx,28h                ; header through layout-count word
    jmp .check
.get_params:
    mov ecx,20h                ; 7-byte header plus25-byte BPB copied
    jmp .check
.track:
    mov ecx,13
    jmp .check
.format:
    mov ecx,5
    jmp .check
.verify:
    mov ecx,7
    jmp .check
.media_id:
    mov ecx,25
.check:
    call hma_check_span
    jc .bad
    call hma_encode_pointer
    mov [io_param_ptr],ax
    mov [io_param_ptr+2],dx
    call io_load_parameters
    cmp byte [io_function],40h
    jne .good
    ; The header is now safe to read. Validate only a layout count the
    ; existing handler could consume; other counts are rejected there.
    mov cx,[es:bx+26h]
    cmp cx,9
    je .layout
    cmp cx,18
    jne .good
.layout:
    movzx ecx,cx
    shl ecx,2
    add ecx,28h
    mov ax,[io_param_ptr]
    mov dx,[io_param_ptr+2]
    call hma_linear_address
    call hma_check_span
    jc .bad
.good:
    popad
    call io_load_parameters    ; return parameter ES:BX after restoring GPRs
    clc
    ret
.bad:
    popad
    mov al,5
    stc
    ret
