; TESTPROF: actual PROFILE.INC with private RAM and mocked cache invalidation.
; No hardware, DOS tables or vectors are accessed.
; NASM -f bin testprof.asm -o TESTPROF.COM
bits 16
cpu 386
org 100h
    jmp test_start
%include "PROFILE.INC"
%include "FDCMODE.INC"

%macro NEXT 0
    inc word [test_number]
    call fixture
%endmacro
%macro RUN 1
    mov word [tested_helper],%1
    call invoke_helper
    call check_preservation
    jc failure
%endmacro

fixture:
    cld
    push cs
    pop ds
    push cs
    pop es
    mov dword [input_eax],11223344h
    mov dword [expected_registers],11223344h
    mov word [invoke_flags],0ed7h
    mov byte [exca_config+3],0
    mov byte [exca_controller_profile],1
    mov byte [profile_quarantined],0
    mov byte [profile_media_pending],0
    mov byte [hw_present],1
    mov byte [card_configured],1
    mov byte [bpb_valid],1
    mov byte [media_changed],0
    mov byte [format_override],0
    mov word [current_bpb],512
    mov word [sectors_per_track],18
    mov word [heads],2
    mov word [total_sectors],2880
    mov byte [max_read_batch],8
    mov byte [write_batch_limit],4
    mov byte [cache_policy],1
    mov byte [cache_capability_max],18
    mov byte [cache_valid],1
    mov word [cache_calls],0
    ret

invoke_helper:
    push fs
    push gs
    mov ax,1234h
    mov ds,ax
    mov ax,5678h
    mov es,ax
    mov ax,9abch
    mov fs,ax
    mov ax,0def0h
    mov gs,ax
    mov eax,[cs:input_eax]
    mov ebx,55667788h
    mov ecx,99aabbcch
    mov edx,0ddeeff00h
    mov esi,01234567h
    mov edi,89abcdefh
    mov ebp,0fedcba98h
    push word [cs:invoke_flags]
    popf
    pushf
    pop word [cs:expected_flags]
    call near [cs:tested_helper]
    pushf
    pop word [cs:returned_flags]
    mov [cs:returned_eax],eax
    mov [cs:returned_ebx],ebx
    mov [cs:returned_ecx],ecx
    mov [cs:returned_edx],edx
    mov [cs:returned_esi],esi
    mov [cs:returned_edi],edi
    mov [cs:returned_ebp],ebp
    mov [cs:returned_ds],ds
    mov [cs:returned_es],es
    mov [cs:returned_fs],fs
    mov [cs:returned_gs],gs
    sti
    cld
    push cs
    pop ds
    push cs
    pop es
    pop gs
    pop fs
    ret

check_preservation:
    mov si,expected_registers
    mov di,returned_eax
    mov cx,expected_registers_end-expected_registers
    repe cmpsb
    jne .bad
    mov ax,[expected_flags]
    xor ax,[returned_flags]
    and ax,0ed7h
    jnz .bad
    clc
    ret
.bad:
    stc
    ret

test_start:
    push cs
    pop ds
    push cs
    pop es
    cld
    mov word [test_number],0

    NEXT                         ; 1
    RUN profile_apply_valid_media
    call expect_fast
    NEXT                         ; 2
    mov word [invoke_flags],0cd7h
    RUN profile_apply_valid_media
    call expect_fast
    NEXT                         ; 3
    mov byte [exca_config+3],1
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; 4
    mov byte [exca_config+3],4
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; 5
    mov byte [exca_config+3],255
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; 6
    mov byte [profile_quarantined],1
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; 7
    mov byte [exca_controller_profile],0
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; 8
    mov byte [exca_controller_profile],2
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; 9
    mov byte [hw_present],0
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; a
    mov byte [card_configured],0
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; b
    mov byte [bpb_valid],0
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; c
    mov byte [media_changed],1
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; d
    mov byte [format_override],1
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; e
    mov word [current_bpb],256
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; f
    mov word [sectors_per_track],9
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; 10
    mov word [heads],1
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; 11
    mov word [total_sectors],2879
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; 12
    mov byte [exca_config+3],0
    mov word [tested_helper],profile_validate_options
    call invoke_helper
    and word [expected_flags],0fffeh
    call check_preservation
    jc failure
    NEXT                         ; 13
    mov byte [exca_config+3],1
    mov word [tested_helper],profile_validate_options
    call invoke_helper
    and word [expected_flags],0fffeh
    call check_preservation
    jc failure
    NEXT                         ; 14
    mov byte [exca_config+3],4
    mov word [tested_helper],profile_validate_options
    call invoke_helper
    or word [expected_flags],1
    call check_preservation
    jc failure
    NEXT                         ; 15
    mov byte [exca_config+3],255
    mov word [tested_helper],profile_validate_options
    call invoke_helper
    or word [expected_flags],1
    call check_preservation
    jc failure
    NEXT                         ; 16
    mov dword [input_eax],011223300h
    mov dword [expected_registers],011223300h
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],1
    jne failure
    NEXT                         ; 17
    mov dword [input_eax],011223302h
    mov dword [expected_registers],011223302h
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],1
    jne failure
    NEXT                         ; 18
    mov dword [input_eax],011223304h
    mov dword [expected_registers],011223304h
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],1
    jne failure
    NEXT                         ; 19
    mov dword [input_eax],011223308h
    mov dword [expected_registers],011223308h
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],1
    jne failure
    NEXT                         ; 1a
    mov dword [input_eax],01122330ch
    mov dword [expected_registers],01122330ch
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],1
    jne failure
    NEXT                         ; 1b
    mov dword [input_eax],01122330fh
    mov dword [expected_registers],01122330fh
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],0
    jne failure
    NEXT                         ; 1c
    mov dword [input_eax],011223310h
    mov dword [expected_registers],011223310h
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],1
    jne failure
    NEXT                         ; 1d
    mov dword [input_eax],0112233ffh
    mov dword [expected_registers],0112233ffh
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],1
    jne failure
    NEXT                         ; 1e
    mov byte [profile_quarantined],1
    mov dword [input_eax],1122330fh
    mov dword [expected_registers],1122330fh
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],1
    jne failure
    NEXT                         ; 1f
    mov dword [input_eax],11223304h
    mov dword [expected_registers],11223304h
    RUN profile_on_transfer_error
    mov word [cache_calls],0
    RUN profile_apply_valid_media
    call expect_safe
    cmp byte [profile_quarantined],1
    jne failure
    NEXT                         ; 20
    mov dword [input_eax],1122330fh
    mov dword [expected_registers],1122330fh
    RUN profile_on_transfer_error
    mov word [cache_calls],0
    RUN profile_apply_valid_media
    call expect_fast
    cmp byte [profile_quarantined],0
    jne failure
    NEXT                         ; 21
    cmp dword [profile_descriptor],464f5250h
    jne failure
    cmp word [profile_descriptor+4],1
    jne failure
    cmp word [profile_descriptor+6],1ch
    jne failure
    mov si,profile_descriptor+8
    mov di,expected_descriptor
    mov cx,20
    repe cmpsb
    jne failure
    NEXT                         ;22 IF0 error preservesflagsandAL
    mov word [invoke_flags],0cd7h
    mov dword [input_eax],11223304h
    mov dword [expected_registers],11223304h
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],1
    jne failure
    NEXT                         ;23 IF0 mediachange doesnotlatch
    mov word [invoke_flags],0cd7h
    mov dword [input_eax],1122330fh
    mov dword [expected_registers],1122330fh
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],0
    jne failure
    NEXT                         ;24 IF0 validoptions returnsCFclearonly
    mov word [invoke_flags],0cd7h
    mov byte [exca_config+3],1
    mov word [tested_helper],profile_validate_options
    call invoke_helper
    and word [expected_flags],0fffeh
    call check_preservation
    jc failure
    NEXT                         ;25 IF0 invalidoptions returnsCFsetonly
    mov word [invoke_flags],0cd7h
    mov byte [exca_config+3],4
    mov word [tested_helper],profile_validate_options
    call invoke_helper
    or word [expected_flags],1
    call check_preservation
    jc failure

    NEXT                         ; 26 explicit generic FAST
    mov byte [exca_controller_profile],0
    mov byte [exca_config+3],2
    RUN profile_apply_valid_media
    call expect_generic_fast
    NEXT                         ; 27 explicit FAST preserves IF0 and registers
    mov byte [exca_controller_profile],0
    mov byte [exca_config+3],2
    mov word [invoke_flags],0cd7h
    RUN profile_apply_valid_media
    call expect_generic_fast
    NEXT                         ; 28 SAFE overrides retained explicit FAST bit
    mov byte [exca_controller_profile],0
    mov byte [exca_config+3],3
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; 29 quarantine overrides explicit FAST
    mov byte [exca_controller_profile],0
    mov byte [exca_config+3],2
    mov byte [profile_quarantined],1
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; 2a explicit FAST still rejects unvalidated DD
    mov byte [exca_controller_profile],0
    mov byte [exca_config+3],2
    mov word [sectors_per_track],9
    mov word [total_sectors],1440
    RUN profile_apply_valid_media
    call expect_safe
    NEXT                         ; 2b explicit FAST option accepted
    mov byte [exca_config+3],2
    mov word [tested_helper],profile_validate_options
    call invoke_helper
    and word [expected_flags],0fffeh
    call check_preservation
    jc failure
    NEXT                         ; 2c SAFE+FAST bits valid, SAFE wins
    mov byte [exca_config+3],3
    mov word [tested_helper],profile_validate_options
    call invoke_helper
    and word [expected_flags],0fffeh
    call check_preservation
    jc failure

    NEXT                         ; 2d generic FAST sector error awaits real recovery
    mov byte [exca_controller_profile],0
    mov byte [exca_config+3],2
    mov dword [input_eax],11223308h
    mov dword [expected_registers],11223308h
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],0
    jne failure
    cmp byte [profile_media_pending],1
    jne failure
    NEXT                         ; 2e successful generic recovery re-arms policy
    mov byte [exca_controller_profile],0
    mov byte [exca_config+3],2
    mov byte [profile_media_pending],1
    RUN profile_recover_after_success
    call expect_generic_fast
    cmp byte [profile_media_pending],0
    jne failure
    NEXT                         ; 2f generic FAST CRC error awaits recovery
    mov byte [exca_controller_profile],0
    mov byte [exca_config+3],2
    mov dword [input_eax],11223304h
    mov dword [expected_registers],11223304h
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],0
    jne failure
    cmp byte [profile_media_pending],1
    jne failure
    NEXT                         ; 30 protocol errors retain hard quarantine
    mov byte [exca_controller_profile],0
    mov byte [exca_config+3],2
    mov dword [input_eax],1122330ch
    mov dword [expected_registers],1122330ch
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],1
    jne failure
    cmp byte [profile_media_pending],0
    jne failure
    NEXT                         ; 31 Cirrus media-error behavior unchanged
    mov byte [exca_config+3],2
    mov dword [input_eax],11223308h
    mov dword [expected_registers],11223308h
    RUN profile_on_transfer_error
    call expect_safe
    cmp byte [profile_quarantined],1
    jne failure
    NEXT                         ; 32 SAFE wins over pending media recovery
    mov byte [exca_controller_profile],0
    mov byte [exca_config+3],3
    mov byte [profile_media_pending],1
    RUN profile_recover_after_success
    call expect_safe
    cmp byte [profile_media_pending],0
    jne failure

    NEXT                         ; 33 generic8ms step, full register/flag contract
    mov byte [exca_controller_profile],0
    mov dword [expected_registers],1122338fh
    RUN fdc_specify_step
    NEXT                         ; 34 generic16ms head load,ND0
    mov byte [exca_controller_profile],0
    mov dword [expected_registers],11223310h
    RUN fdc_specify_load
    NEXT                         ; 35 Cirrus3ms step unchanged
    mov dword [expected_registers],112233dfh
    RUN fdc_specify_step
    NEXT                         ; 36 Cirrus2ms head load unchanged
    mov dword [expected_registers],11223302h
    RUN fdc_specify_load
    NEXT                         ; 37 unknown profile remains conservative,IF0
    mov byte [exca_controller_profile],255
    mov word [invoke_flags],0cd7h
    mov dword [expected_registers],1122338fh
    RUN fdc_specify_step
    NEXT                         ; 38 unknown profile head load,IF0
    mov byte [exca_controller_profile],255
    mov word [invoke_flags],0cd7h
    mov dword [expected_registers],11223310h
    RUN fdc_specify_load

    mov dx,passed_message
    mov ah,9
    int 21h
    mov ax,4c00h
    int 21h
failure:
    sti
    cld
    push cs
    pop ds
    mov dx,failed_message
    mov ah,9
    int 21h
    mov al,[test_number]
    shr al,4
    call hex_digit
    mov al,[test_number]
    and al,15
    call hex_digit
    mov dx,newline
    mov ah,9
    int 21h
    mov ax,4c01h
    int 21h
hex_digit:
    and al,15
    add al,'0'
    cmp al,'9'
    jbe .out
    add al,7
.out:
    mov dl,al
    mov ah,2
    int 21h
    ret

stats_transfer_ticks: dd 0
stats_buffer_ticks: dd 0
mock_tick: dw 0
tested_helper: dw 0
test_number: dw 0
invoke_flags: dw 0ed7h
expected_flags: dw 0
returned_flags: dw 0
expected_registers:
    dd 11223344h,55667788h,99aabbcch,0ddeeff00h,01234567h,89abcdefh,0fedcba98h
    dw 1234h,5678h,9abch,0def0h
expected_registers_end:
returned_eax: dd 0
returned_ebx: dd 0
returned_ecx: dd 0
returned_edx: dd 0
returned_esi: dd 0
returned_edi: dd 0
returned_ebp: dd 0
returned_ds: dw 0
returned_es: dw 0
returned_fs: dw 0
returned_gs: dw 0
passed_message: db 'TESTPROF: PASS (56 actual-code RAM-only profile/timing tests)',13,10,'$'
failed_message: db 'TESTPROF: FAIL at test 0x','$'
newline: db 13,10,'$'

expect_generic_fast:
    cmp byte [max_read_batch],18
    jne failure
    cmp byte [write_batch_limit],8
    jne failure
    cmp byte [cache_policy],0
    jne failure
    cmp byte [cache_capability_max],18
    jne failure
    jmp expect_invalidated
expect_fast:
    cmp byte [max_read_batch],18
    jne failure
    cmp byte [write_batch_limit],8
    jne failure
    cmp byte [cache_policy],1
    jne failure
    cmp byte [cache_capability_max],18
    jne failure
    jmp expect_invalidated
expect_safe:
    cmp byte [max_read_batch],1
    jne failure
    cmp byte [write_batch_limit],1
    jne failure
    cmp byte [cache_policy],0
    jne failure
    cmp byte [cache_capability_max],1
    jne failure
expect_invalidated:
    cmp byte [cache_valid],0
    jne failure
    cmp word [cache_calls],1
    jne failure
    ret
cache_invalidate:
    pushf
    inc word [cs:cache_calls]
    mov byte [cs:cache_valid],0
    popf
    ret
input_eax: dd 11223344h
exca_config: times 8 db 0
exca_controller_profile: db 1
hw_present: db 1
card_configured: db 1
bpb_valid: db 1
media_changed: db 0
format_override: db 0
current_bpb: dw 512
sectors_per_track: dw 18
heads: dw 2
total_sectors: dw 2880
max_read_batch: db 1
write_batch_limit: db 1
cache_policy: db 0
cache_capability_max: db 1
cache_valid: db 0
cache_calls: dw 0
wb_stats_start: times 16 db 0
wb_stats_end:
cache_stats_start: times 32 db 0
cache_stats_end:
expected_descriptor:
    dw exca_config+3,profile_quarantined,write_batch_limit,cache_policy
    dw cache_capability_max,exca_controller_profile,wb_stats_start,16
    dw cache_stats_start,32
