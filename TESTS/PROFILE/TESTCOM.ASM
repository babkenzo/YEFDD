; TESTCOM: RAM-only tests of the actual genuine COM loader source.
; Build COMFAKE.SYS first, then: nasm -f bin testcom.asm -o TESTCOM.COM
; INT21/INT2F/INT10 and IN/OUT inside loader-com.asm are intercepted.
; Every loader LoL/CDS/DPB/device destination is private RAM in this COM.
; Real process PSP command tail/environment pointer are saved/restored.
; No real DOS tables, interrupt vectors, I/O ports, disk, or MCB are changed.
%define YEFDD_TEST_ENTRY com_test_start
%define YEFDD_SYS_FILE 'COMFAKE.SYS'
%macro int 1
    %if %1 = 21h
        call mock_dos
    %elif %1 = 2fh
        call mock_multiplex
    %elif %1 = 10h
        call mock_video
    %else
        %error unexpected interrupt in loader under test
    %endif
%endmacro
%macro in 2
    %ifnidni %1, al
        %error unexpected IN destination in loader under test
    %endif
    %ifnidni %2, dx
        %error unexpected IN port in loader under test
    %endif
    call mock_port_in
%endmacro
%macro out 2
    %ifnidni %1, dx
        %error unexpected OUT port in loader under test
    %endif
    %ifnidni %2, al
        %error unexpected OUT source in loader under test
    %endif
    call mock_port_out
%endmacro
%include 'LOADER-COM.ASM'
%unmacro int 1
%unmacro in 2
%unmacro out 2

%macro NEXT 0
    inc word [test_number]
    call test_fixture
%endmacro
%macro EXPECT_EXIT 1
    cmp word [mock_exit],%1
    jne test_failure
%endmacro
%macro EXPECT_MSG 1
    cmp word [mock_message],%1
    jne test_failure
%endmacro
%macro EXPECT_NO_INIT 0
    cmp byte [driver_image+1fh],0
    jne test_failure
    cmp byte [driver_image+20h],0
    jne test_failure
%endmacro
%macro EXPECT_UNLINKED 0
    call check_unlinked
    jc test_failure
%endmacro

com_test_start:
    cli
    mov ax,cs
    mov ss,ax
    mov sp,test_stack_top
    mov ds,ax
    mov es,ax
    cld
    sti
    mov ax,[2ch]
    mov [real_environment],ax
    mov si,80h
    mov di,real_tail
    mov cx,128
    rep movsb
    mov word [test_number],0

    NEXT                          ; 01 PSP included exactly once; all pointers fit
    mov ax,KEEP_PARAS
    shl ax,4
    cmp ax,resident_end
    jb test_failure
    sub ax,resident_end
    cmp ax,15
    ja test_failure
    mov ax,DRIVER_PARAGRAPH
    shl ax,4
    cmp ax,driver_image
    jne test_failure
    mov ax,loader_stack_top
    cmp ax,resident_end
    jne test_failure
    cmp word [100h],5a4dh          ; entry is not a renamed MZ EXE
    je test_failure
    mov ax,new_dpb
    cmp ax,100h
    jb test_failure
    mov ax,driver_image
    and ax,15
    jnz test_failure

    NEXT                          ; 02 exact-size owned MCB signature M
    call use_fake_psp
    call check_owned_memory
    jc test_failure

    NEXT                          ; 03 final DOS MCB signature Z
    call use_fake_psp
    mov byte [fake_mcb],'Z'
    call check_owned_memory
    jc test_failure

    NEXT                          ; 04 invalid MCB signature
    call use_fake_psp
    mov byte [fake_mcb],'X'
    call check_owned_memory
    jnc test_failure

    NEXT                          ; 05 MCB owned by another process
    call use_fake_psp
    inc word [fake_mcb+1]
    call check_owned_memory
    jnc test_failure

    NEXT                          ; 06 one paragraph short cannot be retained
    call use_fake_psp
    dec word [fake_mcb+3]
    call check_owned_memory
    jnc test_failure

    NEXT                          ; 07 actual ORG100 embedded SYS segment/API
    call check_driver_image
    jc test_failure
    mov ax,cs
    add ax,DRIVER_PARAGRAPH
    cmp [driver_segment],ax
    jne test_failure
    mov es,ax
    cmp word [es:12h],4559h
    jne test_failure
    cmp word [es:14h],4446h
    jne test_failure
    cmp word [driver_strategy+2],ax
    jne test_failure
    cmp word [driver_interrupt+2],ax
    jne test_failure
    cmp word [driver_cleanup+2],ax
    jne test_failure

    NEXT                          ; 08 full startup /D, DOS6 profile, no attach
    call set_dry_tail
    call run_loader
    EXPECT_EXIT 4c00h
    EXPECT_NO_INIT
    EXPECT_UNLINKED
    cmp word [mock_ah53_calls],1
    jne test_failure
    cmp word [mock_free_calls],0
    jne test_failure
    cmp word [mock_setvector_calls],0
    jne test_failure
    cmp word [mock_port_reads],2
    jne test_failure

    NEXT                          ; 09 full startup /D, observed DOS7 DPB tail
    call set_dry_tail
    mov word [mock_version],0a07h
    call run_loader
    EXPECT_EXIT 4c00h
    EXPECT_NO_INIT
    EXPECT_UNLINKED
    cmp word [mock_ah53_cx],4558h
    jne test_failure
    cmp word [mock_ah53_dx],4152h
    jne test_failure
    cmp byte [mock_ah53_seed],0
    jne test_failure
    cmp dword [new_dpb+29h],33
    jne test_failure
    cmp dword [new_dpb+2dh],2848
    jne test_failure

    NEXT                          ; 0A unknown DOS profile exits before tables/ports
    mov word [mock_version],1406h
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG version_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 0B active Windows INT2F/1600
    mov byte [mock_win1600],3
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG windows_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 0C active Windows INT2F/160A
    mov word [mock_win160a],0
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG windows_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 0D invalid argument
    mov byte [80h],2
    mov word [81h],'/' | ('X' << 8)
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 0E duplicate device chain member
    mov word [fake_device+0bh],4559h
    mov word [fake_device+0dh],4446h
    mov byte [fake_device+0fh],'D'
    mov byte [fake_device+11h],' '
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG duplicate_message
    EXPECT_NO_INIT
    EXPECT_UNLINKED
    cmp word [mock_port_reads],0
    jne test_failure

    NEXT                          ; 0F invalid NUL signature
    mov word [fake_lol+2ch],0
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG tables_message
    EXPECT_NO_INIT
    EXPECT_UNLINKED

    NEXT                          ; 10 AH53 canary overflow rejected before ports
    mov byte [mock_bad_ah53],1
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG tables_message
    EXPECT_NO_INIT
    EXPECT_UNLINKED
    cmp word [mock_port_reads],0
    jne test_failure

    NEXT                          ; 11 AH53 wrong FAT12 field rejected
    mov byte [mock_bad_ah53],2
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG tables_message
    EXPECT_NO_INIT
    EXPECT_UNLINKED

    NEXT                          ; 12 AH53 wrong DOS7 extended field rejected
    mov word [mock_version],0a07h
    mov byte [mock_bad_ah53],3
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG tables_message
    EXPECT_NO_INIT
    EXPECT_UNLINKED

    NEXT                          ; 13 absent card detected before INIT
    mov byte [mock_status],0
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG controller_message
    EXPECT_NO_INIT
    EXPECT_UNLINKED

    NEXT                          ; 14 incompatible controller ID before INIT
    mov byte [mock_controller],0ffh
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG controller_message
    EXPECT_NO_INIT
    EXPECT_UNLINKED

    NEXT                          ; 15 embedded SYS private API rejection
    mov word [driver_image+12h],0
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG image_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 16 INIT packet error rolls back, no links
    mov byte [init_packet+5],1
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG init_failure_message
    call check_rollback
    jc test_failure

    NEXT                          ; 17 INIT unexpected unit count rolls back
    mov byte [init_packet+5],2
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG init_failure_message
    call check_rollback
    jc test_failure

    NEXT                          ; 18 INIT end beyond embedded SYS rolls back
    mov byte [init_packet+5],4
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG init_failure_message
    call check_rollback
    jc test_failure

    NEXT                          ; 19 INIT BPB mismatch rolls back
    mov byte [init_packet+5],8
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG init_failure_message
    call check_rollback
    jc test_failure

    NEXT                          ; 1A rollback refusal retains memory, no links
    mov byte [init_packet+5],11h
    call run_loader
    EXPECT_EXIT 3101h
    call check_rollback
    jc test_failure
    cmp word [mock_tsr_paras],KEEP_PARAS
    jne test_failure
    cmp word [mock_bios_chars],0
    je test_failure

    NEXT                          ; 1B changed snapshot after INIT prevents commit
    mov byte [init_packet+5],20h
    mov word [init_packet+6],fake_lol
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG init_failure_message
    cmp byte [driver_image+1fh],1
    jne test_failure
    cmp byte [driver_image+20h],1
    jne test_failure
    cmp word [fake_lol+22h],fake_device
    jne test_failure
    cmp word [fake_dpb+2*3dh+19h],0ffffh
    jne test_failure
    cmp word [fake_cds+3*58h+43h],0
    jne test_failure
    call check_break_restored
    jc test_failure

    NEXT                          ; 1C environment release failure precedes INIT
    mov byte [mock_free_error],1
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG memory_message
    EXPECT_NO_INIT
    EXPECT_UNLINKED
    cmp word [mock_free_calls],1
    jne test_failure
    cmp word [mock_setvector_calls],0
    jne test_failure
    mov ax,cs
    add ax,FAKE_ENV_PARA
    cmp [2ch],ax
    jne test_failure

    NEXT                          ; 1D shared environment is never freed
    inc word [fake_env_mcb+1]
    call run_loader
    EXPECT_EXIT 3100h
    call check_committed
    jc test_failure
    cmp word [mock_free_calls],0
    jne test_failure
    mov ax,cs
    add ax,FAKE_ENV_PARA
    cmp [2ch],ax
    jne test_failure

    NEXT                          ; 1E successful DOS6 private links and TSR math
    call run_loader
    EXPECT_EXIT 3100h
    call check_committed
    jc test_failure
    cmp word [mock_free_calls],1
    jne test_failure
    cmp word [2ch],0
    jne test_failure

    NEXT                          ; 1F successful DOS7 private links and TSR math
    mov word [mock_version],0a07h
    call run_loader
    EXPECT_EXIT 3100h
    call check_committed
    jc test_failure
    cmp word [new_dpb+21h],0ffffh
    jne test_failure
    cmp dword [new_dpb+2dh],2848
    jne test_failure

    NEXT                          ; 20 DOS7 32 reserved CDS slots still selects D
    mov word [mock_version],0a07h
    mov byte [fake_lol+21h],32
    call set_dry_tail
    call run_loader
    EXPECT_EXIT 4c00h
    EXPECT_NO_INIT
    cmp byte [raw_last_drive],32
    jne test_failure
    cmp byte [last_drive],26
    jne test_failure
    cmp byte [selected_drive],3
    jne test_failure

    NEXT                          ; 21 obsolete XMS1600 AL80 is allowed real DOS
    mov byte [mock_win1600],80h
    call set_dry_tail
    call run_loader
    EXPECT_EXIT 4c00h
    EXPECT_NO_INIT
    EXPECT_UNLINKED

    NEXT                          ; 22 CDS pointer wrapping rejected before access
    mov word [fake_lol+16h],0ffb0h
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG no_letter_message
    EXPECT_NO_INIT

    NEXT                          ; 23 DPB full-layout bounds rejected before access
    mov word [fake_lol],0fff0h
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG tables_message
    EXPECT_NO_INIT

    NEXT                          ; 24 null DPB chain cannot attach
    mov dword [fake_lol],0
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG tables_message
    EXPECT_NO_INIT

    NEXT                          ; 25 AH53 unsupported output cannot write guards
    mov word [mock_version],0a07h
    call run_loader
    EXPECT_EXIT 3100h
    cmp word [new_dpb_guard],0a5a5h
    jne test_failure
    cmp word [new_dpb_guard+14],0a5a5h
    jne test_failure
    cmp word [new_cds+45h],new_dpb
    jne test_failure
    mov ax,cs
    cmp [new_cds+47h],ax
    jne test_failure

    NEXT                          ; 26 SAFE/parser coverage
    mov si,safe_tail_0
    call set_test_tail
    call run_loader
    EXPECT_EXIT 3100h
    call check_committed
    jc test_failure
    cmp byte [point_config+3],1
    jne test_failure
    call check_config_copy
    jc test_failure

    NEXT                          ; 27 SAFE/parser coverage
    mov si,safe_tail_1
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c00h
    EXPECT_NO_INIT
    EXPECT_UNLINKED
    cmp byte [point_config+3],1
    jne test_failure
    call check_config_copy
    jc test_failure

    NEXT                          ; 28 SAFE/parser coverage
    mov si,safe_tail_2
    call set_test_tail
    mov word [mock_version],0a07h
    call run_loader
    EXPECT_EXIT 4c00h
    EXPECT_NO_INIT
    cmp byte [point_config+3],1
    jne test_failure
    call check_config_copy
    jc test_failure
    cmp byte [point_config+2],1
    jne test_failure

    NEXT                          ; 29 SAFE/parser coverage
    mov si,safe_tail_3
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c00h
    EXPECT_NO_INIT
    cmp byte [point_config+3],1
    jne test_failure
    call check_config_copy
    jc test_failure
    cmp byte [point_config+2],3
    jne test_failure

    NEXT                          ; 2a SAFE/parser coverage
    mov si,safe_tail_4
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 2b SAFE/parser coverage
    mov si,safe_tail_5
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 2c SAFE/parser coverage
    mov si,safe_tail_6
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 2d SAFE/parser coverage
    mov si,safe_tail_7
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 2e SAFE/parser coverage
    mov si,safe_tail_8
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 2f SAFE/parser coverage
    mov si,safe_tail_9
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 30 SAFE/parser coverage
    mov si,safe_tail_10
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 31 SAFE/parser coverage
    mov si,safe_tail_11
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 32 SAFE/parser coverage
    mov si,safe_tail_12
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 33 SAFE/parser coverage
    mov si,safe_tail_13
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 34 SAFE/parser coverage
    mov byte [80h],128
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 35 SAFE/parser coverage
    mov byte [point_config+3],4
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 36 SAFE/parser coverage
    mov byte [point_config+3],4
    call check_driver_image
    jnc test_failure
    EXPECT_NO_INIT
    EXPECT_UNLINKED

    NEXT                          ; 37 SAFE/parser coverage
    mov si,safe_tail_14
    call set_test_tail
    call run_loader
    EXPECT_EXIT 3100h
    call check_committed
    jc test_failure
    cmp byte [point_config+3],1
    jne test_failure
    call check_config_copy
    jc test_failure

    NEXT                          ; 38 SAFE/parser coverage
    mov si,safe_tail_15
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure

    NEXT                          ; 39 SAFE/parser coverage
    mov word [mock_version],0a07h
    call run_loader
    EXPECT_EXIT 3100h
    call check_committed
    jc test_failure
    cmp byte [point_config+3],0
    jne test_failure
    call check_config_copy
    jc test_failure

    NEXT                          ; 3a FAST committed to embedded config
    mov si,fast_tail_0
    call set_test_tail
    call run_loader
    EXPECT_EXIT 3100h
    call check_committed
    jc test_failure
    cmp byte [point_config+3],2
    jne test_failure
    call check_config_copy
    jc test_failure
    NEXT                          ; 3b mixed case FAST + socket + dry run DOS7
    mov si,fast_tail_1
    call set_test_tail
    mov word [mock_version],0a07h
    call run_loader
    EXPECT_EXIT 4c00h
    EXPECT_NO_INIT
    cmp byte [point_config+3],2
    jne test_failure
    cmp byte [point_config+2],1
    jne test_failure
    call check_config_copy
    jc test_failure
    NEXT                          ; 3c conflicting modes rejected
    mov si,fast_tail_2
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure
    NEXT                          ; 3d reverse conflicting modes rejected
    mov si,fast_tail_3
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure
    NEXT                          ; 3e malformed FAST suffix rejected
    mov si,fast_tail_4
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure
    NEXT                          ; 3f truncated FAST rejected
    mov si,fast_tail_5
    call set_test_tail
    call run_loader
    EXPECT_EXIT 4c01h
    EXPECT_MSG usage_message
    call check_early_exit
    jc test_failure
    call restore_real_psp
    mov dx,test_passed
    mov ah,9
    int 21h
    mov ax,4c00h
    int 21h

test_failure:
    push cs
    pop ds
    push cs
    pop es
    cld
    call restore_real_psp
    mov dx,test_failed
    mov ah,9
    int 21h
    mov ax,[test_number]
    call test_print_hex
    mov dx,test_crlf
    mov ah,9
    int 21h
    mov ax,4c01h
    int 21h

test_print_hex:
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

restore_real_psp:
    push cs
    pop ds
    push cs
    pop es
    cld
    mov ax,[real_environment]
    mov [2ch],ax
    mov si,real_tail
    mov di,80h
    mov cx,128
    rep movsb
    ret

run_loader:
    mov [run_sp],sp
    jmp loader_start

set_dry_tail:
    mov byte [80h],2
    mov word [81h],'/' | ('D' << 8)
    mov byte [83h],13
    ret

use_fake_psp:
    mov ax,cs
    add ax,FAKE_PSP_PARA
    mov [psp_segment],ax
    mov byte [fake_mcb],'M'
    mov [fake_mcb+1],ax
    mov word [fake_mcb+3],KEEP_PARAS
    ret

test_fixture:
    push cs
    pop ds
    push cs
    pop es
    cld
    xor ax,ax
    mov di,fake_start
    mov cx,fake_end-fake_start
    rep stosb
    mov di,mock_start
    mov cx,mock_end-mock_start
    rep stosb
    mov di,lol_ptr
    mov cx,break_masked-lol_ptr+1
    rep stosb
    mov di,new_dpb
    mov cx,3dh+16+58h+30
    rep stosb
    mov byte [init_packet],30
    mov dword [driver_image],0ffffffffh
    mov word [driver_image+4],28c0h
    mov word [driver_image+12h],4559h
    mov word [driver_image+14h],4446h
    mov byte [driver_image+1eh],0
    mov byte [driver_image+1fh],0
    mov byte [driver_image+20h],0
    mov word [point_config+2],0
    mov byte [80h],0
    mov byte [81h],13
    mov word [mock_version],1606h
    mov word [mock_win160a],1
    mov byte [mock_controller],82h
    mov byte [mock_status],0bfh
    mov word [lol_ptr],fake_lol
    mov [lol_ptr+2],cs
    mov word [fake_lol],fake_dpb
    mov [fake_lol+2],cs
    mov word [fake_lol+10h],512
    mov word [fake_lol+16h],fake_cds
    mov [fake_lol+18h],cs
    mov byte [fake_lol+20h],3
    mov byte [fake_lol+21h],26
    mov word [fake_lol+22h],fake_device
    mov [fake_lol+24h],cs
    mov word [fake_lol+26h],8004h
    mov word [fake_lol+2ch],554eh
    mov word [fake_lol+2eh],204ch
    mov dword [fake_device],0ffffffffh
    mov di,fake_cds
    xor bx,bx
.cds:
    mov al,bl
    add al,'A'
    mov [di],al
    mov word [di+1],5c3ah
    cmp bx,3
    jae .cds_free
    mov word [di+43h],4000h
.cds_free:
    add di,58h
    inc bx
    cmp bx,32
    jb .cds
    mov di,fake_dpb
    xor bx,bx
.dpb:
    mov [di],bl
    mov ax,di
    add ax,3dh
    mov [di+19h],ax
    mov [di+1bh],cs
    add di,3dh
    inc bx
    cmp bx,3
    jb .dpb
    mov dword [fake_dpb+2*3dh+19h],0ffffffffh
    mov byte [fake_env_mcb],'M'
    mov [fake_env_mcb+1],cs
    mov word [fake_env_mcb+3],1
    mov ax,cs
    add ax,FAKE_ENV_PARA
    mov [2ch],ax
    ret

check_unlinked:
    cmp byte [fake_lol+20h],3
    jne .bad
    cmp word [fake_lol+22h],fake_device
    jne .bad
    mov ax,cs
    cmp [fake_lol+24h],ax
    jne .bad
    cmp dword [fake_dpb+2*3dh+19h],0ffffffffh
    jne .bad
    cmp word [fake_cds+3*58h+43h],0
    jne .bad
    clc
    ret
.bad:
    stc
    ret

check_early_exit:
    cmp word [mock_lol_calls],0
    jne .bad
    cmp word [mock_port_reads],0
    jne .bad
    cmp word [mock_free_calls],0
    jne .bad
    cmp byte [driver_image+1fh],0
    jne .bad
    cmp byte [driver_image+20h],0
    jne .bad
    jmp check_unlinked
.bad:
    stc
    ret

check_break_restored:
    cmp word [mock_setvector_calls],2
    jne .bad
    cmp word [mock_vector_offset],fake_break_entry
    jne .bad
    mov ax,cs
    cmp [mock_vector_segment],ax
    jne .bad
    cmp byte [break_masked],0
    jne .bad
    clc
    ret
.bad:
    stc
    ret

check_rollback:
    cmp byte [driver_image+1fh],1
    jne .bad
    cmp byte [driver_image+20h],1
    jne .bad
    call check_break_restored
    jc .bad
    jmp check_unlinked
.bad:
    stc
    ret

check_committed:
    cmp byte [driver_image+1fh],1
    jne .bad
    cmp byte [driver_image+20h],0
    jne .bad
    cmp word [mock_tsr_paras],KEEP_PARAS
    jne .bad
    cmp byte [fake_lol+20h],4
    jne .bad
    cmp word [fake_lol+22h],0
    jne .bad
    mov ax,[driver_segment]
    cmp [fake_lol+24h],ax
    jne .bad
    cmp word [fake_dpb+2*3dh+19h],new_dpb
    jne .bad
    mov ax,cs
    cmp [fake_dpb+2*3dh+1bh],ax
    jne .bad
    cmp word [fake_cds+3*58h+43h],4000h
    jne .bad
    cmp word [fake_cds+3*58h+45h],new_dpb
    jne .bad
    cmp [fake_cds+3*58h+47h],ax
    jne .bad
    cmp byte [new_dpb],3
    jne .bad
    cmp word [driver_image],fake_device
    jne .bad
    cmp [driver_image+2],ax
    jne .bad
    jmp check_break_restored
.bad:
    stc
    ret

; All helpers below are called in place of sensitive instructions in
; the included loader; the harness's own display/exit use native DOS.
mock_dos:
    cmp ax,3306h
    je .version
    cmp ah,52h
    je .lol
    cmp ah,53h
    je mock_ah53
    cmp ax,3523h
    je .getvector
    cmp ax,2523h
    je .setvector
    cmp ah,49h
    je .free
    cmp ah,9
    je .print
    cmp ah,2
    je .character
    cmp ah,4ch
    je mock_terminal
    cmp ah,31h
    je .tsr
    jmp test_failure
.version:
    mov bx,[cs:mock_version]
    ret
.lol:
    inc word [cs:mock_lol_calls]
    push cs
    pop es
    mov bx,fake_lol
    ret
.getvector:
    push cs
    pop es
    mov bx,fake_break_entry
    ret
.setvector:
    inc word [cs:mock_setvector_calls]
    mov [cs:mock_vector_offset],dx
    mov [cs:mock_vector_segment],ds
    ret
.free:
    inc word [cs:mock_free_calls]
    cmp byte [cs:mock_free_error],0
    jne .free_error
    clc
    ret
.free_error:
    stc
    ret
.print:
    mov [cs:mock_message],dx
    ret
.character:
    ret
.tsr:
    mov [cs:mock_tsr_paras],dx
    jmp mock_terminal

mock_terminal:
    mov [cs:mock_exit],ax
    cli
    mov ax,cs
    mov ss,ax
    mov sp,[cs:run_sp]
    mov ds,ax
    mov es,ax
    cld
    sti
    ret

mock_multiplex:
    cmp ax,1600h
    je .old
    cmp ax,160ah
    jne test_failure
    mov ax,[cs:mock_win160a]
    ret
.old:
    mov al,[cs:mock_win1600]
    ret

mock_video:
    inc word [cs:mock_bios_chars]
    ret

mock_port_out:
    mov [cs:mock_index],al
    ret
mock_port_in:
    inc word [cs:mock_port_reads]
    mov al,[cs:mock_index]
    and al,3fh
    cmp al,1
    je .status
    or al,al
    jne test_failure
    mov al,[cs:mock_controller]
    ret
.status:
    mov al,[cs:mock_status]
    ret

mock_ah53:
    inc word [cs:mock_ah53_calls]
    mov [cs:mock_ah53_cx],cx
    mov [cs:mock_ah53_dx],dx
    mov al,[es:bp]
    mov [cs:mock_ah53_seed],al
    cmp bp,new_dpb
    jne test_failure
    cmp si,bootstrap_bpb
    jne test_failure
    mov ax,ds
    mov di,cs
    cmp ax,di
    jne test_failure
    mov ax,es
    cmp ax,di
    jne test_failure
    pusha
    push ds
    push cs
    pop ds
    mov si,dpb_template
    mov di,bp
    mov cx,21h
    cmp word [mock_version],0a07h
    jne .copy
    mov cx,3dh
.copy:
    cld
    rep movsb
    mov al,[mock_ah53_seed]
    mov [es:bp],al
    cmp byte [mock_bad_ah53],1
    jne .field
    mov byte [es:bp+3dh],0
.field:
    cmp byte [mock_bad_ah53],2
    jne .extended
    mov word [es:bp+2],1024
.extended:
    cmp byte [mock_bad_ah53],3
    jne .done
    mov dword [es:bp+29h],0
.done:
    pop ds
    popa
    ret
fake_break_entry:
    iret

real_environment: dw 0
real_tail: times 128 db 0
run_sp: dw 0
test_number: dw 0
test_passed: db 'TESTCOM: 63 actual-source RAM-only COM loader/SAFE/FAST checks passed.',13,10,'$'
test_failed: db 'TESTCOM: FAIL case ', '$'
test_crlf: db 13,10,'$'
mock_start:
mock_exit: dw 0
mock_version: dw 0
mock_win1600: db 0
mock_win160a: dw 0
mock_controller: db 0
mock_status: db 0
mock_index: db 0
mock_lol_calls: dw 0
mock_port_reads: dw 0
mock_ah53_calls: dw 0
mock_ah53_cx: dw 0
mock_ah53_dx: dw 0
mock_ah53_seed: db 0
mock_bad_ah53: db 0
mock_message: dw 0
mock_free_calls: dw 0
mock_free_error: db 0
mock_setvector_calls: dw 0
mock_vector_offset: dw 0
mock_vector_segment: dw 0
mock_tsr_paras: dw 0
mock_bios_chars: dw 0
mock_end:
dpb_template:
    db 0,0,0,2,0,0,1,0,2,0e0h,0,21h,0,20h,0bh,9
    db 0,13h,0,0,0,0,0,0f0h,0,0,0,0,0,0,0,0ffh
    db 0ffh,0ffh,0ffh,0,0,0,0,0,0,21h,0,0,0,20h,0bh,0
    db 0,9,0,0,0,0,0,0,0,0,0,0,0
fake_start:
fake_lol: times 80h db 0
fake_cds: times 32*58h db 0
fake_dpb: times 3*3dh db 0
fake_device: times 18h db 0
align 16, db 0
fake_mcb: times 10h db 0
fake_psp: times 100h db 0
fake_env_mcb: times 10h db 0
fake_env: times 10h db 0
fake_end:
align 2
test_stack: times 2048 db 0
test_stack_top:
FAKE_PSP_PARA equ (fake_psp-$$+100h)/16
FAKE_ENV_PARA equ (fake_env-$$+100h)/16
; A full test image must also stay within its private COM address space.
times -((test_stack_top-$$+100h+15)/10000h) db 0

set_test_tail:
    push cs
    pop es
    xor cx,cx
    lodsb
    mov [80h],al
    mov cl,al
    mov di,81h
    cld
    rep movsb
    mov byte [di],13
    ret
check_config_copy:
    push cs
    pop es
    mov di,[driver_image+1ch]
    add di,driver_image
    mov si,point_config
    mov cx,8
    cld
    repe cmpsb
    jne .bad
    clc
    ret
.bad:
    stc
    ret
safe_tail_0: db 5,'/SAFE'
safe_tail_1: db 8,'/SAFE /D'
safe_tail_2: db 13,'/sAfE /s:1 /d'
safe_tail_3: db 13,'/D /S:3 /SAFE'
safe_tail_4: db 4,'/SAF'
safe_tail_5: db 6,'/SAFEX'
safe_tail_6: db 7,'/SAFE:1'
safe_tail_7: db 4,'/S:4'
safe_tail_8: db 2,'/S'
safe_tail_9: db 3,'/SA'
safe_tail_10: db 8,'/SAFE /X'
safe_tail_11: db 7,'/SAFE/D'
safe_tail_12: db 6,'/DUMMY'
safe_tail_13: db 5,'/S:1X'
safe_tail_14: db 11,'/SAFE /SAFE'
safe_tail_15: db 8,'/SAFE /?'

test_image_end:
times -((test_image_end-$$+100h+15)/10000h) db 0

fast_tail_0: db 5,'/FAST'
fast_tail_1: db 13,'/fAsT /s:1 /d'
fast_tail_2: db 11,'/FAST /SAFE'
fast_tail_3: db 11,'/SAFE /FAST'
fast_tail_4: db 6,'/FASTX'
fast_tail_5: db 4,'/FAS'
