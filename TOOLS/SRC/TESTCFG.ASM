; TESTCFG.COM: actual-source RAM-only tests for SPDCFG.COM.
; Build: nasm -f bin testcfg.asm -o TESTCFG.COM
; All source INT21 calls are mocked; fake device chains/SYS storage are
; private RAM. No kernel/MCB/vector/disk/port access or writes.
%define SPDCFG_TEST_ENTRY cfg_test_start
%macro int 1
    %if %1 = 21h
        call cfg_mock_dos
    %else
        %error unexpected sensitive interrupt
    %endif
%endmacro
%include 'SPDCFG.ASM'
%unmacro int 1
%macro NEXT 0
    inc word [cfg_case]
    call cfg_fixture
%endmacro
%macro VALID 0
    call find_driver
    jc cfg_failure
    call validate_driver
    jc cfg_failure
%endmacro
%macro REJECT_ABI 0
    call find_driver
    jc cfg_failure
    call validate_driver
    jnc cfg_failure
    call check_expected
    jc cfg_failure
%endmacro

cfg_test_start:
    cli
    mov ax,cs
    mov ss,ax
    mov sp,cfg_stack_top
    mov ds,ax
    mov es,ax
    sti
    cld
    mov si,80h
    mov di,cfg_real_tail
    mov cx,128
    rep movsb
    mov word [cfg_case],0

    NEXT                          ; argument case 1: (empty)
    mov si,arg_0
    call set_tail
    call parse_arguments
    jc cfg_failure
    cmp byte [change_flags],0
    jne cfg_failure
    cmp word [new_delay],512
    jne cfg_failure
    cmp byte [new_motor],0
    jne cfg_failure
    cmp byte [new_bulk],1
    jne cfg_failure
    cmp byte [new_batch],1
    jne cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 2: /RESET /M:0 /D:128 /B:0 /R:18
    mov si,arg_1
    call set_tail
    call parse_arguments
    jc cfg_failure
    cmp byte [change_flags],31
    jne cfg_failure
    cmp word [new_delay],128
    jne cfg_failure
    cmp byte [new_motor],0
    jne cfg_failure
    cmp byte [new_bulk],0
    jne cfg_failure
    cmp byte [new_batch],18
    jne cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 3: /D:512
    mov si,arg_2
    call set_tail
    call parse_arguments
    jc cfg_failure
    cmp byte [change_flags],2
    jne cfg_failure
    cmp word [new_delay],512
    jne cfg_failure
    cmp byte [new_motor],0
    jne cfg_failure
    cmp byte [new_bulk],1
    jne cfg_failure
    cmp byte [new_batch],1
    jne cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 4: /D:32
    mov si,arg_3
    call set_tail
    call parse_arguments
    jc cfg_failure
    cmp byte [change_flags],2
    jne cfg_failure
    cmp word [new_delay],32
    jne cfg_failure
    cmp byte [new_motor],0
    jne cfg_failure
    cmp byte [new_bulk],1
    jne cfg_failure
    cmp byte [new_batch],1
    jne cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 5: /r:2
    mov si,arg_4
    call set_tail
    call parse_arguments
    jc cfg_failure
    cmp byte [change_flags],16
    jne cfg_failure
    cmp word [new_delay],512
    jne cfg_failure
    cmp byte [new_motor],0
    jne cfg_failure
    cmp byte [new_bulk],1
    jne cfg_failure
    cmp byte [new_batch],2
    jne cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 6: /R:4
    mov si,arg_5
    call set_tail
    call parse_arguments
    jc cfg_failure
    cmp byte [change_flags],16
    jne cfg_failure
    cmp word [new_delay],512
    jne cfg_failure
    cmp byte [new_motor],0
    jne cfg_failure
    cmp byte [new_bulk],1
    jne cfg_failure
    cmp byte [new_batch],4
    jne cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 7: /R:8
    mov si,arg_6
    call set_tail
    call parse_arguments
    jc cfg_failure
    cmp byte [change_flags],16
    jne cfg_failure
    cmp word [new_delay],512
    jne cfg_failure
    cmp byte [new_motor],0
    jne cfg_failure
    cmp byte [new_bulk],1
    jne cfg_failure
    cmp byte [new_batch],8
    jne cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 8: /R:1
    mov si,arg_7
    call set_tail
    call parse_arguments
    jc cfg_failure
    cmp byte [change_flags],16
    jne cfg_failure
    cmp word [new_delay],512
    jne cfg_failure
    cmp byte [new_motor],0
    jne cfg_failure
    cmp byte [new_bulk],1
    jne cfg_failure
    cmp byte [new_batch],1
    jne cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 9: /reset
    mov si,arg_8
    call set_tail
    call parse_arguments
    jc cfg_failure
    cmp byte [change_flags],8
    jne cfg_failure
    cmp word [new_delay],512
    jne cfg_failure
    cmp byte [new_motor],0
    jne cfg_failure
    cmp byte [new_bulk],1
    jne cfg_failure
    cmp byte [new_batch],1
    jne cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 10: /M:2
    mov si,arg_9
    call set_tail
    call parse_arguments
    jnc cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 11: /B:2
    mov si,arg_10
    call set_tail
    call parse_arguments
    jnc cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 12: /D:0
    mov si,arg_11
    call set_tail
    call parse_arguments
    jnc cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 13: /D:64
    mov si,arg_12
    call set_tail
    call parse_arguments
    jnc cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 14: /R:3
    mov si,arg_13
    call set_tail
    call parse_arguments
    jnc cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 15: /R:0
    mov si,arg_14
    call set_tail
    call parse_arguments
    jnc cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 16: /R:512
    mov si,arg_15
    call set_tail
    call parse_arguments
    jnc cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 17: /X
    mov si,arg_16
    call set_tail
    call parse_arguments
    jnc cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 18: /M:1 /M:0
    mov si,arg_17
    call set_tail
    call parse_arguments
    jnc cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 19: /RESET /RESET
    mov si,arg_18
    call set_tail
    call parse_arguments
    jnc cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; argument case 20: /D:
    mov si,arg_19
    call set_tail
    call parse_arguments
    jnc cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; bounded command-tail length
    mov byte [80h],128
    call parse_arguments
    jnc cfg_failure

    NEXT                          ; no matching mounted driver
    mov dword [fake_lol+22h],0ffffffffh
    call find_driver
    jnc cfg_failure
    cmp byte [discovery_reason],1
    jne cfg_failure

    NEXT                          ; duplicate matching driver headers
    mov word [fake_sys],0
    mov ax,cs
    add ax,FAKE_SECOND_PARA
    mov [fake_sys+2],ax
    call find_driver
    jnc cfg_failure
    cmp byte [discovery_reason],3
    jne cfg_failure

    NEXT                          ; bounded non-YEFDD device-chain cycle
    mov word [fake_lol+22h],fake_loop
    mov [fake_lol+24h],cs
    mov word [fake_loop],fake_loop
    mov [fake_loop+2],cs
    call find_driver
    jnc cfg_failure
    cmp byte [discovery_reason],2
    jne cfg_failure

    NEXT                          ; corrupt NUL header rejected
    mov word [fake_lol+2ch],0
    call find_driver
    jnc cfg_failure

    NEXT                          ; known ABI2 accepted
    VALID
    cmp byte [abi_version],2
    jne cfg_failure
    cmp word [stats_offset],100h
    jne cfg_failure

    NEXT                          ; known ABI3 accepted with private marker
    call make_abi3
    VALID
    cmp byte [abi_version],3
    jne cfg_failure
    cmp word [read_batch_offset],15dh
    jne cfg_failure

    NEXT                          ; unknown ABI version refused
    mov word [fake_sys+22h],4
    call save_expected
    REJECT_ABI

    NEXT                          ; old driver lacking SPD4 refused
    mov dword [fake_sys+1eh],0
    call save_expected
    REJECT_ABI

    NEXT                          ; wrong counter length refused
    mov word [fake_sys+26h],84
    call save_expected
    REJECT_ABI

    NEXT                          ; ABI2 cannot accept read-batch update
    mov byte [change_flags],SET_BATCH
    mov byte [new_batch],18
    REJECT_ABI

    NEXT                          ; corrupt ABI3 RDM1 marker refused
    call make_abi3
    mov byte [fake_sys+30h],0
    call save_expected
    REJECT_ABI

    NEXT                          ; strategy offset at exclusive bound
    mov word [fake_sys+6],IMAGE_LIMIT
    call save_expected
    REJECT_ABI

    NEXT                          ; interrupt points into descriptor
    mov word [fake_sys+8],20h
    call save_expected
    REJECT_ABI

    NEXT                          ; cleanup points into statistics
    mov word [fake_sys+16h],100h
    call save_expected
    REJECT_ABI

    NEXT                          ; stats end crosses image limit
    mov word [fake_sys+24h],IMAGE_LIMIT-STATS_BYTES+1
    call save_expected
    REJECT_ABI

    NEXT                          ; motor policy outside image
    mov word [fake_sys+28h],IMAGE_LIMIT
    call save_expected
    REJECT_ABI

    NEXT                          ; delay word crosses final byte
    mov word [fake_sys+2ah],IMAGE_LIMIT-1
    call save_expected
    REJECT_ABI

    NEXT                          ; bulk policy aliases controller config
    mov word [fake_sys+2ch],200h
    call save_expected
    REJECT_ABI

    NEXT                          ; stats overlap controller config
    mov word [fake_sys+24h],200h
    call save_expected
    REJECT_ABI

    NEXT                          ; motor and bulk alias
    mov word [fake_sys+2ch],158h
    call save_expected
    REJECT_ABI

    NEXT                          ; delay word and bulk alias
    mov word [fake_sys+2ch],15bh
    call save_expected
    REJECT_ABI

    NEXT                          ; nonzero raw header offset refused
    call find_driver
    jc cfg_failure
    mov word [header_offset],1
    call validate_driver
    jnc cfg_failure

    NEXT                          ; ABI3 read-batch policy aliases delay
    call make_abi3
    mov word [fake_sys+2eh],15bh
    call save_expected
    REJECT_ABI

    NEXT                          ; read-only snapshot leaves whole SYS unchanged
    VALID
    call apply_and_snapshot
    call check_expected
    jc cfg_failure
    call check_snapshot
    jc cfg_failure

    NEXT                          ; reset clears exactly all22 counters
    VALID
    mov byte [change_flags],RESET_STATS
    push cs
    pop es
    cld
    mov di,expected_sys+100h
    mov cx,STATS_BYTES
    xor ax,ax
    rep stosb
    call apply_and_snapshot
    call check_expected
    jc cfg_failure
    call check_snapshot
    jc cfg_failure

    NEXT                          ; motor-only update touches only exported byte
    VALID
    mov byte [change_flags],SET_MOTOR
    mov byte [new_motor],0
    mov byte [expected_sys+158h],0
    call apply_and_snapshot
    call check_expected
    jc cfg_failure
    call check_snapshot
    jc cfg_failure

    NEXT                          ; delay-only update touches only exported word
    VALID
    mov byte [change_flags],SET_DELAY
    mov word [new_delay],128
    mov word [expected_sys+15ah],128
    call apply_and_snapshot
    call check_expected
    jc cfg_failure
    call check_snapshot
    jc cfg_failure

    NEXT                          ; bulk-only update touches only exported byte
    VALID
    mov byte [change_flags],SET_BULK
    mov byte [new_bulk],0
    mov byte [expected_sys+15ch],0
    call apply_and_snapshot
    call check_expected
    jc cfg_failure
    call check_snapshot
    jc cfg_failure

    NEXT                          ; ABI3 read batch updates only exported byte
    call make_abi3
    VALID
    mov byte [change_flags],SET_BATCH
    mov byte [new_batch],18
    mov byte [expected_sys+15dh],18
    call apply_and_snapshot
    call check_expected
    jc cfg_failure
    call check_snapshot
    jc cfg_failure
    cmp byte [snapshot_batch],18
    jne cfg_failure

    NEXT                          ; combined reset and policies are exact
    call make_abi3
    VALID
    mov byte [change_flags],31
    mov byte [new_motor],0
    mov word [new_delay],32
    mov byte [new_bulk],0
    mov byte [new_batch],8
    mov byte [expected_sys+158h],0
    mov word [expected_sys+15ah],32
    mov byte [expected_sys+15ch],0
    mov byte [expected_sys+15dh],8
    push cs
    pop es
    cld
    mov di,expected_sys+100h
    mov cx,STATS_BYTES
    xor ax,ax
    rep stosb
    call apply_and_snapshot
    call check_expected
    jc cfg_failure
    call check_snapshot
    jc cfg_failure

    NEXT                          ; update preserves caller IF0 and DF1
    VALID
    pushf
    pop dx
    cli
    std
    push dx
    call apply_and_snapshot
    pushf
    pop ax
    pop dx
    cld
    push dx
    popf
    and ax,0600h
    cmp ax,0400h
    jne cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; update preserves caller IF1 and DF0
    VALID
    sti
    cld
    call apply_and_snapshot
    pushf
    pop ax
    and ax,0600h
    cmp ax,0200h
    jne cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; highest valid statistics range accepted
    mov word [fake_sys+24h],IMAGE_LIMIT-STATS_BYTES
    call find_driver
    jc cfg_failure
    call validate_driver
    jc cfg_failure

    NEXT                          ; full utility unknown ABI exits without writes
    mov word [fake_sys+22h],4
    call save_expected
    mov si,cmd_reset
    call set_tail
    call run_utility
    cmp word [cfg_exit],4c01h
    jne cfg_failure
    cmp word [cfg_last_message],msg_abi
    jne cfg_failure
    call check_expected
    jc cfg_failure

    NEXT                          ; full ABI3 command line reset/update/report
    call make_abi3
    mov si,cmd_all
    call set_tail
    mov byte [expected_sys+158h],0
    mov word [expected_sys+15ah],128
    mov byte [expected_sys+15ch],0
    mov byte [expected_sys+15dh],4
    push cs
    pop es
    cld
    mov di,expected_sys+100h
    mov cx,STATS_BYTES
    xor ax,ax
    rep stosb
    call run_utility
    cmp word [cfg_exit],4c00h
    jne cfg_failure
    call check_expected
    jc cfg_failure
    call check_snapshot
    jc cfg_failure
    cmp word [cfg_print_count],44
    jb cfg_failure

    ; Additional actual-source parser cases, with a fresh immutable image.
    mov word [extra_arg_cursor],extra_args
.extra_arguments:
    NEXT
    mov bx,[extra_arg_cursor]
    cmp word [bx],0
    je .profile_cases
    mov si,[bx]
    call set_tail
    call parse_arguments
    pushf
    pop ax
    and al,1
    mov bx,[extra_arg_cursor]
    cmp al,[bx+2]
    jne cfg_failure
    call check_expected
    jc cfg_failure
    add word [extra_arg_cursor],3
    jmp .extra_arguments
.profile_cases:
    call make_final
    VALID
    cmp byte [has_profile],1
    jne cfg_failure
    cmp word [options_offset],203h
    jne cfg_failure
    call apply_and_snapshot
    call check_expected
    jc cfg_failure

    NEXT                         ; SAFE changes only exports, preserves other bits
    call make_final
    mov si,extra_safe
    call set_tail
    call parse_arguments
    jc cfg_failure
    VALID
    mov byte [expected_sys+203h],0a5h
    mov byte [expected_sys+400h],0
    mov byte [expected_sys+401h],1
    mov byte [expected_sys+402h],0
    mov byte [expected_sys+403h],1
    mov byte [expected_sys+404h],0
    call apply_and_snapshot
    call check_expected
    jc cfg_failure
    cmp byte [snapshot_quarantine],0
    jne cfg_failure

    NEXT                         ; FAST only accepts strict controller profile1
    call make_final
    mov si,extra_fast
    call set_tail
    call parse_arguments
    jc cfg_failure
    VALID
    mov byte [expected_sys+203h],0a4h
    mov byte [expected_sys+400h],0
    mov byte [expected_sys+401h],8
    mov byte [expected_sys+402h],1
    mov byte [expected_sys+403h],18
    mov byte [expected_sys+404h],0
    mov byte [expected_sys+15dh],18
    call apply_and_snapshot
    call check_expected
    jc cfg_failure

    NEXT                         ; explicit generic FAST supported on legacy ABI3
    call make_final
    mov byte [fake_sys+405h],0
    call save_expected
    mov si,extra_fast
    call set_tail
    call parse_arguments
    jc cfg_failure
    VALID
    mov byte [expected_sys+203h],0a4h
    mov byte [expected_sys+400h],0
    mov byte [expected_sys+401h],8
    mov byte [expected_sys+402h],0
    mov byte [expected_sys+403h],18
    mov byte [expected_sys+404h],0
    mov byte [expected_sys+15dh],18
    call apply_and_snapshot
    call check_expected
    jc cfg_failure

    NEXT                         ; generic explicit probe-based knobs permitted
    call make_final
    mov byte [fake_sys+405h],0
    mov byte [fake_sys+203h],0a4h
    mov byte [fake_sys+400h],0
    call save_expected
    mov si,extra_knobs
    call set_tail
    call parse_arguments
    jc cfg_failure
    VALID
    mov byte [expected_sys+401h],4
    mov byte [expected_sys+402h],1
    mov byte [expected_sys+403h],18
    mov byte [expected_sys+404h],0
    call apply_and_snapshot
    call check_expected
    jc cfg_failure

    NEXT                         ; /RESET clears all34 counters and no flags
    call make_final
    VALID
    mov byte [change_flags],RESET_STATS
    push cs
    pop es
    mov di,expected_sys+100h
    mov cx,88
    xor ax,ax
    rep stosb
    mov di,expected_sys+440h
    mov cx,16
    rep stosb
    mov di,expected_sys+480h
    mov cx,32
    rep stosb
    call apply_and_snapshot
    call check_expected
    jc cfg_failure

    NEXT                         ; profile descriptor itself crosses7000h
    call make_final
    mov word [fake_sys+40h],IMAGE_LIMIT-1bh
    call save_expected
    REJECT_ABI

    NEXT                         ; cache buffer span crosses7000h
    call make_final
    mov word [fake_sys+340h+16h],IMAGE_LIMIT-18*512+1
    call save_expected
    REJECT_ABI

    NEXT                         ; stats alias cache data
    call make_final
    mov word [fake_sys+300h+14h],1000h
    call save_expected
    REJECT_ABI

    NEXT                         ; quarantine aliases write policy
    call make_final
    mov word [fake_sys+300h+0ah],401h
    call save_expected
    REJECT_ABI

    NEXT                         ; options may only alias config+3 exactly
    call make_final
    mov word [fake_sys+300h+8],204h
    call save_expected
    REJECT_ABI

    NEXT                         ; profile cache export must match CAC1 exactly
    call make_final
    mov word [fake_sys+300h+0eh],406h
    call save_expected
    REJECT_ABI

    NEXT                         ; descriptor version and size rejected
    call make_final
    mov word [fake_sys+300h+6],1ah
    call save_expected
    REJECT_ABI

    NEXT                         ; controller flag cannot alias executable entry
    call make_final
    mov word [fake_sys+300h+12h],50h
    call save_expected
    REJECT_ABI

    NEXT                         ; unknown final metadata does not enable writes
    call make_final
    mov dword [fake_sys+300h],0
    call save_expected
    REJECT_ABI

    NEXT                         ; new knobs cannot mutate legacy ABI3
    call make_abi3
    mov si,extra_knobs
    call set_tail
    call parse_arguments
    jc cfg_failure
    REJECT_ABI

    NEXT                         ; full utility /FAST follows final validated path
    call make_final
    mov si,extra_fast
    call set_tail
    mov byte [expected_sys+203h],0a4h
    mov byte [expected_sys+400h],0
    mov byte [expected_sys+401h],8
    mov byte [expected_sys+402h],1
    mov byte [expected_sys+403h],18
    mov byte [expected_sys+404h],0
    mov byte [expected_sys+15dh],18
    call run_utility
    cmp word [cfg_exit],4c00h
    jne cfg_failure
    call check_expected
    jc cfg_failure

    mov word [extra_latch_cursor],extra_latch_args
.latch_arguments:
    NEXT
    mov bx,[extra_latch_cursor]
    cmp word [bx],0
    je .latch_done
    call make_final
    mov bx,[extra_latch_cursor]
    mov si,[bx]
    call set_tail
    call parse_arguments
    jc cfg_failure
    REJECT_ABI
    add word [extra_latch_cursor],2
    jmp .latch_arguments
.latch_done:
    NEXT                        ; quarantine alone blocks advanced read tuning
    call make_final
    mov byte [fake_sys+203h],0a4h
    call save_expected
    mov si,extra_r18
    call set_tail
    call parse_arguments
    jc cfg_failure
    REJECT_ABI

    NEXT                        ; SAFE alone blocks advanced write tuning
    call make_final
    mov byte [fake_sys+400h],0
    call save_expected
    mov si,extra_w8
    call set_tail
    call parse_arguments
    jc cfg_failure
    REJECT_ABI

    NEXT                        ; conservative individual knobs preserve latch
    call make_final
    mov si,extra_conservative
    call set_tail
    call parse_arguments
    jc cfg_failure
    VALID
    mov byte [expected_sys+404h],0
    call apply_and_snapshot
    call check_expected
    jc cfg_failure

    NEXT                        ; ABI4 generic FAST stores explicit selection
    call make_final
    mov word [fake_sys+22h],4
    mov byte [fake_sys+203h],1
    mov byte [fake_sys+405h],0
    call save_expected
    mov si,extra_fast
    call set_tail
    call parse_arguments
    jc cfg_failure
    VALID
    cmp byte [abi_version],4
    jne cfg_failure
    mov byte [expected_sys+203h],2
    mov byte [expected_sys+400h],0
    mov byte [expected_sys+401h],8
    mov byte [expected_sys+402h],0
    mov byte [expected_sys+403h],18
    mov byte [expected_sys+404h],0
    mov byte [expected_sys+15dh],18
    call apply_and_snapshot
    call check_expected
    jc cfg_failure
    cmp byte [snapshot_batch],18
    jne cfg_failure
    NEXT                        ; ABI4 SAFE retains FAST bit and overrides it
    call make_final
    mov word [fake_sys+22h],4
    mov byte [fake_sys+203h],2
    call save_expected
    mov si,extra_safe
    call set_tail
    call parse_arguments
    jc cfg_failure
    VALID
    mov byte [expected_sys+203h],3
    mov byte [expected_sys+400h],0
    mov byte [expected_sys+401h],1
    mov byte [expected_sys+402h],0
    mov byte [expected_sys+403h],1
    mov byte [expected_sys+404h],0
    call apply_and_snapshot
    call check_expected
    jc cfg_failure
    NEXT                        ; unknown ABI5 remains rejected
    call make_final
    mov word [fake_sys+22h],5
    call save_expected
    REJECT_ABI

    call cfg_restore_tail
    mov dx,cfg_passed
    mov ah,9
    int 21h
    mov ax,[cfg_case]
    call cfg_print_hex
    mov dx,cfg_crlf
    mov ah,9
    int 21h
    mov ax,4c00h
    int 21h
cfg_failure:
    cli
    mov ax,cs
    mov ss,ax
    mov sp,cfg_stack_top
    mov ds,ax
    mov es,ax
    cld
    sti
    call cfg_restore_tail
    mov dx,cfg_failed
    mov ah,9
    int 21h
    movzx eax,word [cfg_case]
    ; print_u32 belongs to included source and its output is mocked, so
    ; use the harness's native hexadecimal routine for a visible failure.
    call cfg_print_hex
    mov dx,cfg_crlf
    mov ah,9
    int 21h
    mov ax,4c01h
    int 21h
cfg_print_hex:
    mov bx,ax
    mov cx,4
.next:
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
    loop .next
    ret
cfg_restore_tail:
    push cs
    pop ds
    push cs
    pop es
    cld
    mov si,cfg_real_tail
    mov di,80h
    mov cx,128
    rep movsb
    ret
set_tail:
    push es
    push cs
    pop es
    mov di,81h
    xor cx,cx
.copy:
    lodsb
    test al,al
    jz .done
    stosb
    inc cx
    jmp .copy
.done:
    mov [80h],cl
    mov byte [di],13
    pop es
    ret
run_utility:
    mov [cfg_run_sp],sp
    jmp start
cfg_fixture:
    push cs
    pop ds
    push cs
    pop es
    cld
    xor ax,ax
    mov di,change_flags
    mov cx,stats_snapshot+STATS_BYTES-change_flags
    rep stosb
    mov word [new_delay],512
    mov byte [new_bulk],1
    mov byte [new_batch],1
    mov word [cfg_print_count],0
    mov byte [80h],0
    mov byte [81h],13
    mov di,fake_lol
    mov cx,80h+18h
    rep stosb
    mov word [fake_lol+26h],8004h
    mov word [fake_lol+2ch],554eh
    mov word [fake_lol+2eh],204ch
    mov word [fake_lol+22h],0
    mov ax,cs
    add ax,FAKE_SYS_PARA
    mov [fake_lol+24h],ax
    mov di,fake_sys
    mov ax,0a5a5h
    mov cx,IMAGE_LIMIT/2
    rep stosw
    mov si,fixture_header
    mov di,fake_sys
    mov cx,fixture_header_end-fixture_header
    rep movsb
    mov si,fixture_header
    mov di,fake_second
    mov cx,fixture_header_end-fixture_header
    rep movsb
    mov di,fake_sys+100h
    mov eax,10000000h
    mov cx,COUNTER_COUNT
.counter:
    stosd
    inc eax
    loop .counter
    mov byte [fake_sys+158h],1
    mov word [fake_sys+15ah],512
    mov byte [fake_sys+15ch],1
    mov byte [fake_sys+15dh],1
    call save_expected
    ret
make_abi3:
    mov word [fake_sys+22h],3
    mov word [fake_sys+2eh],15dh
    mov dword [fake_sys+30h],314d4452h
    mov word [fake_sys+34h],001ah
    mov word [fake_sys+6],36h
    call save_expected
    ret
make_final:
    call make_abi3
    mov dword [fake_sys+36h],'CAC1'
    mov word [fake_sys+3ah],340h
    mov dword [fake_sys+3ch],'PRF1'
    mov word [fake_sys+40h],300h
    mov word [fake_sys+6],50h
    mov word [fake_sys+8],60h
    mov word [fake_sys+16h],70h
    mov dword [fake_sys+300h],'PROF'
    mov word [fake_sys+304h],1
    mov word [fake_sys+306h],1ch
    mov word [fake_sys+308h],203h
    mov word [fake_sys+30ah],400h
    mov word [fake_sys+30ch],401h
    mov word [fake_sys+30eh],402h
    mov word [fake_sys+310h],403h
    mov word [fake_sys+312h],405h
    mov word [fake_sys+314h],440h
    mov word [fake_sys+316h],16
    mov word [fake_sys+318h],480h
    mov word [fake_sys+31ah],32
    mov dword [fake_sys+340h],'CACH'
    mov word [fake_sys+344h],1
    mov word [fake_sys+346h],1eh
    mov word [fake_sys+348h],402h
    mov word [fake_sys+34ah],403h
    mov word [fake_sys+34ch],404h
    mov word [fake_sys+34eh],410h
    mov word [fake_sys+350h],412h
    mov word [fake_sys+352h],480h
    mov word [fake_sys+354h],32
    mov word [fake_sys+356h],1000h
    mov word [fake_sys+358h],0ff0h
    mov word [fake_sys+35ah],3400h
    mov word [fake_sys+35ch],18*512
    mov byte [fake_sys+400h],1
    mov byte [fake_sys+401h],1
    mov byte [fake_sys+402h],0
    mov byte [fake_sys+403h],1
    mov byte [fake_sys+404h],1
    mov byte [fake_sys+405h],1
    mov word [fake_sys+410h],36
    mov word [fake_sys+412h],18
    mov di,fake_sys+440h
    mov eax,12345678h
    mov cx,4
    rep stosd
    mov di,fake_sys+480h
    mov cx,8
    rep stosd
    call save_expected
    ret
save_expected:
    push cs
    pop es
    cld
    mov si,fake_sys
    mov di,expected_sys
    mov cx,EXPECTED_BYTES
    rep movsb
    ret
check_expected:
    push cs
    pop es
    cld
    mov si,fake_sys
    mov di,expected_sys
    mov cx,EXPECTED_BYTES
    repe cmpsb
    jne .bad
    mov di,fake_sys+EXPECTED_BYTES
    mov cx,(IMAGE_LIMIT-EXPECTED_BYTES)/2
    mov ax,0a5a5h
    repe scasw
    jne .bad
    clc
    ret
.bad:
    stc
    ret
check_snapshot:
    push cs
    pop es
    cld
    mov si,fake_sys+100h
    mov di,stats_snapshot
    mov cx,STATS_BYTES
    repe cmpsb
    jne .bad
    mov al,[fake_sys+158h]
    cmp [snapshot_motor],al
    jne .bad
    mov ax,[fake_sys+15ah]
    cmp [snapshot_delay],ax
    jne .bad
    mov al,[fake_sys+15ch]
    cmp [snapshot_bulk],al
    jne .bad
    clc
    ret
.bad:
    stc
    ret
cfg_mock_dos:
    cmp ah,52h
    je .lol
    cmp ah,9
    je .print
    cmp ah,4ch
    je .exit
    jmp cfg_failure
.lol:
    push cs
    pop es
    mov bx,fake_lol
    ret
.print:
    inc word [cs:cfg_print_count]
    mov [cs:cfg_last_message],dx
    ret
.exit:
    mov [cs:cfg_exit],ax
    cli
    mov ax,cs
    mov ss,ax
    mov sp,[cs:cfg_run_sp]
    mov ds,ax
    mov es,ax
    cld
    sti
    ret

cfg_real_tail: times 128 db 0
cfg_case: dw 0
cfg_run_sp: dw 0
cfg_exit: dw 0
cfg_print_count: dw 0
cfg_last_message: dw 0
cfg_passed: db 'TESTCFG: final actual-source RAM checks passed; cases(hex)=','$'
cfg_failed: db 'TESTCFG: FAIL case ', '$'
cfg_crlf: db 13,10,'$'
cmd_reset: db '/RESET',0
cmd_all: db '/RESET /M:0 /D:128 /B:0 /R:4',0
arg_0: db '',0
arg_1: db '/RESET /M:0 /D:128 /B:0 /R:18',0
arg_2: db '/D:512',0
arg_3: db '/D:32',0
arg_4: db '/r:2',0
arg_5: db '/R:4',0
arg_6: db '/R:8',0
arg_7: db '/R:1',0
arg_8: db '/reset',0
arg_9: db '/M:2',0
arg_10: db '/B:2',0
arg_11: db '/D:0',0
arg_12: db '/D:64',0
arg_13: db '/R:3',0
arg_14: db '/R:0',0
arg_15: db '/R:512',0
arg_16: db '/X',0
arg_17: db '/M:1 /M:0',0
arg_18: db '/RESET /RESET',0
arg_19: db '/D:',0
extra_latch_cursor: dw 0
extra_latch_args:
    dw extra_r18,extra_w8,extra_c1,extra_cap9,extra_cap18,arg_3,arg_1,extra_b0,0
extra_r18: db '/R:18',0
extra_b0: db '/B:0',0
extra_conservative: db '/R:1 /W:1 /C:0 /D:512 /B:1',0
extra_arg_cursor: dw 0
extra_args:
%macro ARG 2
    dw %1
    db %2
%endmacro
    ARG extra_w1,0
    ARG extra_w2,0
    ARG extra_w4,0
    ARG extra_w8,0
    ARG extra_w18,1
    ARG extra_c0,0
    ARG extra_c1,0
    ARG extra_c2,1
    ARG extra_cap9,0
    ARG extra_cap18,0
    ARG extra_cap1,1
    ARG extra_safe,0
    ARG extra_fast,0
    ARG extra_mix,1
    ARG extra_modes,1
    ARG extra_repeat,1
    ARG extra_capdup,1
    ARG extra_reset_safe,0
    dw 0
%unmacro ARG 2
extra_w1: db '/W:1',0
extra_w2: db '/W:2',0
extra_w4: db '/W:4',0
extra_w8: db '/W:8',0
extra_w18: db '/W:18',0
extra_c0: db '/C:0',0
extra_c1: db '/C:1',0
extra_c2: db '/C:2',0
extra_cap9: db '/CAP:9',0
extra_cap18: db '/CAP:18',0
extra_cap1: db '/CAP:1',0
extra_safe: db '/SAFE',0
extra_fast: db '/FAST',0
extra_mix: db '/SAFE /R:18',0
extra_modes: db '/SAFE /FAST',0
extra_repeat: db '/FAST /FAST',0
extra_capdup: db '/CAP:9 /CAP:18',0
extra_reset_safe: db '/RESET /SAFE',0
extra_knobs: db '/W:4 /C:1 /CAP:18',0
fixture_header:
    dd 0ffffffffh
    dw 28c0h
    dw 2eh,50h
    db 1,'YEFDD2 '
    db 'YEFD'
    dw 60h
    db 'E365'
    dw 200h
    db 'SPD4'
    dw 2,100h,88,158h,15ah,15ch
fixture_header_end:
fake_lol: times 80h db 0
fake_loop: times 18h db 0
align 16, db 0
fake_second: times 40h db 0
fake_sys: times IMAGE_LIMIT db 0
EXPECTED_BYTES equ 800h
expected_sys: times EXPECTED_BYTES db 0
align 2
cfg_stack: times 2048 db 0
cfg_stack_top:
FAKE_SYS_PARA equ (fake_sys-$$+100h)/16
FAKE_SECOND_PARA equ (fake_second-$$+100h)/16
times -((cfg_stack_top-$$+100h+15)/10000h) db 0
