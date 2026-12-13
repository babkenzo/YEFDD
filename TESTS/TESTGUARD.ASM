; TESTGUARD: actual final CACHE/CHUNK/PROFILE combined regression.
; Build from final/tests: nasm -I../src/ -f bin TESTGUARD.ASM -o TESTGUARD.COM
; No port, disk, real HMA, IVT or DOS-table access. HMA copies are redirected
; into private RAM after the actual production span/encoding routines run.
bits 16
cpu 386
org 100h
    jmp test_start
%define CACHE_TEST_COPY mock_cache_copy
%include "../SRC/CHUNK.INC"
%include "../SRC/PROFILE.INC"
%include "GUARDHMA.INC"
%include "../SRC/CACHEBUF.INC"
%macro NEXT 0
    inc word [test_number]
    call fixture
%endmacro
%macro GOOD 0
    call call_read
    jc failure
    call check_output
    jc failure
%endmacro
%macro COUNT 1
    cmp word [hw_read_chunk_count],%1
    jne failure
%endmacro

test_start:
    cli
    mov ax,cs
    mov ss,ax
    mov sp,test_stack_top
    mov ds,ax
    mov es,ax
    cld
    sti
    cmp byte [cache_policy],0
    jne failure
    cmp byte [cache_capability_max],1
    jne failure
    mov word [test_number],0

    NEXT                          ;01 default-off uses unchanged requested chunk
    mov byte [cache_policy],0
    mov byte [cache_capability_max],1
    GOOD
    COUNT 4
    cmp word [mock_batches],1
    jne failure
    cmp word [mock_last_count],4
    jne failure
    cmp dword [cache_stats_fill_attempts],0
    jne failure

    NEXT                          ;02 no physical proof => no speculative cache
    mov byte [cache_capability_max],1
    GOOD
    COUNT 4
    cmp dword [cache_stats_lookups],0
    jne failure

    NEXT                          ;03 /R1 disables all caching and batching
    mov byte [max_read_batch],1
    GOOD
    COUNT 1
    cmp word [mock_singles],1
    jne failure
    cmp word [mock_batches],0
    jne failure

    NEXT                          ;04 full-head miss returns only requested16
    mov word [test_remaining],16
    GOOD
    COUNT 16
    cmp word [mock_last_lba],36
    jne failure
    cmp word [mock_last_count],18
    jne failure
    cmp word [mock_last_buffer],cache_buffer
    jne failure
    cmp byte [cache_valid],1
    jne failure
    cmp dword [cache_stats_served_sectors],16
    jne failure

    NEXT                          ;05 split DOS request reuses last2 cached sectors
    mov word [test_remaining],16
    GOOD
    call poison_output
    mov word [test_lba],52
    GOOD
    COUNT 2
    cmp word [mock_batches],1
    jne failure
    cmp dword [cache_stats_hits],1
    jne failure

    NEXT                          ;06 crossing to next head triggers one new fill
    GOOD
    call poison_output
    mov word [test_lba],54
    mov word [test_remaining],16
    GOOD
    COUNT 16
    cmp word [mock_batches],2
    jne failure
    cmp word [mock_last_lba],54
    jne failure

    NEXT                          ;07 subrange starts in middle of cached head
    mov word [test_lba],40
    mov word [test_remaining],2
    GOOD
    COUNT 2
    cmp word [mock_last_lba],36
    jne failure
    cmp word [mock_last_count],18
    jne failure

    NEXT                          ;08 end of head never copies beyond last sector
    mov word [test_lba],53
    mov word [test_remaining],18
    GOOD
    COUNT 1

    NEXT                          ;09 DD fills9 and leaves upper guard capacity alone
    call dd_geometry
    mov word [test_lba],18
    mov word [test_remaining],9
    GOOD
    COUNT 9
    cmp word [mock_last_count],9
    jne failure
    call cache_check_guards
    jc failure

    NEXT                          ;10 capability9 suffices for a9-sector head
    call dd_geometry
    mov byte [cache_capability_max],9
    mov word [test_lba],20
    mov word [test_remaining],7
    GOOD
    COUNT 7
    cmp word [mock_last_count],9
    jne failure

    NEXT                          ;11 capability9 does not authorize18-sector head
    mov byte [cache_capability_max],9
    GOOD
    COUNT 4
    cmp dword [cache_stats_fill_attempts],0
    jne failure

    NEXT                          ;12 /R8 is absolute physical fill ceiling
    mov byte [max_read_batch],8
    GOOD
    COUNT 4
    cmp word [mock_last_count],4
    jne failure
    cmp dword [cache_stats_fill_attempts],0
    jne failure

    NEXT                          ;13 existing RAM hit needs no physical command/R2
    GOOD
    call poison_output
    mov byte [max_read_batch],2
    mov word [test_lba],40
    GOOD
    COUNT 4
    cmp word [mock_batches],1
    jne failure

    NEXT                          ;14 /R1 also disables an existing RAM hit
    GOOD
    call poison_output
    mov byte [max_read_batch],1
    mov word [test_lba],40
    GOOD
    COUNT 1
    cmp word [mock_singles],1
    jne failure

    NEXT                          ;15 rejected speculative read still serves requested sector
    mov byte [mock_failure_mode],1
    GOOD
    COUNT 1
    cmp word [mock_single_lba],36
    jne failure
    cmp word [mock_single_buffer],out_buffer
    jne failure
    cmp byte [max_read_batch],1
    jne failure
    cmp byte [cache_capability_max],1
    jne failure
    cmp byte [cache_valid],0
    jne failure
    cmp dword [cache_stats_fill_failures],1
    jne failure

    NEXT                          ;16 failure at another part of head cannot leak partial data
    mov byte [mock_failure_mode],2
    mov word [test_lba],40
    GOOD
    COUNT 1
    cmp word [mock_single_lba],40
    jne failure
    cmp word [mock_single_buffer],out_buffer
    jne failure

    NEXT                          ;17 future requests after fill failure remain single
    mov byte [mock_failure_mode],1
    GOOD
    call poison_output
    mov word [test_lba],37
    GOOD
    COUNT 1
    cmp word [mock_batches],1
    jne failure
    cmp word [mock_singles],2
    jne failure

    NEXT                          ;18 requested sector failure reports zero completed
    mov byte [mock_failure_mode],1
    mov byte [mock_single_error],1
    call call_read
    jnc failure
    cmp al,8
    jne failure
    COUNT 0
    cmp byte [cache_valid],0
    jne failure

    NEXT                          ;19 leading guard corruption falls back single
    mov byte [mock_failure_mode],3
    GOOD
    COUNT 1
    cmp dword [cache_stats_guard_failures],1
    jne failure

    NEXT                          ;20 trailing guard corruption falls back single
    mov byte [mock_failure_mode],4
    GOOD
    COUNT 1
    cmp dword [cache_stats_guard_failures],1
    jne failure

    NEXT                          ;21 reset during fill cannot publish cache
    mov byte [mock_failure_mode],5
    GOOD
    COUNT 1
    cmp byte [cache_valid],0
    jne failure
    cmp byte [max_read_batch],1
    jne failure

    NEXT                          ;22 profile changed during fill cannot publish cache
    mov byte [mock_failure_mode],6
    GOOD
    COUNT 1
    cmp byte [cache_valid],0
    jne failure

    NEXT                          ;23 unused DD capacity is guarded too
    call dd_geometry
    mov byte [mock_failure_mode],7
    GOOD
    COUNT 1
    cmp dword [cache_stats_guard_failures],1
    jne failure

    NEXT                          ;24 corrupt cache guard on hit is never trusted
    GOOD
    call poison_output
    mov byte [cache_guard_after],0
    GOOD
    COUNT 1
    cmp word [mock_batches],1
    jne failure
    cmp word [mock_singles],1
    jne failure

    NEXT                          ;25 explicit invalidation forces a fresh physical fill
    GOOD
    call cache_invalidate
    call poison_output
    GOOD
    cmp word [mock_batches],2
    jne failure
    cmp dword [cache_stats_invalidations],1
    jne failure

    NEXT                          ;26 timing-profile change misses cached data
    GOOD
    mov word [hw_delay_iterations],128
    call poison_output
    GOOD
    cmp word [mock_batches],2
    jne failure

    NEXT                          ;27 media latch never permits a cache hit
    GOOD
    mov byte [media_changed],1
    call poison_output
    GOOD
    cmp word [mock_batches],2
    jne failure
    cmp dword [cache_stats_hits],0
    jne failure

    NEXT                          ;28 invalid BPB never permits cache use
    mov byte [bpb_valid],0
    GOOD
    cmp dword [cache_stats_lookups],0
    jne failure

    NEXT                          ;29 FORMAT override never permits cache use
    mov byte [format_override],1
    GOOD
    cmp dword [cache_stats_lookups],0
    jne failure

    NEXT                          ;30 absent hardware never permits cache use
    mov byte [hw_present],0
    GOOD
    cmp dword [cache_stats_lookups],0
    jne failure

    NEXT                          ;31 disabled disk access never permits cache use
    mov byte [disk_access_allowed],0
    GOOD
    cmp dword [cache_stats_lookups],0
    jne failure

    NEXT                          ;32 unsupported geometry never causes full-head fill
    mov word [heads],1
    GOOD
    cmp dword [cache_stats_lookups],0
    jne failure

    NEXT                          ;33 empty caller request is rejected without I/O
    mov word [test_remaining],0
    call call_read
    jnc failure
    cmp al,5
    jne failure
    COUNT 0
    cmp word [mock_batches],0
    jne failure
    cmp word [mock_singles],0
    jne failure

    NEXT                          ;34 full32-bit caller registers survive hardware clobber
    mov eax,0a1b20024h
    mov ebx,0b1b21234h
    mov ecx,0c1c20004h
    mov edx,0d1d20000h
    mov esi,0e1e22345h
    mov edi,0f1f20000h
    mov di,out_buffer
    mov ebp,0abab3456h
    push cs
    pop es
    call hw_read_chunk
    jc failure
    cmp eax,0a1b20000h
    jne failure
    cmp ebx,0b1b21234h
    jne failure
    cmp ecx,0c1c20004h
    jne failure
    cmp edx,0d1d20000h
    jne failure
    cmp esi,0e1e22345h
    jne failure
    cmp ebp,0abab3456h
    jne failure
    cmp di,out_buffer
    jne failure
    shr edi,16
    cmp di,0f1f2h
    jne failure

    NEXT                          ;35 equivalent original FAR-wrap destination is normalized
    xor eax,eax
    mov ax,cs
    shl eax,4
    add eax,out_buffer
    sub eax,0fff0h
    jc failure
    shr eax,4
    mov [test_buffer+2],ax
    mov word [test_buffer],0fff0h
    call call_read
    jc failure
    cmp di,0fff0h
    jne failure
    mov ax,es
    cmp ax,[test_buffer+2]
    jne failure
    call check_output
    jc failure

    NEXT                          ;36 valid last HMA sector maps only into private shadow
    mov word [test_buffer],0fe00h
    mov word [test_buffer+2],0ffffh
    mov word [test_remaining],1
    call call_read
    jc failure
    COUNT 1
    cmp word [mock_copy_segment],0ffffh
    jne failure
    cmp word [mock_copy_offset],0fe00h
    jne failure
    cmp byte [hma_shadow],36
    jne failure
    cmp byte [hma_guard_after],0a5h
    jne failure

    NEXT                          ;37 invalid HMA span rejected before RAM destination write
    mov word [test_buffer],0ff00h
    mov word [test_buffer+2],0ffffh
    mov word [test_remaining],1
    call call_read
    jnc failure
    cmp al,5
    jne failure
    COUNT 0
    cmp word [mock_copy_calls],0
    jne failure

    NEXT                          ;38 invalidation preserves32-bit registers and FLAGS
    mov byte [cache_valid],1
    mov eax,11223344h
    mov ebx,55667788h
    stc
    std
    call cache_invalidate
    pushf
    pop dx
    cld
    test dx,1
    jz failure
    test dx,0400h
    jz failure
    cmp eax,11223344h
    jne failure
    cmp ebx,55667788h
    jne failure
    cmp byte [cache_valid],0
    jne failure

    NEXT                          ;39 physical disk change before a hit rejects stale bytes
    GOOD
    call poison_output
    mov byte [mock_change_result],0ffh
    call call_read
    jnc failure
    cmp al,0fh
    jne failure
    COUNT 0
    cmp byte [cache_valid],0
    jne failure
    cmp byte [media_changed],1
    jne failure
    cmp word [mock_batches],1
    jne failure

    NEXT                          ;40 not-ready before cache access preserves empty destination
    mov byte [mock_change_error],1
    call call_read
    jnc failure
    cmp al,2
    jne failure
    COUNT 0
    cmp word [mock_batches],0
    jne failure

    NEXT                          ;41 corrupt hit guard latches profile quarantine
    GOOD
    call poison_output
    mov byte [cache_guard_after],0
    GOOD
    COUNT 1
    call expect_quarantine
    call profile_apply_valid_media
    call expect_quarantine
    cmp word [mock_batches],1
    jne failure
    cmp word [mock_singles],1
    jne failure

    NEXT                          ;42 corrupt leading fill guard latches quarantine
    mov byte [mock_failure_mode],3
    GOOD
    COUNT 1
    call expect_quarantine
    call profile_apply_valid_media
    call expect_quarantine

    NEXT                          ;43 corrupt trailing fill guard latches quarantine
    mov byte [mock_failure_mode],4
    GOOD
    COUNT 1
    call expect_quarantine
    call profile_apply_valid_media
    call expect_quarantine

    NEXT                          ;44 unused DD capacity corruption also quarantines
    call dd_geometry
    mov byte [mock_failure_mode],7
    GOOD
    COUNT 1
    call expect_quarantine
    call profile_apply_valid_media
    call expect_quarantine

    NEXT                          ;45 ordinary media change invalidates without latching
    GOOD
    call poison_output
    mov byte [mock_change_result],0ffh
    call call_read
    jnc failure
    cmp al,0fh
    jne failure
    COUNT 0
    call expect_conservative
    cmp byte [profile_quarantined],0
    jne failure
    ; Simulate the later successful strictBPB commit, not a silent retry.
    mov byte [bpb_valid],1
    mov byte [media_changed],0
    mov byte [mock_change_result],1
    call profile_apply_valid_media
    cmp byte [profile_quarantined],0
    jne failure
    cmp byte [max_read_batch],18
    jne failure
    cmp byte [write_batch_limit],8
    jne failure
    cmp byte [cache_policy],1
    jne failure
    cmp byte [cache_capability_max],18
    jne failure
    cmp byte [cache_valid],0
    jne failure

    NEXT                          ;46 media change cannot clear an older quarantine
    mov byte [profile_quarantined],1
    mov al,0fh
    call profile_on_transfer_error
    call expect_quarantine
    call profile_apply_valid_media
    call expect_quarantine

    NEXT                          ;47 failed prefetch still falls back original request
    mov word [test_lba],40
    mov byte [mock_failure_mode],1
    GOOD
    COUNT 1
    cmp word [mock_single_lba],40
    jne failure
    cmp word [mock_single_buffer],out_buffer
    jne failure
    call expect_quarantine
    call profile_apply_valid_media
    call expect_quarantine
    cmp word [mock_batches],1
    jne failure
    cmp word [mock_singles],1
    jne failure

    NEXT                          ;48 failed original-sector fallback reports zero count
    mov word [test_lba],40
    mov byte [mock_failure_mode],1
    mov byte [mock_single_error],1
    call call_read
    jnc failure
    cmp al,8
    jne failure
    COUNT 0
    cmp word [mock_single_lba],40
    jne failure
    cmp word [mock_single_buffer],out_buffer
    jne failure
    call expect_quarantine

    NEXT                          ;49 SAFE application prevents reuse of a valid hit
    GOOD
    call poison_output
    mov byte [exca_config+3],1
    call profile_apply_valid_media
    call expect_conservative
    GOOD
    COUNT 1
    cmp word [mock_batches],1
    jne failure
    cmp word [mock_singles],1
    jne failure
    cmp dword [cache_stats_hits],0
    jne failure

    mov dx,passed_message
    mov ah,9
    int 21h
    mov ax,4c00h
    int 21h
failure:
    push cs
    pop ds
    push cs
    pop es
    cld
    mov dx,failed_message
    mov ah,9
    int 21h
    mov ax,[test_number]
    call print_hex
    mov dx,newline_message
    mov ah,9
    int 21h
    mov ax,4c01h
    int 21h
print_hex:
    mov bx,ax
    mov cx,4
.loop:
    rol bx,4
    mov dl,bl
    and dl,15
    add dl,'0'
    cmp dl,'9'
    jbe .out
    add dl,7
.out:
    mov ah,2
    int 21h
    loop .loop
    ret
call_read:
    mov ax,[test_lba]
    mov cx,[test_remaining]
    les di,[test_buffer]
    call hw_read_chunk
    ret
fixture:
    push cs
    pop ds
    push cs
    pop es
    cld
    mov di,cache_policy
    mov cx,cache_stats_end-cache_policy
    xor ax,ax
    rep stosb
    mov di,mock_start
    mov cx,mock_end-mock_start
    rep stosb
    mov byte [profile_quarantined],0
    mov byte [exca_config+3],0
    mov byte [exca_controller_profile],1
    mov word [current_bpb],512
    mov byte [write_batch_limit],8
    mov byte [cache_policy],1
    mov byte [cache_capability_max],18
    mov byte [max_read_batch],18
    mov byte [mock_change_result],1
    mov byte [bpb_valid],1
    mov byte [media_changed],0
    mov byte [format_override],0
    mov byte [disk_access_allowed],1
    mov byte [hw_present],1
    mov byte [card_configured],1
    mov word [sectors_per_track],18
    mov word [heads],2
    mov word [total_sectors],2880
    mov byte [fdc_rate],0
    mov word [hw_port],320h
    mov word [hw_delay_iterations],512
    mov byte [bulk_delay_enabled],1
    mov word [test_lba],36
    mov word [test_remaining],4
    mov word [test_buffer],out_buffer
    mov [test_buffer+2],cs
    call cache_poison
    call poison_output
    mov di,hma_guard_before
    mov cx,(hma_guard_after+16-hma_guard_before)/2
    mov ax,0a5a5h
    rep stosw
    ret
dd_geometry:
    mov word [sectors_per_track],9
    mov word [total_sectors],1440
    mov byte [fdc_rate],2
    ret
poison_output:
    push es
    push cs
    pop es
    mov di,out_guard_before
    mov cx,(out_guard_after+16-out_guard_before)/2
    mov ax,0a5a5h
    cld
    rep stosw
    pop es
    ret
check_output:
    push cs
    pop es
    mov si,out_buffer
    mov bx,[test_lba]
    mov bp,[hw_read_chunk_count]
    or bp,bp
    jz .bad
.sector:
    mov cx,512
.byte:
    cmp [si],bl
    jne .bad
    inc si
    loop .byte
    inc bx
    dec bp
    jnz .sector
    mov di,out_guard_before
    mov cx,8
    mov ax,0a5a5h
    repe scasw
    jne .bad
    mov di,si
    mov cx,out_guard_after+16
    sub cx,di
    shr cx,1
    repe scasw
    jne .bad
    clc
    ret
.bad:
    stc
    ret

; The physical mocks deliberately clobber high register halves and ES.
hw_change:
    cmp byte [mock_change_error],0
    jne .bad
    mov al,[mock_change_result]
    cmp al,0ffh
    jne .ok
    call cache_invalidate
    mov byte [max_read_batch],1
    mov al,0fh
    call profile_on_transfer_error
    mov al,0ffh
.ok:
    clc
    ret
.bad:
    mov al,2
    stc
    ret
hw_read_multiple:
    inc word [mock_batches]
    mov [mock_last_lba],ax
    mov [mock_last_count],cx
    mov [mock_last_buffer],di
    mov [mock_last_buffer+2],es
    cmp byte [mock_failure_mode],1
    je .fail
    call mock_pattern
    cmp byte [mock_failure_mode],2
    je .fail
    cmp byte [mock_failure_mode],3
    jne .trailer
    mov byte [cs:cache_guard_before],0
.trailer:
    cmp byte [mock_failure_mode],4
    jne .reset
    mov byte [cs:cache_guard_after],0
.reset:
    cmp byte [mock_failure_mode],5
    jne .profile
    call cache_invalidate
    mov byte [cs:max_read_batch],1
.profile:
    cmp byte [mock_failure_mode],6
    jne .unused
    inc word [cs:hw_delay_iterations]
.unused:
    cmp byte [mock_failure_mode],7
    jne .good
    mov byte [cs:cache_buffer+9*512],0
.good:
    call mock_clobber
    xor al,al
    clc
    ret
.fail:
    call cache_invalidate
    call mock_clobber
    mov al,4
    call profile_on_transfer_error
    stc
    ret
hw_rw:
    inc word [mock_singles]
    mov [mock_single_lba],ax
    mov [mock_single_buffer],di
    mov [mock_single_buffer+2],es
    mov word [hw_read_chunk_count],1
    cmp byte [mock_single_error],0
    jne .fail
    mov cx,1
    call mock_pattern
    call mock_clobber
    xor al,al
    clc
    ret
.fail:
    call cache_invalidate
    call mock_clobber
    mov al,8
    call profile_on_transfer_error
    stc
    ret
mock_pattern:
    pushad
    mov bx,ax
    mov bp,cx
    cld
.sector:
    mov al,bl
    mov cx,512
    rep stosb
    inc bx
    dec bp
    jnz .sector
    popad
    ret
mock_clobber:
    mov eax,0deadbeefh
    mov ebx,11223344h
    mov ecx,22334455h
    mov edx,33445566h
    mov esi,44556677h
    mov edi,55667788h
    mov ebp,66778899h
    push ax
    mov ax,1111h
    mov es,ax
    pop ax
    ret
mock_cache_copy:
    inc word [cs:mock_copy_calls]
    mov [cs:mock_copy_offset],di
    mov [cs:mock_copy_segment],es
    push ax
    mov ax,es
    cmp ax,0ffffh
    jne .ordinary
    push cs
    pop es
    mov di,hma_shadow
.ordinary:
    pop ax
    rep movsd
    ret

max_read_batch: db 18
bpb_valid: db 1
media_changed: db 0
format_override: db 0
disk_access_allowed: db 1
hw_present: db 1
card_configured: db 1
sectors_per_track: dw 18
heads: dw 2
total_sectors: dw 2880
fdc_rate: db 0
hw_port: dw 320h
hw_delay_iterations: dw 512
bulk_delay_enabled: db 1
test_number: dw 0
test_lba: dw 36
test_remaining: dw 4
test_buffer: dd 0
mock_start:
mock_batches: dw 0
mock_singles: dw 0
mock_last_lba: dw 0
mock_last_count: dw 0
mock_last_buffer: dd 0
mock_single_lba: dw 0
mock_single_buffer: dd 0
mock_failure_mode: db 0
mock_single_error: db 0
mock_change_result: db 0
mock_change_error: db 0
mock_copy_calls: dw 0
mock_copy_offset: dw 0
mock_copy_segment: dw 0
mock_end:
passed_message: db 'TESTGUARD: 49 actual-source combined cache/profile checks passed.',13,10,'$'
failed_message: db 'TESTGUARD: FAIL case ', '$'
newline_message: db 13,10,'$'
align 16,db 0
out_guard_before: times 16 db 0a5h
out_buffer: times 18*512 db 0
out_guard_after: times 16 db 0a5h
hma_guard_before: times 16 db 0a5h
hma_shadow: times 512 db 0
hma_guard_after: times 16 db 0a5h
align 2
test_stack: times 2048 db 0
test_stack_top:
times -((test_stack_top-$$+100h+15)/10000h) db 0

expect_quarantine:
    cmp byte [profile_quarantined],1
    jne failure
expect_conservative:
    cmp byte [max_read_batch],1
    jne failure
    cmp byte [write_batch_limit],1
    jne failure
    cmp byte [cache_policy],0
    jne failure
    cmp byte [cache_capability_max],1
    jne failure
    cmp byte [cache_valid],0
    jne failure
    ret
exca_config: times 8 db 0
exca_controller_profile: db 1
current_bpb: dw 512
write_batch_limit: db 8
wb_stats_start: times 16 db 0
wb_stats_end:
combined_test_end:
times -((combined_test_end-$$+100h+15)/10000h) db 0
