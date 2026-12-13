; Optional full-head read cache, policy OFF by default.
; All public wrappers preserve full32-bit caller registers and ES/DS;
; only AL/FLAGS and hw_read_chunk_count report the transfer result.
; Outer DOS/IOCTL code must still validate media and the complete far span.
; A failed speculative fill retries only the original requested sector.

hw_read_chunk:
    pushad
    push ds
    push es
    push cs
    pop ds
    call cache_dispatch
    mov [cs:cache_return_error],al
    pushf
    pop word [cs:cache_return_flags]
    pop es
    pop ds
    popad
    mov al,[cs:cache_return_error]
    push word [cs:cache_return_flags]
    popf
    ret

cache_dispatch:
    mov word [hw_read_chunk_count],0
    or cx,cx
    jz .empty
    mov [cache_request_lba],ax
    mov [cache_request_remaining],cx
    mov [cache_request_buffer],di
    mov [cache_request_buffer+2],es
    call cache_eligible
    jc .uncached
    ; Recheck the physical change latch for every cached chunk, including
    ; hits later in a multi-chunk DOS request. No cached bytes precede it.
    call hw_change
    jc .media_error
    cmp al,0ffh
    je .media_changed
    ; Derive the physical head and return only the caller's requested part.
    mov ax,[cache_request_lba]
    xor dx,dx
    div word [sectors_per_track]
    mov [cache_sector_offset],dx
    mul word [sectors_per_track]
    or dx,dx
    jnz .uncached
    mov [cache_head_lba],ax
    add ax,[sectors_per_track]
    jc .uncached
    cmp ax,[total_sectors]
    ja .uncached
    mov ax,[sectors_per_track]
    sub ax,[cache_sector_offset]
    cmp ax,[cache_request_remaining]
    jbe .count_ready
    mov ax,[cache_request_remaining]
.count_ready:
    mov [cache_return_count],ax
    inc dword [cache_stats_lookups]
    cmp byte [cache_valid],1
    jne .fill
    call cache_tag_matches
    jc .fill
    call cache_check_guards
    jc .hit_guard_error
    inc dword [cache_stats_hits]
    jmp .copy
.fill:
    ; /R is an absolute physical transfer ceiling. Existing RAM hits need
    ; no command, but a speculative full-head fill must fit the live limit.
    movzx ax,byte [max_read_batch]
    cmp ax,[sectors_per_track]
    jb .uncached
    call cache_invalidate
    call cache_save_tag
    mov ax,[cache_generation]
    mov [cache_fill_generation],ax
    call cache_poison
    inc dword [cache_stats_fill_attempts]
    push cs
    pop es
    mov di,cache_buffer
    mov ax,[cache_head_lba]
    mov cx,[sectors_per_track]
    call hw_read_multiple
    jc .fill_failed
    call cache_check_guards
    jc .fill_guard_error
    mov ax,[cache_generation]
    cmp ax,[cache_fill_generation]
    jne .fill_failed
    call cache_tag_matches
    jc .fill_failed
    mov byte [cache_valid],1
.copy:
    les di,[cache_request_buffer]
    call cache_copy_requested
    jc .copy_failed
    mov ax,[cache_return_count]
    mov [hw_read_chunk_count],ax
    movzx eax,ax
    add [cache_stats_served_sectors],eax
    xor al,al
    clc
    ret
.fill_guard_error:
    mov al,0ch
    call profile_on_transfer_error
    inc dword [cache_stats_guard_failures]
.fill_failed:
    inc dword [cache_stats_fill_failures]
    jmp .fallback
.hit_guard_error:
    mov al,0ch
    call profile_on_transfer_error
    inc dword [cache_stats_guard_failures]
.fallback:
    call cache_invalidate
    mov byte [max_read_batch],1
    mov ax,[cache_request_lba]
    les di,[cache_request_buffer]
    xor dl,dl
    call hw_rw
    jnc .fallback_ok
    mov word [hw_read_chunk_count],0
    ret
.fallback_ok:
    inc dword [cache_stats_single_fallbacks]
    mov word [hw_read_chunk_count],1
.done:
    ret
.media_changed:
    mov byte [max_read_batch],1
    mov byte [bpb_valid],0
    mov byte [media_changed],1
    mov al,0fh
.media_error:
    call cache_invalidate
    mov word [hw_read_chunk_count],0
    stc
    ret
.copy_failed:
    call cache_invalidate
    mov word [hw_read_chunk_count],0
    mov al,5
    stc
    ret
.uncached:
    mov ax,[cache_request_lba]
    mov cx,[cache_request_remaining]
    les di,[cache_request_buffer]
    jmp uncached_read_chunk
.empty:
    mov al,5
    stc
    ret

; Explicit opt-in requires both policy1 and a valid current batch limit.
; Capability is a separate measured ceiling, never inferred from a limit.
cache_eligible:
    cmp byte [cache_policy],1
    jne .no
    cmp byte [bpb_valid],1
    jne .no
    cmp byte [media_changed],0
    jne .no
    cmp byte [format_override],0
    jne .no
    cmp byte [disk_access_allowed],1
    jne .no
    cmp byte [hw_present],1
    jne .no
    cmp byte [card_configured],1
    jne .no
    mov al,[max_read_batch]
    cmp al,2
    je .batch
    cmp al,4
    je .batch
    cmp al,8
    je .batch
    cmp al,18
    jne .no
.batch:
    cmp word [heads],2
    jne .no
    cmp word [sectors_per_track],18
    je .hd
    cmp word [sectors_per_track],9
    jne .no
    cmp word [total_sectors],1440
    jne .no
    cmp byte [fdc_rate],2
    jne .no
    jmp .capacity
.hd:
    cmp word [total_sectors],2880
    jne .no
    cmp byte [fdc_rate],0
    jne .no
.capacity:
    movzx ax,byte [cache_capability_max]
    cmp ax,9
    je .known_capacity
    cmp ax,18
    jne .no
.known_capacity:
    cmp ax,[sectors_per_track]
    jb .no
    clc
    ret
.no:
    stc
    ret

; Every invalidation preserves registers and incoming FLAGS. Generation
; advances even while invalid so resets/errors during a fill are detected.
cache_invalidate:
    pushf
    inc word [cs:cache_generation]
    cmp byte [cs:cache_valid],0
    je .clear
    inc dword [cs:cache_stats_invalidations]
.clear:
    mov byte [cs:cache_valid],0
    popf
    ret

cache_save_tag:
    mov ax,[cache_head_lba]
    mov [cache_tag_lba],ax
    mov ax,[sectors_per_track]
    mov [cache_tag_spt],ax
    mov ax,[heads]
    mov [cache_tag_heads],ax
    mov ax,[total_sectors]
    mov [cache_tag_total],ax
    mov ax,[hw_port]
    mov [cache_tag_port],ax
    mov ax,[hw_delay_iterations]
    mov [cache_tag_delay],ax
    mov al,[fdc_rate]
    mov [cache_tag_rate],al
    mov al,[bulk_delay_enabled]
    mov [cache_tag_bulk],al
    ret
cache_tag_matches:
    mov ax,[cache_head_lba]
    cmp ax,[cache_tag_lba]
    jne .no
    mov ax,[sectors_per_track]
    cmp ax,[cache_tag_spt]
    jne .no
    mov ax,[heads]
    cmp ax,[cache_tag_heads]
    jne .no
    mov ax,[total_sectors]
    cmp ax,[cache_tag_total]
    jne .no
    mov ax,[hw_port]
    cmp ax,[cache_tag_port]
    jne .no
    mov ax,[hw_delay_iterations]
    cmp ax,[cache_tag_delay]
    jne .no
    mov al,[fdc_rate]
    cmp al,[cache_tag_rate]
    jne .no
    mov al,[bulk_delay_enabled]
    cmp al,[cache_tag_bulk]
    jne .no
    clc
    ret
.no:
    stc
    ret
cache_poison:
    push es
    push cs
    pop es
    mov di,cache_guard_before
    mov cx,(cache_guard_after+16-cache_guard_before)/2
    mov ax,0a5a5h
    cld
    rep stosw
    pop es
    ret
cache_check_guards:
    push ax
    push cx
    push di
    push es
    push cs
    pop es
    mov ax,0a5a5h
    mov di,cache_guard_before
    mov cx,8
    cld
    repe scasw
    jne .bad
    ; For9-sector media the unused upper half must also remain untouched.
    mov di,[cache_tag_spt]
    shl di,9
    add di,cache_buffer
    mov cx,cache_guard_after+16
    sub cx,di
    shr cx,1
    repe scasw
    jne .bad
    pop es
    pop di
    pop cx
    pop ax
    clc
    ret
.bad:
    pop es
    pop di
    pop cx
    pop ax
    stc
    ret

; Normalize/check the exact caller span before any RAM write. Conventional
; offsets become0..15. FFFF:HMA offsets remain bounded through10FFEFh.
; Full32-bit registers are preserved even though the outer DOS entry uses
; PUSHA16. The wrapper also restores the caller's original ES:DI and LBA.
cache_copy_requested:
    pushad
    push ds
    push es
    mov ax,di
    mov dx,es
    call hma_linear_address
    movzx ecx,word [cs:cache_return_count]
    shl ecx,9
    call hma_check_span
    jc .bad
    call hma_encode_pointer
    mov es,dx
    mov di,ax
    push cs
    pop ds
    mov si,[cache_sector_offset]
    shl si,9
    add si,cache_buffer
    mov cx,[cache_return_count]
    shl cx,7                 ;128 DWORDs per512-byte sector
    cld
%ifdef CACHE_TEST_COPY
    call CACHE_TEST_COPY
%else
    rep movsd
%endif
    pop es
    pop ds
    popad
    clc
    ret
.bad:
    pop es
    pop ds
    popad
    mov al,5
    stc
    ret

align 2
cache_descriptor:
    db 'CACH'
    dw 1
    dw cache_descriptor_end-cache_descriptor
    dw cache_policy,cache_capability_max,cache_valid
    dw cache_tag_lba,cache_tag_spt
    dw cache_stats_start,cache_stats_end-cache_stats_start
    dw cache_buffer,cache_guard_before,cache_guard_after,18*512
cache_descriptor_end:
cache_policy: db 0             ; OFF until a physical test authorizes it
cache_capability_max: db 1     ; measured ceiling, separate from current max
cache_valid: db 0
cache_return_error: db 0
cache_return_flags: dw 0
cache_generation: dw 0
cache_fill_generation: dw 0
cache_request_lba: dw 0
cache_request_remaining: dw 0
cache_request_buffer: dd 0
cache_head_lba: dw 0
cache_sector_offset: dw 0
cache_return_count: dw 0
cache_tag_lba: dw 0
cache_tag_spt: dw 0
cache_tag_heads: dw 0
cache_tag_total: dw 0
cache_tag_port: dw 0
cache_tag_delay: dw 0
cache_tag_rate: db 0
cache_tag_bulk: db 0
align 4
cache_stats_start:
cache_stats_lookups: dd 0
cache_stats_hits: dd 0
cache_stats_fill_attempts: dd 0
cache_stats_fill_failures: dd 0
cache_stats_served_sectors: dd 0
cache_stats_invalidations: dd 0
cache_stats_single_fallbacks: dd 0
cache_stats_guard_failures: dd 0
cache_stats_end:
; Guarded payload is placed after all resident code by CACHEBUF.INC.
