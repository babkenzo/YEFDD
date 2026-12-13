; PROFILE.INC: conservative/default-fast policy selection for the final SYS.
; Requires validated matching controller/card and accepted FAT12 BPB first.
; exca_config+3: bit0 SAFE, bit1 explicit FAST; other bits invalid.
; No hardware, DOS, BIOS, allocation or timer operation is performed here.
; Root calls profile_apply_valid_media only after strict BPB commit, and
; profile_on_transfer_error with AL=DOS device error before fallback/report.

; CF=1 iff the options byte contains unsupported bits. All registers/other FLAGS preserved.
; Call before hw_init owns resources; caller supplies its normal init error.
profile_validate_options:
    pushf
    cmp byte [cs:exca_config+3],3
    ja .bad
    popf
    clc
    ret
.bad:
    popf
    stc
    ret

; Full32-bit general registers, segments, AL and incoming FLAGS preserved.
; Automatic Cirrus or explicit FAST activates only on stable1.44MB FAT12 media.
; Generic AUTO, SAFE, invalid-option, DD and quarantined states remain conservative.
profile_apply_valid_media:
    pushfd
    cli
    pushad
    call cache_invalidate
    cmp byte [cs:exca_config+3],3
    ja .conservative
    test byte [cs:exca_config+3],1
    jnz .conservative
    cmp byte [cs:profile_quarantined],0
    jne .conservative
    test byte [cs:exca_config+3],2
    jnz .selected
    cmp byte [cs:exca_controller_profile],1
    jne .conservative
.selected:
    cmp byte [cs:hw_present],1
    jne .conservative
    cmp byte [cs:card_configured],1
    jne .conservative
    cmp byte [cs:bpb_valid],1
    jne .conservative
    cmp byte [cs:media_changed],0
    jne .conservative
    cmp byte [cs:format_override],0
    jne .conservative
    cmp word [cs:current_bpb],512
    jne .conservative
    cmp word [cs:sectors_per_track],18
    jne .conservative
    cmp word [cs:heads],2
    jne .conservative
    cmp word [cs:total_sectors],2880
    jne .conservative
    mov byte [cs:max_read_batch],18
    mov byte [cs:write_batch_limit],8
    mov byte [cs:cache_capability_max],18
    mov byte [cs:cache_policy],0
    cmp byte [cs:exca_controller_profile],1
    jne .done                  ; generic FAST reads only requested sectors
    mov byte [cs:cache_policy],1
    jmp .done
.conservative:
    mov byte [cs:max_read_batch],1
    mov byte [cs:write_batch_limit],1
    mov byte [cs:cache_capability_max],1
    mov byte [cs:cache_policy],0
.done:
    popad
    popfd
    ret

; AL=0F is ordinary media change: invalidate without clearing/latching
; quarantine. Generic explicit FAST permits bounded CRC/sector recovery;
; all other profiles/faults retain conservative quarantine.
; A prior quarantine is never cleared by this helper or BPB activation.
profile_on_transfer_error:
    pushfd
    cli
    pushad
    cmp al,0fh
    je .invalidate
    cmp al,4
    je .media_error
    cmp al,8
    jne .quarantine
.media_error:
    cmp byte [cs:exca_config+3],2
    jne .quarantine
    cmp byte [cs:exca_controller_profile],0
    jne .quarantine
    mov byte [cs:profile_media_pending],1
    jmp .invalidate
.quarantine:
    mov byte [cs:profile_media_pending],0
    mov byte [cs:profile_quarantined],1
.invalidate:
    mov byte [cs:max_read_batch],1
    mov byte [cs:write_batch_limit],1
    mov byte [cs:cache_capability_max],1
    mov byte [cs:cache_policy],0
    call cache_invalidate
    popad
    popfd
    ret

 ; Re-arm explicitly selected generic batching only after an actual successful
; physical transfer recovered a CRC/sector error. Timeout/protocol/guard
; faults stay quarantined; SAFE/media/geometry gates are checked again.
profile_recover_after_success:
    pushfd
    pushad
    cmp byte [cs:profile_media_pending],0
    je .done
    mov byte [cs:profile_media_pending],0
    call profile_apply_valid_media
.done:
    popad
    popfd
    ret

align2_profile:
align 2
; Optional root header may point here without changing the existing SPD3 ABI.
profile_descriptor:
    db 'PROF'
    dw 1
    dw profile_descriptor_end-profile_descriptor
    dw exca_config+3
    dw profile_quarantined
    dw write_batch_limit
    dw cache_policy
    dw cache_capability_max
    dw exca_controller_profile
    dw wb_stats_start
    dw wb_stats_end-wb_stats_start
    dw cache_stats_start
    dw cache_stats_end-cache_stats_start
profile_descriptor_end:
profile_quarantined: db 0

profile_media_pending: db 0
