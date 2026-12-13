; DOS 3.2+ category08h block IOCTL for YEFDD2. Original implementation.
; Request13h: category+0Dh, function+0Eh, SI+0Fh, DI+11h,
;             FAR parameter pointer+13h; length>=17h.
; Request19h: same category/function prefix; capability query only.
; Hardware additions:
;   hw_set_geometry: read global sectors_per_track/heads/total_sectors;
;                    choose controller rate; CF/AL=DOS error.
;   hw_format_track: AX=cylinder, DL=head, CX=9/18,
;                    ES:DI -> CX four-byte CHRN records; fixed F6 fill.
; Both preserve DS=CS and SS:SP. All general registers may be clobbered.
;
; Packet layouts and FORMAT protocol verified with primary sources:
; https://fd.lod.bz/rbil/interrup/dos_kernel/21440d.html
; https://github.com/microsoft/MS-DOS/blob/main/v4.0/src/CMD/FORMAT/FORMAT.ASM
; https://github.com/microsoft/MS-DOS/blob/main/v4.0/src/CMD/FORMAT/MSFOR.ASM
;
; The FORMAT status form (42h parameter bit0=1) never formats anything.
; Read/verify functions never call the hardware formatter.

block_logical_map:
    mov byte [es:bx+1],0       ; zero means one logical drive, no sharing
    jmp block_done

block_generic_ioctl:
    cmp byte [es:bx],15
    jb io_bad_packet
    cmp byte [es:bx+0dh],8
    jne io_unsupported
    mov al,[es:bx+0eh]
    mov [io_function],al
    call io_supported_function
    jc io_unsupported
    cmp byte [es:bx+2],19h
    je block_done
    cmp byte [es:bx],23
    jb io_bad_packet
    ; Normalize the parameter pointer so all small parameter structures,
    ; including 18 track-layout entries, fit across an original FAR wrap.
.hma_parameter_patch:
    call hma_parameter_normalize
    jc io_bad_packet
    times 31-($-.hma_parameter_patch) db 90h
    mov al,[io_function]
    cmp al,40h
    je io_set_parameters
    cmp al,60h
    je io_get_parameters
    cmp al,41h
    je io_track_read_write
    cmp al,61h
    je io_track_read_write
    cmp al,42h
    je io_format_track
    cmp al,62h
    je io_verify_tracks
    cmp al,46h
    je io_media_id
    cmp al,66h
    je io_media_id
    cmp al,47h
    je io_access_flag
    cmp al,67h
    je io_access_flag
    cmp al,68h
    je io_sense_media
io_unsupported:
    mov al,3
    jmp block_error
io_bad_packet:
    mov al,5
    jmp block_error
io_bad_media:
    mov al,7
    jmp block_error
io_bad_sector:
    mov al,8
    jmp block_error

; DOS's access flag also applies to raw reads/writes and volume metadata.
; An explicitly installed formatter BPB retains its established exception.
io_check_access:
    cmp byte [format_override],0
    jne .good
    cmp byte [disk_access_allowed],0
    je .denied
.good:
    clc
    ret
.denied:
    mov al,2
    stc
    ret

io_supported_function:
    cmp al,40h
    je .yes
    cmp al,41h
    je .yes
    cmp al,42h
    je .yes
    cmp al,46h
    je .yes
    cmp al,47h
    je .yes
    cmp al,60h
    je .yes
    cmp al,61h
    je .yes
    cmp al,62h
    je .yes
    cmp al,66h
    je .yes
    cmp al,67h
    je .yes
    cmp al,68h
    je .yes
    stc
    ret
.yes:
    clc
    ret
io_load_parameters:
    les bx,[io_param_ptr]
    ret

io_get_parameters:
    mov al,[es:bx]
    test al,0fah               ; reserved bits and track-only bit forbidden
    jnz io_bad_packet
    mov si,io_default_bpb
    test al,1
    jz .chosen
    mov si,current_bpb
.chosen:
    mov byte [es:bx+1],7       ; physical drive supports 1.44M and 720K
    mov word [es:bx+2],2       ; removable, disk-change line supported
    mov word [es:bx+4],80
    mov byte [es:bx+6],0
    lea di,[bx+7]
    mov cx,25                 ; DOS's final six BPB extension bytes omitted
    cld
    rep movsb
    jmp block_done

io_set_parameters:
    call cache_invalidate
    mov al,[es:bx]
    test al,0f8h
    jnz io_bad_packet
    mov [io_special],al
    test al,2                 ; track-layout-only: retain current geometry
    jnz .layout_only
    cmp word [es:bx+4],80
    jne io_bad_media
    cmp byte [es:bx+6],0
    jne io_bad_media
    test word [es:bx+2],1
    jnz io_bad_media           ; must remain a removable floppy
    cmp byte [es:bx+1],7
    je .type_ok
    cmp byte [es:bx+1],2
    jne io_bad_media
.type_ok:
    push ds
    mov ax,es
    mov ds,ax
    lea si,[bx+7]
    push cs
    pop es
    mov di,io_bpb_candidate
    mov cx,25
    cld
    rep movsb
    pop ds
    ; Reuse the established strict 720K/1.44M BPB validation without
    ; changing the live BPB or its valid flag on a rejected IOCTL.
    mov al,[bpb_valid]
    mov [io_saved_valid],al
    mov si,io_bpb_candidate
    mov di,sector_buffer+11
    mov cx,25
    rep movsb
    call block_validate_bpb
    pushf
    mov dl,[io_saved_valid]
    mov [bpb_valid],dl
    popf
    jc block_error
    cmp word [io_bpb_candidate+17],0
    jne io_bad_media
    cmp word [io_bpb_candidate+19],0
    jne io_bad_media
    cmp word [io_bpb_candidate+21],0
    jne io_bad_media
    cmp word [io_bpb_candidate+23],0
    jne io_bad_media
    mov ax,[io_bpb_candidate+13]
    mov [io_target_spt],ax
    jmp .layout
.layout_only:
    mov ax,[sectors_per_track]
    mov [io_target_spt],ax
.layout:
    call io_validate_layout
    jc block_error
    test byte [io_special],2
    jnz .publish_layout
    mov byte [io_format_started],0
    push word [total_sectors]
    push word [sectors_per_track]
    push word [heads]
    mov ax,[io_bpb_candidate+8]
    mov [total_sectors],ax
    mov ax,[io_bpb_candidate+13]
    mov [sectors_per_track],ax
    mov ax,[io_bpb_candidate+15]
    mov [heads],ax
    call hw_set_geometry
    jc .restore_geometry
    add sp,6
    push cs
    pop es
    mov si,io_bpb_candidate
    mov di,io_default_bpb
    test byte [io_special],1
    jz .copy_bpb
    mov di,current_bpb
.copy_bpb:
    mov cx,25
    cld
    rep movsb
    test byte [io_special],1
    jz .restore_normal
    mov byte [format_override],1
    mov byte [bpb_valid],1
    mov byte [media_changed],0
    jmp .publish_layout
.restore_normal:
    ; FORMAT restores its saved default parameters at exit. Force a fresh
    ; real boot BPB next time, so a 720K disk is not treated as 1.44M.
    mov byte [format_override],0
    mov byte [bpb_valid],0
    mov byte [media_changed],1
.publish_layout:
    push cs
    pop es
    mov si,io_new_ids
    mov di,io_sector_ids
    mov cx,[io_target_spt]
    cld
    rep movsb
    jmp block_done
.restore_geometry:
    pop word [heads]
    pop word [sectors_per_track]
    pop word [total_sectors]
    jmp block_error

; Validate a permutation of sector IDs 1..SPT, all 512-byte sectors.
; A zero entry count is the documented default sequential layout.
io_validate_layout:
    call io_load_parameters
    mov cx,[es:bx+26h]
    or cx,cx
    jz .sequential
    cmp cx,[io_target_spt]
    jne .bad
    mov word [io_seen],0
    mov word [io_seen+2],0
    lea di,[bx+28h]
    xor si,si
.entry:
    cmp word [es:di+2],512
    jne .bad
    mov dx,[es:di]
    or dx,dx
    jz .bad
    cmp dx,[io_target_spt]
    ja .bad
    mov [io_new_ids+si],dl
    dec dx
    bts word [io_seen],dx
    jc .bad
    add di,4
    inc si
    loop .entry
    clc
    ret
.sequential:
    mov cx,[io_target_spt]
    cmp cx,9
    je .allowed
    cmp cx,18
    jne .bad
.allowed:
    mov di,io_new_ids
    mov al,1
.fill:
    mov [di],al
    inc di
    inc al
    loop .fill
    clc
    ret
.bad:
    mov al,7
    stc
    ret

; Common CHS prefix: special byte, WORD head, WORD cylinder.
io_capture_chs:
    mov ax,[es:bx+1]
    cmp ax,2
    jae .bad
    mov [io_head],ax
    mov ax,[es:bx+3]
    cmp ax,80
    jae .bad
    mov [io_cylinder],ax
    shl ax,1
    add ax,[io_head]
    mov [io_first_track],ax
    mul word [sectors_per_track]
    or dx,dx
    jnz .bad
    mov [io_first_lba],ax
    clc
    ret
.bad:
    mov al,8
    stc
    ret

io_track_read_write:
    cmp byte [io_function],41h
    jne .cache_read
    call cache_invalidate      ; every IOCTL41 write attempt
.cache_read:
    call io_check_access
    jc block_error
    cmp byte [es:bx],0
    jne io_bad_packet
    call io_capture_chs
    jc block_error
    mov ax,[es:bx+5]           ; logical first sector is ZERO-based
    cmp ax,[sectors_per_track]
    jae io_bad_sector
    add [io_first_lba],ax
    mov dx,[es:bx+7]
    mov [io_remaining],dx
    mov word [io_completed],0
    or dx,dx
    jz block_done
    add ax,dx
    jc io_bad_sector
    cmp ax,[sectors_per_track]
    ja io_bad_sector
.hma_track_patch:
    call hma_track_normalize
    jc .error
    times 24-($-.hma_track_patch) db 90h
    cmp byte [io_function],41h
    jne .read
    call io_require_stable_media
    jc .error
    jmp .transfer
.read:
    ; Raw reads may inspect changed media, but must not clear the safety
    ; latch and thereby authorize stale filesystem writes afterward.
    cmp byte [format_override],0
    jne .transfer
    call hw_change
    jc .error
    cmp al,0ffh
    jne .transfer
    mov byte [media_changed],1
    mov byte [bpb_valid],0
    ; This is an explicit raw read, not permission to write old filesystem
    ; buffers. A real step can acknowledge its disk while the software
    ; change latch remains set until DOS rebuilds the BPB.
    call fdc_clear_change
    jc .error
.transfer:
    mov ax,[io_cursor_segment]
    mov es,ax
    mov di,[io_cursor_offset]
    mov ax,[io_first_lba]
    xor dx,dx
    cmp byte [io_function],41h
    jne .call
    inc dl
.call:
    cmp byte [io_function],61h
    jne .single_transfer
    mov cx,[io_remaining]
    call hw_read_chunk
    jmp .transfer_return
.single_transfer:
    call hw_rw
.transfer_return:
    jc .error
    mov ax,[hw_read_chunk_count]
    add [io_completed],ax
    add [io_first_lba],ax
.hma_advance_patch:
    call hma_track_advance
    times 5-($-.hma_advance_patch) db 90h
    sub [io_remaining],ax
    jnz .transfer
    call io_load_parameters
    mov ax,[io_completed]
    mov [es:bx+7],ax
    jmp block_done
.error:
    mov [io_error],al
    call io_load_parameters
    mov ax,[io_completed]
    mov [es:bx+7],ax
    mov al,[io_error]
    jmp block_error

io_format_track:
    call cache_invalidate
    mov al,[es:bx]
    test al,0feh              ; multi-track formatting is for fixed disks
    jnz io_bad_packet
    mov [io_special],al
    call io_capture_chs
    jc block_error
    test byte [io_special],1
    jz .actual
    mov byte [es:bx],0        ; supported geometry: capability/status only
    jmp block_done
.actual:
    cmp byte [io_format_started],0
    je .first_format
    call wb_media_guard        ; don't continue FORMAT onto a swapped disk
    jc block_error
.first_format:
    mov byte [io_format_started],1
    ; The CHRN list uses the selected, validated track-layout permutation.
    mov di,io_chrn
    xor si,si
    mov cx,[sectors_per_track]
.chrn:
    mov al,[io_cylinder]
    mov [di],al
    mov al,[io_head]
    mov [di+1],al
    mov al,[io_sector_ids+si]
    mov [di+2],al
    mov byte [di+3],2
    add di,4
    inc si
    loop .chrn
    push cs
    pop es
    mov di,io_chrn
    mov ax,[io_cylinder]
    xor dx,dx
    mov dl,[io_head]
    mov cx,[sectors_per_track]
    cmp byte [format_override],0
    jne .format
    mov byte [bpb_valid],0
    mov byte [media_changed],1
.format:
    call hw_format_track
    jc block_error
.verify:
    mov ax,[io_first_lba]
    mov [io_verify_lba],ax
    mov ax,[sectors_per_track]
    mov [io_verify_remaining],ax
    call io_verify_sectors
    jc block_error
    call io_load_parameters
    mov byte [es:bx],0
    jmp block_done

io_verify_tracks:
    call io_check_access
    jc block_error
    mov al,[es:bx]
    test al,0feh
    jnz io_bad_packet
    mov [io_special],al
    call io_capture_chs
    jc block_error
    mov cx,1
    test byte [io_special],1
    jz .count
    mov cx,[es:bx+5]
    or cx,cx
    jz io_bad_packet
.count:
    mov ax,[io_first_track]
    add ax,cx
    jc io_bad_sector
    cmp ax,160
    ja io_bad_sector
    mov ax,cx
    mul word [sectors_per_track]
    or dx,dx
    jnz io_bad_packet
    cmp ax,255
    ja io_bad_packet
    mov [io_verify_remaining],ax
    mov ax,[io_first_lba]
    mov [io_verify_lba],ax
    cmp byte [format_override],0
    jne .verify
    call hw_change
    jc block_error
    cmp al,0ffh
    jne .verify
    mov byte [bpb_valid],0
    mov byte [media_changed],1
    call fdc_clear_change
    jc block_error
.verify:
    call io_verify_sectors
    jc block_error
    call io_load_parameters
    mov byte [es:bx],0
    jmp block_done

io_verify_sectors:
    ; Reading is sufficient to verify sector CRC/address marks. No fill-
    ; byte assumption: function62h must also verify arbitrary existing data.
.next:
    call io_verify_buffer_address
    mov ax,[io_verify_lba]
    xor dx,dx
    call hw_rw
    jc .done
    inc word [io_verify_lba]
    dec word [io_verify_remaining]
    jnz .next
    clc
.done:
    ret
io_verify_buffer_address:
    mov ax,verify_buffer
    mov di,ax
    and di,15
    mov cl,4
    shr ax,cl
    mov dx,cs
    add ax,dx
    mov es,ax
    ret

io_require_stable_media:
    cmp byte [format_override],0
    jne .good
    cmp byte [media_changed],0
    jne .changed
    call hw_change
    jc .done
    cmp al,0ffh
    je .changed
.good:
    clc
.done:
    ret
.changed:
    mov byte [media_changed],1
    mov byte [bpb_valid],0
    mov al,0fh
    stc
    ret

io_access_flag:
    cmp byte [es:bx],0
    jne io_bad_packet
    cmp byte [io_function],67h
    je .get
    mov al,[es:bx+1]
    or al,al
    jz .set
    mov al,1
.set:
    mov [disk_access_allowed],al
    jmp block_done
.get:
    mov al,[disk_access_allowed]
    mov [es:bx+1],al
    jmp block_done

io_sense_media:
    mov al,7
    mov dl,1
    cmp word [current_bpb+13],18
    je .out
    mov al,2
    xor dl,dl
.out:
    mov [es:bx],dl
    mov [es:bx+1],al
    jmp block_done

io_media_id:
    cmp word [es:bx],0
    jne io_bad_packet
    call io_check_access
    jc block_error
    call io_require_stable_media
    jc block_error
    ; Read the boot record without allowing a fake FORMAT BPB to be
    ; replaced by an unformatted or partially written boot sector.
    cmp byte [bpb_valid],0
    jne .read
    cmp byte [format_override],0
    jne .read
    call block_read_bpb
    jc block_error
    jmp .boot_ready
.read:
    push cs
    pop es
    mov di,sector_buffer
    xor ax,ax
    xor dx,dx
    call hw_rw
    jc block_error
.boot_ready:
    cmp byte [io_function],46h
    je .set
    call io_load_parameters
    cmp byte [sector_buffer+38],29h
    jne .legacy
    mov si,sector_buffer+39
    lea di,[bx+2]
    mov cx,23                 ; serial, volume label, filesystem name
    cld
    rep movsb
    jmp block_done
.legacy:
    cld
    mov word [es:bx+2],0
    mov word [es:bx+4],0
    mov si,volume_label
    lea di,[bx+6]
    mov cx,11
    rep movsb
    mov si,io_fat12_name
    mov cx,8
    rep movsb
    jmp block_done
.set:
    ; Never overwrite old boot code where an extended BPB is absent.
    cmp byte [sector_buffer+38],29h
    jne io_bad_media
    call io_load_parameters
    mov di,bx
    add di,17
    mov si,io_fat12_name
    mov cx,8
    cld
    repe cmpsb
    jne io_bad_media
    push ds
    mov ax,es
    mov ds,ax
    lea si,[bx+2]
    push cs
    pop es
    mov di,sector_buffer+39
    mov cx,23
    rep movsb
    pop ds
    push cs
    pop es
    mov di,sector_buffer
    xor ax,ax
    mov dl,1
    call hw_rw
    jc block_error
    mov si,sector_buffer+43
    mov di,volume_label
    push cs
    pop es
    mov cx,11
    cld
    rep movsb
    jmp block_done

align 2
io_param_ptr: dd 0
io_function: db 0
io_special: db 0
io_error: db 0
io_saved_valid: db 0
format_override: db 0
io_format_started: db 0
disk_access_allowed: db 1
io_target_spt: dw 18
io_seen: dd 0
io_cylinder: dw 0
io_head: dw 0
io_first_track: dw 0
io_first_lba: dw 0
io_verify_lba: dw 0
io_verify_remaining: dw 0
io_remaining: dw 0
io_completed: dw 0
io_cursor_segment: dw 0
io_cursor_offset: dw 0
io_bpb_candidate: times 25 db 0
io_new_ids: times 18 db 0
io_sector_ids: db 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18
io_chrn: times 72 db 0
io_fat12_name: db 'FAT12   '
io_default_bpb:
    dw 512
    db 1
    dw 1
    db 2
    dw 224,2880
    db 0f0h
    dw 9,18,2
    dd 0,0
