; Idle motor policy for the direct Y-E DATA point enabler.
; INT1C does no DOS, ExCA, FIFO, allocation or delay work. It only stops
; this card's motor after54 idle ticks, with no DOS request in progress.
; Prior INT1C receives unchanged registers/FLAGS through a far chain.
;
; MOTOR_TEST redirects vector access to mock_timer_vector in test CS.
; Test sources also replace OUT; production accesses real IVT0000:0070.
%macro motor_vector_access 0
%ifdef MOTOR_TEST
    push cs
    pop es
    mov di,mock_timer_vector
%else
    xor ax,ax
    mov es,ax
    mov di,70h
%endif
%endmacro

motor_timer_install:
    pushf
    cli
    push ax
    push di
    push es
    motor_vector_access
    cmp byte [timer_installed],0
    je .new
    ; A repeated call must neither hook twice nor overwrite the old chain.
    mov ax,cs
    cmp [es:di+2],ax
    jne .blocked
    cmp word [es:di],motor_timer
    jne .blocked
    jmp .good
.new:
    mov ax,[es:di]
    mov [timer_old_vector],ax
    or ax,[es:di+2]
    jz .blocked                ; never install a chain with a null target
    mov ax,[es:di+2]
    mov [timer_old_vector+2],ax
    mov word [timer_idle],0
    mov byte [timer_remove_blocked],0
    mov byte [timer_installed],1
    mov word [es:di],motor_timer
    mov [es:di+2],cs
.good:
    pop es
    pop di
    pop ax
    popf
    clc
    ret
.blocked:
    pop es
    pop di
    pop ax
    popf
    stc
    ret

motor_timer_remove:
    pushf
    cli
    push ax
    push di
    push es
    cmp byte [timer_installed],0
    je .good
    motor_vector_access
    mov ax,cs
    cmp [es:di+2],ax
    jne .blocked
    cmp word [es:di],motor_timer
    jne .blocked
    mov ax,[timer_old_vector]
    mov [es:di],ax
    mov ax,[timer_old_vector+2]
    mov [es:di+2],ax
    mov byte [timer_installed],0
    mov byte [timer_remove_blocked],0
    mov word [timer_idle],0
.good:
    pop es
    pop di
    pop ax
    popf
    clc
    ret
.blocked:
    ; A later handler may chain to us. Keep this driver and its maps alive.
    mov byte [timer_remove_blocked],1
    pop es
    pop di
    pop ax
    popf
    stc
    ret

; Called at every successful request completion with request_active still1.
; Policy0 is the prior immediate-off behavior for controlled comparisons.
; Only policy1 uses deferred shutdown; unknown values choose the baseline.
hw_shutdown_motor:
    cmp byte [motor_policy],1
    jne .immediate
    cmp byte [card_configured],0
    je .cancel
    cmp byte [motor_running],0
    je .cancel
    ; Status/media-check/open/close/cache-hit requests do not prolong spin.
    ; Only motor_on (called by real seek/transfer work) renews the lease.
    cmp byte [motor_activity],0
    jne .renew
    cmp word [timer_idle],0
    jne .done
.renew:
    mov word [timer_idle],54
.done:
    ret
.cancel:
    mov word [timer_idle],0
    ret
.immediate:
    mov word [timer_idle],0
    jmp hw_motor_off_now

; Immediate shutdown is reserved for release or the baseline policy.
hw_motor_off_now:
    mov word [timer_idle],0
    cmp byte [card_configured],0
    je .done
    cmp byte [motor_running],0
    je .write
    inc dword [stats_motor_stops]
.write:
    mov dx,[hw_port]
    add dx,2
    mov al,0ch
    out dx,al
    mov byte [motor_running],0
.done:
    ret

motor_timer:
    pushf
    cli
    push ax
    push dx
    cmp byte [cs:motor_request_active],0
    jne .chain
    cmp byte [cs:motor_running],0
    je .chain
    cmp word [cs:timer_idle],0
    je .chain
    dec word [cs:timer_idle]
    jnz .chain
    cmp byte [cs:card_configured],0
    je .chain
    mov dx,[cs:hw_port]
    add dx,2
    mov al,0ch
    out dx,al
    mov byte [cs:motor_running],0
    inc dword [cs:stats_motor_stops]
.chain:
    pop dx
    pop ax
    popf
    jmp far [cs:timer_old_vector]

align 2
timer_old_vector: dd 0
timer_installed: db 0
timer_remove_blocked: db 0
timer_idle: dw 0
%unmacro motor_vector_access 0
