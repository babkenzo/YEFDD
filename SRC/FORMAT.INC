; Low-level Y-E DATA FlashBuster FORMAT TRACK support.
; Original implementation using the observed interface of PCMCIAFD.SYS.
;
; hw_format_track:
;   AX = physical cylinder 0..79, DL = head 0/1, CX = sector count 9/18.
;   ES:DI -> CX records, each four bytes C,H,R,N; N must be 2 (512 bytes).
;   R values must be a permutation of 1..CX. The complete table is copied
;   and checked BEFORE any destructive command or buffer programming.
;   DS must equal CS. Other registers may be clobbered; SS:SP is preserved.
;   CF=0 success; CF=1 AL=DOS block error (0=write protected, 2=not ready,
;   4=CRC, 6=seek, 7=unsupported geometry, 8=bad ID, 0C=general failure).
;
; Geometry globals must already be set to heads=2, SPT=18/rate=0 (1.44M)
; or SPT=9/rate=2 (720K). This routine never reads a BPB to choose them.
; A successful FORMAT fills each sector with F6. Read/verify is a separate
; frontend operation: DOS also verifies existing media without formatting.
;
; Hardware helpers supplied by hw.inc: hw_change, fdc_clear_change,
; fdc_seek, fdc_out, fdc_in, fdc_count, fdc_reset, hw_io_delay,
; wait_begin, wait_expired. All preserve DS=CS, SS:SP.

hw_format_track:
    call cache_invalidate
    mov [fmt_cylinder],ax
    mov [fmt_head],dl
    mov [fmt_sector_count],cx
    mov [fmt_source],di
    mov [fmt_source+2],es
    mov byte [hw_error],7
    cmp ax,79
    ja .invalid_geometry
    cmp dl,1
    ja .invalid_geometry
    cmp word [heads],2
    jne .invalid_geometry
    cmp cx,[sectors_per_track]
    jne .invalid_geometry
    cmp cx,18
    je .hd
    cmp cx,9
    jne .invalid_geometry
    cmp byte [fdc_rate],2
    jne .invalid_geometry
    mov byte [fmt_gap],50h
    jmp .copy_ids
.hd:
    cmp byte [fdc_rate],0
    jne .invalid_geometry
    mov byte [fmt_gap],6ch
.copy_ids:
    ; Normalize the caller's far pointer, so even an original offset near
    ; FFFF can supply a contiguous 72-byte table without offset wrapping.
    mov ax,[fmt_source]
    mov di,ax
    and di,0fh
    shr ax,4
    add ax,[fmt_source+2]
    jc .invalid_ids
    mov es,ax
    mov si,fmt_ids
    mov cx,[fmt_sector_count]
    shl cx,2
.copy:
    mov al,[es:di]
    mov [si],al
    inc si
    inc di
    loop .copy
    push cs
    pop es
    mov di,fmt_seen
    mov cx,18
    xor ax,ax
    cld
    rep stosb
    mov si,fmt_ids
    mov cx,[fmt_sector_count]
.check_id:
    mov al,[si]
    cmp al,[fmt_cylinder]
    jne .invalid_ids
    mov al,[si+1]
    cmp al,[fmt_head]
    jne .invalid_ids
    cmp byte [si+3],2
    jne .invalid_ids
    xor ax,ax
    mov al,[si+2]
    or al,al
    jz .invalid_ids
    cmp ax,[fmt_sector_count]
    ja .invalid_ids
    mov bx,ax
    dec bx
    cmp byte [fmt_seen+bx],0
    jne .invalid_ids
    mov byte [fmt_seen+bx],1
    add si,4
    loop .check_id

    mov byte [fmt_retries],3
.retry:
    call fmt_track_once
    jnc .done
    mov [fmt_saved_error],al
    or al,al                     ; physical write protection is final
    jz .failed
    dec byte [fmt_retries]
    jz .failed
    ; A failed command can leave both FDC and card FIFO state uncertain.
    ; Retry this same private CHRN table after resetting the controller.
    call fdc_reset
    jc .reset_failed
    jmp .retry
.reset_failed:
    mov al,[hw_error]
    stc
    ret
.failed:
    mov al,[fmt_saved_error]
    mov [hw_error],al
    stc
.done:
    ret
.invalid_ids:
    mov byte [hw_error],8
.invalid_geometry:
    mov al,[hw_error]
    stc
    ret

fmt_track_once:
    mov byte [hw_error],0ch
    call hw_change
    jc .not_ready
    call fdc_ensure_ready
    jc .error
    cmp al,0ffh
    jne .seek
    ; New/blank media is legitimate when formatting. Clear its hardware
    ; change latch by a real step, without attempting to read a boot BPB.
    call fdc_clear_change
    jc .error
.seek:
    mov al,[fmt_cylinder]
    mov [rw_cylinder],al
    mov al,[fmt_head]
    mov [rw_head],al
    mov dx,[hw_port]
    add dx,7
    mov al,[fdc_rate]
    out dx,al
    call hw_io_delay
    call fdc_seek
    jc .error

    ; Read-only SENSE DRIVE STATUS before loading the destructive command.
    mov al,4
    call fdc_out
    jc .error
    mov al,[fmt_head]
    shl al,2
    call fdc_out
    jc .error
    call fdc_in
    jc .error
    mov [fmt_drive_status],al
    test al,40h
    jnz .write_protected

    ; FORMAT's pseudo-DMA payload is the CHRN ID table, not sector data.
    ; The supplied vendor driver programs count=4*SPT-1 with bit7 of the
    ; high byte CLEAR, preloads base+6, then rearms the identical count.
    mov ax,[fmt_sector_count]
    shl ax,2
    dec ax
    call fdc_count
    mov si,fmt_ids
    mov dx,[hw_port]
    add dx,6
    mov cx,[fmt_sector_count]
    shl cx,2
    cld
.prefill:
    call hw_write_buffer
    nop
    mov ax,[fmt_sector_count]
    shl ax,2
    dec ax
    call fdc_count

    mov al,4dh                   ; FORMAT TRACK, MFM
    call fdc_out
    jc .error
    mov al,[fmt_head]
    shl al,2                     ; head select, physical unit zero
    call fdc_out
    jc .error
    mov al,2                     ; N=2, 512-byte sectors
    call fdc_out
    jc .error
    mov al,[fmt_sector_count]
    call fdc_out
    jc .error
    mov al,[fmt_gap]
    call fdc_out
    jc .error
    mov al,0f6h
    call fdc_out
    jc .error

    call wait_begin
.complete:
    call hw_io_delay
    mov dx,[hw_port]
    in al,dx
    mov [fdc_bcsr],al
    test al,80h
    jnz .results
    ; FDC failures may have results without the buffer-complete flag.
    call fdc_status_address
    in al,dx
    mov [fdc_msr],al
    and al,0f0h
    cmp al,0d0h
    je .results
    call wait_expired
    jnc .complete
    mov byte [hw_error],2
    jmp .error
.results:
    mov di,fdc_result
    mov cx,7
.read_result:
    call fdc_result_in
    jc .error
    mov [di],al
    inc di
    loop .read_result
    call fdc_result_valid
    nop
    nop
    jnz .fdc_error
    cmp word [fdc_result+1],0
    jne .fdc_error
    clc
    ret
.fdc_error:
    mov byte [hw_error],0ch
    test byte [fdc_result+1],2
    jnz .write_protected
    test byte [fdc_result+1],20h
    jz .sector_error
    mov byte [hw_error],4
    jmp .error
.sector_error:
    test byte [fdc_result+1],5
    jz .error
    mov byte [hw_error],8
    jmp .error
.write_protected:
    mov byte [hw_error],0
    jmp .error
.not_ready:
    mov byte [hw_error],2
.error:
    mov byte [fdc_needs_reset],1
    mov byte [fdc_cylinder],0ffh
    mov al,[hw_error]
    stc
    ret

align 2
fmt_cylinder dw 0
fmt_sector_count dw 0
fmt_source dw 0,0
fmt_head db 0
fmt_gap db 6ch
fmt_retries db 0
fmt_saved_error db 0
fmt_drive_status db 0
fmt_ids times 72 db 0
fmt_seen times 18 db 0
