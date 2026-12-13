; Synchronous batched-write support and guarded physical-transfer retries.
; The DOS block layer calls these helpers directly.
; Normal command8 can batch; command9 remains the original single-sector path.
write_batch_append_start:
    db 'WBT1'
    dw 1
    dw write_batch_limit
    dw wb_stats_start
    dw wb_stats_end-wb_stats_start
    dw write_batch_append_end

; Called only by block_read_write.single_transfer (original command8/9).
; AX=LBA, DL=write, ES:DI=source; ordinary chunk progress uses the shared
; hw_read_chunk_count, but write verification must always remain count1.
wb_block_write_hook:
    cmp byte [rw_command],8
    je .write
    jmp hw_rw
.write:
    mov [wb_saved_lba],ax
    mov [wb_saved_buffer],di
    mov [wb_saved_buffer+2],es
    call wb_media_guard
    jc .error
    mov ax,[wb_saved_lba]
    les di,[wb_saved_buffer]
    mov cx,[rw_remaining]
    test cx,cx
    jz near .bad_count
    ; The existing selector gates on the separately proven read capacity,
    ; clamps to remaining/head, and preserves AX and the source pointer.
    call select_read_batch
    movzx bx,byte [write_batch_limit]
    cmp bx,2
    je .limit
    cmp bx,4
    je .limit
    cmp bx,8
    jne .single
.limit:
    cmp cx,bx
    jbe .selected
    mov cx,bx
.selected:
    cmp cx,1
    jbe .single
    mov [hw_transfer_sectors],cx
    mov [hw_read_chunk_count],cx
    inc dword [wb_batch_attempts]
    mov dl,1
    call hw_rw_common
    pushf
    mov word [hw_transfer_sectors],1
    popf
    jc .fallback
    inc dword [wb_batch_success]
    clc
    ret
.fallback:
    ; A failed WRITE may already have written a prefix. Publish no prefix
    ; guess; replay the exact first sector using the original API. Future
    ; sectors stay single so DOS can report the exact completed count.
    inc dword [wb_batch_fallbacks]
    mov byte [write_batch_limit],1
    mov word [hw_transfer_sectors],1
    mov word [hw_read_chunk_count],1
    call wb_media_guard
    jc .error
    mov ax,[wb_saved_lba]
    les di,[wb_saved_buffer]
.single:
    mov dl,1
    jmp hw_rw
.bad_count:
    mov al,5
.error:
    mov word [hw_transfer_sectors],1
    mov word [hw_read_chunk_count],1
    stc
    ret

; Replaces MOV CX,512 during the LDS source-prefill section. DS can name
; caller memory here, so all driver data accesses must use CS overrides.
; Exactly the MOV contract: only CX changes; all other regs/FLAGS survive.
wb_count_cx:
    pushf
    mov cx,[cs:hw_transfer_sectors]
    shl cx,9
    popf
    ret

; Replaces MOV AX,01FFh after preload. The identical total count must be
; rearmed or the card buffer pointer/count can remain exhausted.
; Exactly the MOV contract: only AX changes; FLAGS/other regs survive.
wb_count_ax:
    pushf
    mov ax,[cs:hw_transfer_sectors]
    shl ax,9
    dec ax
    popf
    ret

; Called from the existing hw_rw_common retry point. A write must inspect
; disk-change before reset/recalibration can clear that hardware latch.
; Read retries retain exactly their prior reset behavior and active count.
wb_guarded_reset:
    cmp byte [retry_write],0
    je .reset
    call wb_media_guard
    jnc .reset
    mov [retry_error],al
    mov [hw_error],al
    stc
    ret
.reset:
    jmp fdc_reset

; No FDC command/reset/seek is issued here. AL1/CF0 alone means unchanged.
; Do not require a BPB here: FORMAT's declared override intentionally permits
; writes to a new/blank disk before DOS has built its final boot BPB.
wb_media_guard:
    call hw_change
    jc .invalidate
    cmp al,1
    je .good
    cmp al,0ffh
    jne .unknown
    mov al,0fh
    jmp .invalidate
.unknown:
    mov al,2
.invalidate:
    mov byte [write_batch_limit],1
    mov byte [max_read_batch],1
    mov byte [media_changed],1
    mov byte [bpb_valid],0
    mov byte [format_override],0
    call profile_on_transfer_error
    inc dword [wb_guard_failures]
    stc
    ret
.good:
    clc
    ret

align 2
write_batch_limit: db 1
wb_saved_lba: dw 0
wb_saved_buffer: dd 0
align 4
wb_stats_start:
wb_batch_attempts: dd 0
wb_batch_success: dd 0
wb_batch_fallbacks: dd 0
wb_guard_failures: dd 0
wb_stats_end:
write_batch_append_end:
