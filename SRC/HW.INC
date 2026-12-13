%include "EXCA.INC"
; Set a bounded 3-second polling interval. Tick reads bypass INT/DOS.
wait_begin:
    push es
    push ax
    mov ax,40h
    mov es,ax
    mov ax,[es:6ch]
    mov [wait_start],ax
    pop ax
    pop es
    mov word [wait_budget],0ffffh
    ret
wait_expired:
    inc dword [stats_wait_polls]
    ; Called once per poll. Delay using bounded reads of port 80h.
    push ax
    push cx
    push es
    mov cx,32
.pace:
    in al,80h
    loop .pace
    mov ax,40h
    mov es,ax
    mov ax,[es:6ch]
    sub ax,[wait_start]
    cmp ax,55
    jae .timeout
    dec word [wait_budget]
    jz .timeout
    pop es
    pop cx
    pop ax
    clc
    ret
.timeout:
    pop es
    pop cx
    pop ax
    stc
    ret

; Delay AX BIOS ticks, always interrupts enabled by caller.
tick_delay:
    push ax
    push bx
    push cx
    push es
    mov cx,ax
    mov ax,40h
    mov es,ax
    mov bx,[es:6ch]
    mov dx,0ffffh
.loop:
    mov ax,[es:6ch]
    sub ax,bx
    cmp ax,cx
    jae .done
    push cx
    mov cx,64
.pace:
    in al,80h
    loop .pace
    pop cx
    dec dx
    jnz .loop
.done:
    pop es
    pop cx
    pop bx
    pop ax
    ret

fdc_out:
    push bx
    push dx
    mov bl,al
    call wait_begin
.poll:
    call hw_io_delay
    mov dx,[hw_port]
    add dx,4
    in al,dx
    and al,0c0h
    cmp al,80h
    je .ready
    call wait_expired
    jnc .poll
    mov byte [hw_error],2
    stc
    jmp .done
.ready:
    call fdc_out_ready
    nop
    nop
.done:
    pop dx
    pop bx
    ret
fdc_in:
    push dx
    call wait_begin
.poll:
    call hw_io_delay
    mov dx,[hw_port]
    add dx,4
    in al,dx
    mov [fdc_last_msr],al
    and al,0f0h
    cmp al,0d0h             ; result phase, not non-DMA execution data
    je .ready
    call wait_expired
    jnc .poll
    mov byte [hw_error],2
    stc
    jmp .done
.ready:
    call fdc_in_ready
.done:
    pop dx
    ret

fdc_reset:
    mov byte [fdc_needs_reset],1
    mov byte [hw_error],2
    call cache_invalidate
    inc dword [stats_resets]
    mov byte [max_read_batch],1 ; capability must be revalidated after reset
    mov byte [fdc_cylinder],0ffh
    cmp byte [motor_running],0
    je .stopped
    inc dword [stats_motor_stops]
.stopped:
    mov dx,[hw_port]
    add dx,2
    xor al,al
    out dx,al
    mov ax,1
    call tick_delay
    mov dx,[hw_port]
    add dx,2
    mov al,0ch
    out dx,al
    mov byte [motor_running],0
    mov word [timer_idle],0
    mov ax,2
    call tick_delay
    ; Drain the four reset interrupt conditions.
    mov cx,4
.sense:
    mov al,8
    call fdc_out
    jc .bad
    call fdc_in
    jc .bad
    cmp al,80h
    je .next
    call fdc_in
    jc .bad
.next:
    loop .sense
    mov dx,[hw_port]
    add dx,7
    mov al,[fdc_rate]
    out dx,al
    ; DMA mode here means the card's buffered DMA, not ISA DMA.
    mov al,3
    call fdc_out
    jc .bad
    call fdc_specify_step
    call fdc_out
    jc .bad
    call fdc_specify_load
    call fdc_out
    jc .bad
    mov byte [fdc_needs_reset],0
.bad:
    ret

motor_on:
    mov byte [motor_activity],1
    cmp byte [motor_running],0
    jne .done
    mov dx,[hw_port]
    add dx,2
    mov al,1eh             ; FlashBuster motor-start pulse, vendor sequence
    out dx,al
    call hw_io_delay
    mov al,1ch
    out dx,al
    mov byte [motor_running],1
    inc dword [stats_motor_starts]
    add dword [stats_motor_wait_ticks],10
    mov ax,10
    call tick_delay
.done:
    ret
; Poll a recalibrate/seek through Sense Interrupt, no IRQ hook required.
fdc_seek_wait:
    mov ax,2
    call tick_delay
    mov cx,55
.poll:
    mov al,8
    call fdc_out
    jc .bad
    call fdc_in
    jc .bad
    cmp al,80h
    je .again
    mov [fdc_st0],al
    call fdc_in
    jc .bad
    mov [fdc_cylinder],al
    test byte [fdc_st0],0c0h
    jnz .bad
    test byte [fdc_st0],03h
    jnz .again
    test byte [fdc_st0],10h
    jnz .bad
    test byte [fdc_st0],20h
    jz .again
    clc
    ret
.again:
    mov ax,1
    call tick_delay
    loop .poll
.bad:
    mov byte [hw_error],6
    stc
    ret
fdc_seek:
    call motor_on
    cmp byte [fdc_cylinder],0ffh
    jne .seek
    inc dword [stats_recalibrations]
    mov al,7
    call fdc_out
    jc .bad
    xor al,al
    call fdc_out
    jc .bad
    call fdc_seek_wait
    jc .bad
.seek:
    mov al,[rw_cylinder]
    cmp al,[fdc_cylinder]
    je .good
    inc dword [stats_seeks]
    mov al,0fh
    call fdc_out
    jc .bad
    mov al,[rw_head]
    shl al,1
    shl al,1
    call fdc_out
    jc .bad
    mov al,[rw_cylinder]
    call fdc_out
    jc .bad
    call fdc_seek_wait
    jc .bad
.good:
    mov al,[fdc_cylinder]
    cmp al,[rw_cylinder]
    jne .bad
    clc
    ret
.bad:
    mov byte [fdc_needs_reset],1
    mov byte [hw_error],6
    stc
    ret

hw_change:
    cmp byte [hw_present],0
    je .bad
    mov dx,[hw_port]
    cmp byte [motor_running],0
    jne .selected
    ; The YE-DATA unit reads 78h even when empty with DOR=0Ch.
    ; Gate the change line briefly without a seek, spin-up delay,
    ; motor-start pulse (1Eh), or renewal of the idle timer.
    ; Keep the sample and restore atomic, with no calls or loops.
    pushf
    cli
    add dx,2
    mov al,1ch
    out dx,al
    add dx,5
    in al,dx
    push ax
    sub dx,5
    mov al,0ch
    out dx,al
    pop ax
    popf
    jmp .test
.selected:
    add dx,7
    in al,dx
.test:
    test al,80h
    jnz .changed
    mov al,1
    clc
    ret
.changed:
    call cache_invalidate
    mov byte [max_read_batch],1
    mov byte [fdc_cylinder],0ffh
    mov al,0fh
    call profile_on_transfer_error
    mov al,0ffh
    clc
    ret
.bad:
    mov al,2
    stc
    ret

hw_media:
    ; Probe reads intentionally acknowledge a new/blank disk. Ordinary
    ; transfer retries must never do that on behalf of stale DOS buffers.
    mov byte [media_probe_active],1
    call hw_media_probe
    mov byte [media_probe_active],0
    ret
hw_media_probe:
    call cache_invalidate
    push cs
    pop es
    mov di,sector_buffer
    mov byte [fdc_rate],0
    mov word [sectors_per_track],18
    mov word [heads],2
    call fdc_reset
    jc .second
    call fdc_clear_change
    ; A change line still asserted after a real step means no disk.
    ; A different data rate cannot help. Do not issue a data command.
    jc .bad
    xor ax,ax
    xor dx,dx
    call hw_rw
    jnc .done
.second:
    mov byte [fdc_rate],2
    mov word [sectors_per_track],9
    call fdc_reset
    jc .bad
    call fdc_clear_change
    jc .bad
    push cs
    pop es
    mov di,sector_buffer
    xor ax,ax
    xor dx,dx
    call hw_rw
    ret
.bad:
    mov al,2
    stc
.done:
    ret

fdc_clear_change:
    ; Force an actual head step: recalibration at track zero alone need
    ; not clear the drive's disk-change latch. Vendor driver steps to 4.
    call fdc_ensure_ready
    jc .failed
    mov byte [rw_head],0
    mov byte [rw_cylinder],4
    call fdc_seek
    jc .failed
    mov byte [fdc_cylinder],0ffh
    mov byte [rw_cylinder],0
    call fdc_seek
    jc .failed
    mov dx,[hw_port]
    add dx,7
    in al,dx
    test al,80h
    jz .ok
    mov byte [hw_error],2
.failed:
    mov al,[hw_error]
    stc
    ret
.ok:
    clc
    ret

hw_rw:
    ; Normal reads, all writes and formatter verification stay one sector.
    mov word [hw_transfer_sectors],1
    mov word [hw_read_chunk_count],1
    jmp hw_rw_common

; Experimental command1Ah is the only caller. It has already checked the
; read-only count and complete caller span; restore normal count on return.
hw_read_multiple:
    mov [hw_transfer_sectors],cx
    xor dl,dl
    call hw_rw_common
    pushf
    mov word [hw_transfer_sectors],1
    popf
    ret

hw_rw_common:
    cmp dl,0
    je .cache_read_only
    call cache_invalidate      ; all physical write paths, including boot metadata
.cache_read_only:
    mov [retry_lba],ax
    mov [retry_buffer],di
    mov [retry_buffer+2],es
    mov [retry_write],dl
    mov byte [retry_count],3
.again:
    cmp byte [media_probe_active],0
    jne .media_checked
    call wb_media_guard         ; all read/write retries, before reset/seek
    jc .media_failed
.media_checked:
    mov ax,[retry_lba]
    mov dl,[retry_write]
    les di,[retry_buffer]
    call speed_transfer_begin
    call hw_transfer
    call speed_transfer_end     ; preserves the transfer return FLAGS/AL
    jnc .done
    mov [retry_error],al
    ; Classify a removal during transfer before quarantining the card
    ; or resetting the controller. Never replay writes across a swap.
    cmp byte [media_probe_active],0
    jne .probe_error
    call wb_media_guard
    jc .media_failed
    mov al,[retry_error]
    call profile_on_transfer_error
    jmp .retry
.probe_error:
    ; A density mismatch during the boot-sector probe is expected.
    ; Only an accepted BPB can enable batching again. Preserve any
    ; prior quarantine, and retain it for timeout/protocol faults.
    cmp al,8
    je .retry
    cmp al,4
    je .retry
    call profile_on_transfer_error
.retry:
    ; Retry all transfer errors, including inconsistent read-side WP.
    ; Physical write protection is still returned after bounded retries.
    nop
    nop
    nop
    nop
    dec byte [retry_count]
    jz .failed
    inc dword [stats_retry_resets]
    ; A timeout or incomplete command leaves the FIFO state uncertain.
    ; Reset before retrying the same sector with the identical payload.
    call wb_guarded_reset
    jc .failed
    jmp .again
.media_failed:
    mov [retry_error],al
.failed:
    mov al,[retry_error]
    stc
.done:
    jc .return
    call profile_recover_after_success
.return:
    ret

hw_transfer:
    cmp dl,0
    jne .count_write
    inc dword [stats_read_attempts]
    jmp .counted
.count_write:
    inc dword [stats_write_attempts]
.counted:
    mov [hw_lba],ax
    mov [rw_write],dl
    mov [rw_buffer],di
    mov [rw_buffer+2],es
    mov byte [hw_error],0ch
    cmp byte [hw_present],0
    je .error
    call fdc_ensure_ready
    jc .error
    mov ax,[hw_lba]
    xor dx,dx
    div word [sectors_per_track]
    inc dl
    mov [rw_sector],dl
    xor dx,dx
    div word [heads]
    mov [rw_cylinder],al
    mov [rw_head],dl
    call fdc_seek
    jc .error
    mov dx,[hw_port]
    add dx,7
    mov al,[fdc_rate]
    out dx,al
    ; Count/direction for this exact card, following vendor driver behavior.
    mov ax,[hw_transfer_sectors]
    shl ax,9
    dec ax
    cmp byte [rw_write],0
    jne .arm
    or ah,80h
.arm:
    call fdc_count
    cmp byte [rw_write],0
    je .command
    push ds
    lds si,[rw_buffer]
    mov dx,[cs:hw_port]
    add dx,6
    call wb_count_cx
    cld
.prefill:
    call hw_write_buffer
    nop
    pop ds
    call wb_count_ax
    call fdc_count
.command:
    mov al,66h
    cmp byte [rw_write],0
    je .cmd
    mov al,45h
.cmd:
    call fdc_out
    jc .error
    mov al,[rw_head]
    shl al,1
    shl al,1
    call fdc_out
    jc .error
    mov al,[rw_cylinder]
    call fdc_out
    jc .error
    mov al,[rw_head]
    call fdc_out
    jc .error
    mov al,[rw_sector]
    call fdc_out
    jc .error
    mov al,2
    call fdc_out
    jc .error
    mov al,[sectors_per_track] ; card TC stops at the scoped byte count
    call fdc_out
    jc .error
    mov al,1bh
    call fdc_out
    jc .error
    mov al,0ffh
    call fdc_out
    jc .error
    call wait_begin
.complete:
    mov dx,[hw_port]
    in al,dx
    mov [fdc_bcsr],al
    test al,80h
    jnz .result
    ; A failed FDC command may enter result phase without transfer complete.
    call fdc_status_address
    in al,dx
    mov [fdc_msr],al
    and al,0f0h
    cmp al,0d0h
    je .result
    call wait_expired
    jnc .complete
    mov byte [hw_error],2
    jmp .error
.result:
    mov di,fdc_result
    mov cx,7
.read_result:
    call fdc_result_in
    jc .error
    mov [di],al
    push bx
    mov bx,di
    sub bx,fdc_result
    mov ah,[fdc_last_msr]
    mov [fdc_trace+bx],ah
    pop bx
    inc di
    loop .read_result
    call fdc_result_valid
    nop
    nop
    jnz .fdc_error
    cmp word [fdc_result+1],0
    jne .fdc_error
    cmp byte [rw_write],0
    jne .ok
    mov ax,[hw_transfer_sectors]
    shl ax,9
    dec ax
    or ah,80h
    call fdc_count
    les di,[rw_buffer]
    mov dx,[hw_port]
    add dx,6
    mov cx,[hw_transfer_sectors]
    shl cx,9
    cld
.copy:
    call hw_read_buffer
    nop
.ok:
    inc dword [stats_transfer_success]
    clc
    ret
.fdc_error:
    mov byte [hw_error],0ch
    test byte [fdc_result+1],2
    jz .crc
    mov byte [hw_error],0
    jmp .error
.crc:
    test byte [fdc_result+1],20h
    jz .sector
    mov byte [hw_error],4
    jmp .error
.sector:
    test byte [fdc_result+1],5
    jz .error
    mov byte [hw_error],8
.error:
    mov byte [fdc_needs_reset],1
    call cache_invalidate
    inc dword [stats_transfer_failures]
    mov al,[hw_error]
    mov byte [fdc_cylinder],0ffh
    stc
    ret

; Recover on the next access even after the last retry failed. The media
; guard in hw_rw_common runs first, before reset/seek can clear a latch.
fdc_ensure_ready:
    cmp byte [fdc_needs_reset],0
    je .good
    pushad
    push es
    call fdc_reset
    pop es
    popad
    jc .failed
.good:
    clc
    ret
.failed:
    mov al,[hw_error]
    stc
    ret

fdc_count:
    push dx
    mov dx,[hw_port]
    out dx,al
    call hw_io_delay
    inc dx
    mov al,ah
    jmp near fdc_count_finish

hw_io_delay:
    ; Preserve original register/FLAGS contract while measuring coarse
    ; elapsed BIOS ticks.512 is still the default; no timing is reduced.
    pushf
    push ax
    push bx
    push cx
    inc dword [cs:stats_io_delay_calls]
    call speed_tick_sample
    mov bx,ax
    mov cx,[cs:hw_delay_iterations]
    jcxz .default
    jmp .delay
.default:
    mov cx,512
.delay:
    out 0edh,al
    loop .delay
    call speed_tick_sample
    sub ax,bx
    add word [cs:stats_io_delay_ticks],ax
    adc word [cs:stats_io_delay_ticks+2],0
    pop cx
    pop bx
    pop ax
    popf
    ret

align 2
hw_port dw 0320h
hw_transfer_sectors dw 1
retry_lba dw 0
retry_buffer dw 0,0
retry_write db 0
retry_count db 0
retry_error db 0
client_handle dw 0
client_registered db 0
io_reserved db 0
card_configured db 0
hw_present db 0
hw_stage db 0
hw_cs_error dw 0
hw_error db 0
wait_start dw 0
wait_budget dw 0
fdc_rate db 0
motor_running db 0
fdc_needs_reset db 0
media_probe_active db 0
fdc_cylinder db 0ffh
fdc_st0 db 0
fdc_msr db 0
fdc_bcsr db 0
fdc_result times 7 db 0
fdc_trace times 7 db 0
fdc_last_msr db 0
hw_lba dw 0
rw_write db 0
rw_cylinder db 0
rw_head db 0
rw_sector db 0
rw_buffer dw 0,0
socket_packet dw 0
io_packet dw 0,0320h
    db 8,0
    dw 0
    db 0,0,10
config_packet dw 0,0
    db 50,0,0,2
    dd 07f0h
    db 0,0,0,0dh,3,0
client_packet dw 001ch,0080h,0,0,0,0,0210h
; Recovery helpers keep the established FIFO and result timing unchanged.
cs_info dw 128
fifo_recovery_start:
%include "RECOVERY.INC"
tuple_packet:
result_reader_start:
%include "RESULTIO.INC"
%include "TIMING.INC"
%include "CHUNK.INC"
%include "MOTOR.INC"
card_vendor db 'Y-E DATA',0
card_product db 'External FDD',0

%include "FORMAT.INC"
