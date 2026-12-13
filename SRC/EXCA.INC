; Intel 82365-compatible direct point enabler. No SS/CS calls.
; All controller index/data pairs are atomic against interrupt handlers.
; The optional CL-PD6729 PCI preflight requires a 386 or later CPU.
cpu 386
; Requires a reserved 4K memory hole (target JEMMEX X=D000-DFFF).
exca_config:
    dw 03e0h                    ; index port; data is +1
    db 0                        ; socket index 0..3 (64 registers each)
    db 0                        ; reserved flags
    dw 0d000h                   ; segment of excluded 4K host memory window
    dw 0320h                    ; requested eight-port card I/O window
hw_init:
    call cache_invalidate
    push cs
    pop ds
    push cs
    pop es
    mov byte [hw_stage],1
    cmp byte [exca_config+2],3
    ja exca_init_bad
    mov ax,[exca_config+4]
    test ax,00ffh
    jnz exca_init_bad
    cmp ax,0c800h
    jb exca_init_bad
    cmp ax,0e000h
    jae exca_init_bad
    mov ax,[exca_config+6]
    test ax,7
    jnz exca_init_bad
    cmp ax,0200h
    jb exca_init_bad
    cmp ax,03c8h
    ja exca_init_bad
    mov [hw_port],ax
    xor al,al
    call exca_get
    mov [exca_ident],al
    and al,0f0h
    cmp al,80h
    jne exca_init_bad
    mov al,1
    call exca_get
    and al,0ch
    cmp al,0ch
    jne exca_init_bad
    mov byte [hw_stage],2
    ; Refuse a socket already serving another driver.
    mov al,6
    call exca_get
    test al,0dfh
    jnz exca_init_bad
    mov [exca_old_windows],al
    mov byte [hw_stage],82h      ; explicit PCI CL-PD6729 profile preflight
    call exca_cirrus_preflight
    jc exca_init_bad
    mov byte [hw_stage],2
    ; Snapshot only registers this enabler changes/restores: 02/03 and
    ; 05..15. Avoid read-to-clear CSC04 and all vendor-specific registers.
    mov bx,2
.snapshot:
    cmp bl,4
    je .next
    mov al,bl
    call exca_get
    mov [exca_saved+bx],al
.next:
    inc bx
    cmp bx,16h
    jb .snapshot
    mov byte [exca_owned],1
    ; Disable socket windows/interrupt routing while preparing power.
    mov al,6
    mov ah,[exca_old_windows]
    and ah,20h
    call exca_put
    mov ax,0005h
    call exca_put
    mov ax,2003h                ; I/O card, RESET asserted, no IRQ
    call exca_put
    mov ax,4002h                ; outputs and Vcc off, Vpp off
    call exca_put
    mov ax,2
    call tick_delay
    mov ax,0d002h               ; 5V, output enable, no reset on resume
    call exca_put
    mov ax,8
    call tick_delay
    mov ax,6003h                ; release RESET; no system IRQ
    call exca_put
    mov ax,5
    call tick_delay
    mov byte [hw_stage],3
    mov al,1
    call exca_get
    test al,40h
    jz exca_init_cleanup
    and al,0ch
    cmp al,0ch
    jne exca_init_cleanup
    call exca_map_attribute
    mov byte [hw_stage],4
    call exca_read_cis
    jc exca_init_cleanup
    ; Only a validated Y-E DATA card may receive COR writes. Set before
    ; the first write so failed readback also takes the cleanup path.
    mov byte [exca_card_enabled],1
    ; Restore reset/option register to configuration 0 before selecting it.
    mov es,[exca_config+4]
    mov byte [es:07f0h],0
    call hw_io_delay
    mov al,[exca_option]
    mov [es:07f0h],al
    call hw_io_delay
    mov al,[es:07f0h]
    and al,3fh
    cmp al,[exca_option]
    jne exca_init_cleanup
    mov byte [hw_stage],5
    ; Attribute mapping is no longer needed after COR programming.
    mov al,6
    mov ah,[exca_old_windows]
    and ah,20h
    call exca_put
    mov ax,[hw_port]
    mov ah,al
    mov al,8
    call exca_put
    mov ax,[hw_port]
    mov al,9
    call exca_put
    mov ax,[hw_port]
    add ax,7
    mov ah,al
    mov al,0ah
    call exca_put
    mov ax,[hw_port]
    add ax,7
    mov al,0bh
    call exca_put
    mov al,7
    mov ah,[exca_saved+7]
    and ah,0f0h
    or ah,8                     ; 8-bit I/O; Cirrus timer1 / generic wait
    call exca_put
    mov al,6
    mov ah,[exca_old_windows]
    and ah,20h
    or ah,40h                   ; enable I/O window 0 LAST
    call exca_put
    mov byte [card_configured],1
    mov byte [hw_present],1
    mov byte [hw_stage],6
    call fdc_reset
    jc exca_init_cleanup
    call motor_timer_install
    jc exca_init_cleanup
    mov byte [hw_stage],7
    clc
    ret
exca_init_cleanup:
    call hw_release
exca_init_bad:
    mov al,0ch
    stc
    ret

; Detect the CL-PD6729 through PCI BIOS, without probing vendor registers
; on unrelated Intel/Ricoh controllers. A matching PCI BAR selects the exact
; ThinkPad 560 profile below. All PCI operations are find/read operations.
; No PCI command, BAR, voltage, offset or timing register is reprogrammed.
; References: PD6729 datasheet sections 5.2/5.5/8.1/8.6/10.1/10.3/10.7/11.
exca_cirrus_preflight:
    push ds
    push es
    pushad
    mov byte [exca_controller_profile],0
    mov word [exca_pci_index],0
.find:
    mov si,[exca_pci_index]
    mov cx,1100h                ; Cirrus PD6729 PCI device
    mov dx,1013h
    mov ax,0b102h               ; Find PCI Device (read-only)
    call exca_pci_call
    jc .good                   ; no matching PCI device / no PCI BIOS
    or ah,ah
    jnz .good
    mov [exca_pci_device],bx
    mov bx,[exca_pci_device]
    mov di,10h
    mov ax,0b10ah               ; Read Configuration DWORD, BAR0
    call exca_pci_call
    jc .bad
    or ah,ah
    jnz .bad
    test cl,1                  ; BAR0 must name I/O space
    jz .next
    mov eax,ecx
    and eax,0fffffffch
    movzx edx,word [exca_config]
    cmp eax,edx
    jne .next
    mov byte [exca_controller_profile],1
    cmp byte [exca_config+2],1
    ja .bad                    ; PD6729 has exactly two sockets
    mov bx,[exca_pci_device]
    mov di,4
    mov ax,0b109h               ; Read Configuration WORD, Command
    call exca_pci_call
    jc .bad
    or ah,ah
    jnz .bad
    and cx,3                   ; both PCI I/O and memory decoding required
    cmp cx,3
    jne .bad
    mov al,16h
    call exca_get
    test al,2                  ; reject 3.3V selection; Y-E DATA needs 5V
    jnz .bad
    mov al,1eh
    call exca_get_raw           ; MiscCtl2 is chip-global, NOT socket+1Eh
    test al,4                  ; reject a controller suspended by its owner
    jnz .bad
    mov al,36h
    call exca_get
    or al,al                   ; host I/O must reach the same card address
    jnz .bad
    mov al,37h
    call exca_get
    or al,al
    jnz .bad
    mov al,5                   ; memory window0 PCI address bits31..24
    call exca_ext_get
    or al,al                   ; D0000 aperture requires upper page zero
    jnz .bad
    ; IOCTL07 bit3 selects timing set1 on Cirrus. These exact values are
    ; the verified target profile, not a universal PD6729 requirement.
    mov al,3dh
    call exca_get
    cmp al,1
    jne .bad
    mov al,3eh
    call exca_get
    cmp al,14h
    jne .bad
    mov al,3fh
    call exca_get
    cmp al,8
    jne .bad
    jmp .good
.next:
    inc word [exca_pci_index]
    cmp word [exca_pci_index],16
    jb .find                   ; bounded enumeration of matching devices
.good:
    popad
    pop es
    pop ds
    clc
    ret
.bad:
    popad
    pop es
    pop ds
    stc
    ret

; PCI BIOS returns registers/status normally; segment registers are kept
; valid even if a BIOS implementation changes DS or ES. Never use B10B+,
; which are configuration-write functions.
exca_pci_call:
    push ds
    push es
    int 1ah
    pop es
    pop ds
    ret

; AL is an absolute controller index (for chip-global Cirrus registers).
; Only AL and no flags are changed.
exca_get_raw:
    pushf
    cli
    push dx
    mov dx,[exca_config]
    out dx,al
    call hw_io_delay
    inc dx
    in al,dx
    pop dx
    popf
    ret

; AL extended index -> AL data, preserving other registers and flags.
; Selecting extended index05 is the only temporary write in this probe;
; restore the old selector before allowing interrupts or returning.
exca_ext_get:
    pushf
    cli
    push bx
    push cx
    mov ch,ah
    mov bl,al
    mov al,2eh
    call exca_get
    mov bh,al
    mov ah,bl
    mov al,2eh
    call exca_put
    mov al,2fh
    call exca_get
    push ax
    mov ah,bh
    mov al,2eh
    call exca_put
    pop ax
    mov ah,ch
    pop cx
    pop bx
    popf
    ret

; AL register -> AL value, all other registers/flags preserved.
exca_get:
    pushf
    cli
    push dx
    push bx
    mov bl,al
    mov al,[exca_config+2]
    shl al,6
    add al,bl
    mov dx,[exca_config]
    out dx,al
    call hw_io_delay
    inc dx
    in al,dx
    pop bx
    pop dx
    popf
    ret
; AL register, AH value, preserves all registers/flags.
exca_put:
    pushf
    cli
    push ax
    push bx
    push dx
    mov bl,al
    mov al,[exca_config+2]
    shl al,6
    add al,bl
    mov dx,[exca_config]
    out dx,al
    call hw_io_delay
    inc dx
    mov al,ah
    out dx,al
    call hw_io_delay
    pop dx
    pop bx
    pop ax
    popf
    ret

exca_map_attribute:
    ; Map host 4K page -> card attribute address zero.
    ; offset = (card_page - host_page) mod 16384.
    mov ax,[exca_config+4]
    shr ax,8
    mov [exca_host_page],ax
    mov ah,al
    mov al,10h
    call exca_put
    mov ax,[exca_host_page]
    mov al,11h
    call exca_put
    mov ax,[exca_host_page]
    mov ah,al
    mov al,12h
    call exca_put
    mov ax,[exca_host_page]
    or ah,0c0h                  ; conservative memory access waits
    mov al,13h
    call exca_put
    mov ax,[exca_host_page]
    neg ax
    and ax,3fffh
    mov [exca_card_offset],ax
    mov ah,al
    mov al,14h
    call exca_put
    mov ax,[exca_card_offset]
    or ah,40h                   ; attribute memory, writable for COR
    mov al,15h
    call exca_put
    mov al,6
    mov ah,[exca_old_windows]
    and ah,20h
    or ah,1
    call exca_put
    ret

exca_read_cis:
    mov es,[exca_config+4]
    xor di,di
    mov si,exca_cis
    mov cx,512
.copy:
    mov al,[es:di]
    mov [si],al
    add di,2                    ; attribute CIS bytes occupy even addresses
    inc si
    loop .copy
    mov byte [exca_cis_flags],0
    xor bx,bx
.tuple:
    cmp bx,510
    jae .bad
    mov al,[exca_cis+bx]
    cmp al,0ffh
    je .end
    or al,al
    jz .null
    xor dx,dx
    mov dl,[exca_cis+bx+1]
    mov si,bx
    add si,2
    mov bp,si
    add bp,dx
    jc .bad
    cmp bp,512
    ja .bad
    add si,exca_cis
    cmp al,15h
    je .version
    cmp al,1ah
    je .config
    cmp al,1bh
    je .io
    jmp .advance
.version:
    cmp dx,24
    jb .bad
    add si,2
    push cs
    pop es
    mov di,exca_vendor
    mov cx,22
    repe cmpsb
    jne .bad
    or byte [exca_cis_flags],1
    jmp .advance
.config:
    cmp dx,5
    jb .bad
    cmp byte [si],1            ; 2-byte base and 1-byte mask profile
    jne .bad
    cmp word [si+2],07f0h
    jne .bad
    test byte [si+4],1
    jz .bad
    or byte [exca_cis_flags],2
    jmp .advance
.io:
    cmp dx,7
    jb .advance
    mov al,[si]
    test al,80h               ; strict explicit fixed-address table entries
    jnz .advance
    and al,3fh
    cmp byte [si+1],8
    jne .advance
    cmp byte [si+2],0aah
    jne .advance
    cmp byte [si+3],60h
    jne .advance
    mov cx,[si+4]
    cmp cx,[hw_port]
    jne .advance
    cmp byte [si+6],7
    jne .advance
    mov [exca_option],al
    or byte [exca_cis_flags],4
.advance:
    mov bx,bp
    jmp .tuple
.null:
    inc bx
    jmp .tuple
.end:
    cmp byte [exca_cis_flags],7
    jne .bad
    clc
    ret
.bad:
    stc
    ret

hw_release:
    call cache_invalidate
    ; Never free or unconfigure while another TSR may still chain to us.
    call motor_timer_remove
    jc .retained
    cmp byte [exca_owned],0
    je .done
    call hw_motor_off_now
    ; Put the validated card in unconfigured state before restoring maps.
    cmp byte [exca_card_enabled],0
    je .restore_controller
    call exca_map_attribute
    mov es,[exca_config+4]
    mov byte [es:07f0h],0
    call hw_io_delay
.restore_controller:
    mov ax,0006h
    call exca_put
    mov bx,8
.restore_io:
    mov al,bl
    mov ah,[exca_saved+bx]
    call exca_put
    inc bx
    cmp bx,16h
    jb .restore_io
    mov al,7
    mov ah,[exca_saved+7]
    call exca_put
    mov al,3
    mov ah,[exca_saved+3]
    call exca_put
    mov al,5
    mov ah,[exca_saved+5]
    call exca_put
    mov al,2
    mov ah,[exca_saved+2]
    call exca_put
    mov al,6
    mov ah,[exca_saved+6]
    call exca_put
    mov byte [exca_owned],0
    mov byte [exca_card_enabled],0
    mov byte [card_configured],0
    mov byte [hw_present],0
.done:
    clc
    ret
.retained:
    stc
    ret

hw_set_geometry:
    call cache_invalidate
    mov byte [max_read_batch],1
    cmp word [heads],2
    jne .bad
    cmp word [sectors_per_track],18
    je .hd
    cmp word [sectors_per_track],9
    jne .bad
    cmp word [total_sectors],1440
    jne .bad
    mov byte [fdc_rate],2
    clc
    ret
.hd:
    cmp word [total_sectors],2880
    jne .bad
    mov byte [fdc_rate],0
    clc
    ret
.bad:
    mov al,7
    stc
    ret

exca_controller_profile db 0   ; 0 generic Intel/Ricoh, 1 CL-PD6729
exca_pci_index dw 0
exca_pci_device dw 0
exca_ident db 0
exca_owned db 0
exca_card_enabled db 0
exca_old_windows db 0
exca_host_page dw 0
exca_card_offset dw 0
exca_option db 0
exca_cis_flags db 0
exca_vendor db 'Y-E DATA',0,'External FDD',0
exca_saved times 64 db 0
exca_cis times 512 db 0
