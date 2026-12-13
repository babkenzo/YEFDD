; MULTIRD.COM - read-only Y-E DATA buffered transfer capability diagnostic.
; Requires the experimental RDM1 resident driver from this directory.
; It performs no writes, formatting, card configuration or vector changes.
; Trusted baseline:18 ordinary one-sector requests at LBA36..53.
; Experimental batches2/4/8/18 are compared against that baseline.
bits 16
cpu 386
org 100h
    jmp start

driver_strategy: dd 0
driver_interrupt: dd 0
packet: times 30 db 0
sectors_per_track: dw 0
single_index: dw 0
case_index: dw 0
batch_count: dw 0
start_tick: dw 0
elapsed_tick: dw 0
returned_status: dw 0
returned_count: dw 0
counts: db 2,4,8,18

start:
    push cs
    pop ds
    push cs
    pop es
    cld
    mov dx,banner
    call puts
    call find_driver
    jc no_driver
    ; BUILD BPB through the same resident request entry, never another owner.
    mov al,2
    xor cx,cx
    xor dx,dx
    xor di,di
    call prepare_packet
    call invoke
    cmp ax,0100h
    jne baseline_error
    les bx,[packet+12h]
    mov ax,[es:bx+13]
    mov [sectors_per_track],ax
    cmp ax,18
    je .geometry_ok
    cmp ax,9
    jne geometry_error
.geometry_ok:
    push cs
    pop es
    mov di,trusted_guard_before
    mov cx,(trusted_guard_after+16-trusted_guard_before)/2
    mov ax,0a5a5h
    rep stosw
    call clock
    mov [start_tick],ax
    mov word [single_index],0
.single:
    mov dx,[single_index]
    mov di,dx
    shl di,9
    add di,trusted_buffer
    add dx,36
    mov al,4
    mov cx,1
    call prepare_packet
    call invoke
    cmp ax,0100h
    jne baseline_error
    cmp word [packet+12h],1
    jne baseline_error
    inc word [single_index]
    cmp word [single_index],18
    jb .single
    call clock
    sub ax,[start_tick]
    mov [elapsed_tick],ax
    call trusted_guards
    jc guard_error
    call trusted_unique
    jc duplicate_baseline
    mov dx,trusted_ok
    call puts
    mov ax,[elapsed_tick]
    call hex_word
    call newline
    mov word [case_index],0
.batch:
    mov bx,[case_index]
    xor cx,cx
    mov cl,[counts+bx]
    mov [batch_count],cx
    cmp cx,[sectors_per_track]
    ja .skip
    push cs
    pop es
    mov di,batch_guard_before
    mov cx,(batch_guard_after+16-batch_guard_before)/2
    mov ax,0a5a5h
    rep stosw
    mov dx,batch_message
    call puts
    mov ax,[batch_count]
    call hex_word
    call clock
    mov [start_tick],ax
    mov al,1ah
    mov cx,[batch_count]
    mov dx,36
    mov di,batch_buffer
    call prepare_packet
    call invoke
    mov [returned_status],ax
    mov ax,[packet+12h]
    mov [returned_count],ax
    call clock
    sub ax,[start_tick]
    mov [elapsed_tick],ax
    call print_result
    cmp word [returned_status],0100h
    jne batch_error
    mov ax,[returned_count]
    cmp ax,[batch_count]
    jne batch_error
    call batch_guards
    jc guard_error
    push cs
    pop es
    mov si,trusted_buffer
    mov di,batch_buffer
    mov cx,[batch_count]
    shl cx,8
    repe cmpsw
    jne compare_error
    mov dx,pass_message
    call puts
    jmp .next
.skip:
    mov dx,skip_message
    call puts
.next:
    inc word [case_index]
    cmp word [case_index],4
    jb .batch
    mov dx,success_message
    call puts
    mov ax,4c00h
    int 21h

batch_error:
    mov dx,batch_error_message
    call puts
    ; Stop testing larger counts. A single ordinary request checks that
    ; the driver's bounded reset/retry path left normal reading usable.
    mov al,4
    mov cx,1
    mov dx,36
    mov di,batch_buffer
    call prepare_packet
    call invoke
    cmp ax,0100h
    jne recovery_error
    cmp word [packet+12h],1
    jne recovery_error
    push cs
    pop es
    mov si,trusted_buffer
    mov di,batch_buffer
    mov cx,256
    repe cmpsw
    jne recovery_error
    mov dx,recovery_ok_message
    call puts
    jmp failure
recovery_error:
    mov dx,recovery_error_message
    call puts
    mov ax,[packet+3]
    call hex_word
    call newline
    jmp failure
baseline_error:
    mov dx,baseline_error_message
    call puts
    mov ax,[packet+3]
    call hex_word
    call newline
    jmp failure
duplicate_baseline:
    mov dx,duplicate_message
    call puts
    mov ax,4c02h
    int 21h
no_driver:
    mov dx,no_driver_message
    call puts
    jmp failure
geometry_error:
    mov dx,geometry_error_message
    call puts
    jmp failure
guard_error:
    mov dx,guard_error_message
    call puts
    jmp failure
compare_error:
    mov dx,compare_error_message
    call puts
failure:
    mov ax,4c01h
    int 21h

; Locate a genuine experimental device header through DOS's NUL chain.
; This reads DOS tables without changing them. Enumeration is bounded.
find_driver:
    mov ah,52h
    int 21h
    add bx,22h
    jc .bad
    mov bp,128
.next:
    cmp bx,0ffc9h
    ja .bad
    test word [es:bx+4],8000h
    jnz .advance
    cmp dword [es:bx+0bh],'YEFD'
    jne .advance
    cmp dword [es:bx+1eh],'SPD4'
    jne .advance
    cmp word [es:bx+22h],3
    je .abi_ok
    cmp word [es:bx+22h],4
    jne .advance
.abi_ok:
    cmp dword [es:bx+30h],'RDM1'
    jne .advance
    cmp word [es:bx+34h],1ah
    jne .advance
    mov ax,[es:bx+6]
    mov [driver_strategy],ax
    mov [driver_strategy+2],es
    mov ax,[es:bx+8]
    mov [driver_interrupt],ax
    mov [driver_interrupt+2],es
    clc
    ret
.advance:
    mov ax,[es:bx]
    mov dx,[es:bx+2]
    cmp ax,0ffffh
    je .bad
    mov es,dx
    mov bx,ax
    dec bp
    jnz .next
.bad:
    stc
    ret

; AL command, CX count, DX LBA, CS:DI buffer. Preserve those inputs.
prepare_packet:
    push ax
    push cx
    push dx
    push di
    push cs
    pop es
    mov di,packet
    mov cx,30
    xor ax,ax
    rep stosb
    pop di
    pop dx
    pop cx
    pop ax
    mov byte [packet],30
    mov [packet+2],al
    mov [packet+0eh],di
    mov [packet+10h],cs
    mov [packet+12h],cx
    mov [packet+14h],dx
    ret
invoke:
    push cs
    pop es
    mov bx,packet
    call far [driver_strategy]
    call far [driver_interrupt]
    mov ax,[packet+3]
    ret

; Pairwise-different sectors make buffer wrap/aliasing detectable. Blank
; or repeated baseline data is inconclusive, rather than evidence of capacity.
trusted_unique:
    push cs
    pop es
    xor bx,bx
.outer:
    mov dx,bx
    inc dx
.inner:
    mov si,bx
    shl si,9
    add si,trusted_buffer
    mov di,dx
    shl di,9
    add di,trusted_buffer
    mov cx,256
    repe cmpsw
    je .duplicate
    inc dx
    cmp dx,18
    jb .inner
    inc bx
    cmp bx,17
    jb .outer
    clc
    ret
.duplicate:
    stc
    ret

trusted_guards:
    push cs
    pop es
    mov di,trusted_guard_before
    mov cx,8
    mov ax,0a5a5h
    repe scasw
    jne .bad
    mov di,trusted_guard_after
    mov cx,8
    repe scasw
    jne .bad
    clc
    ret
.bad:
    stc
    ret
batch_guards:
    push cs
    pop es
    mov di,batch_guard_before
    mov cx,8
    mov ax,0a5a5h
    repe scasw
    jne .bad
    ; All bytes beyond the requested count must remain untouched, including
    ; the unused portion of the full18-sector buffer and its trailing guard.
    mov di,[batch_count]
    shl di,9
    add di,batch_buffer
    mov cx,batch_guard_after+16
    sub cx,di
    shr cx,1
    repe scasw
    jne .bad
    clc
    ret
.bad:
    stc
    ret
clock:
    pushf
    cli
    push es
    mov ax,40h
    mov es,ax
    mov ax,[es:6ch]
    pop es
    popf
    ret
print_result:
    mov dx,status_message
    call puts
    mov ax,[returned_status]
    call hex_word
    mov dx,count_message
    call puts
    mov ax,[returned_count]
    call hex_word
    mov dx,ticks_message
    call puts
    mov ax,[elapsed_tick]
    call hex_word
    ret
puts:
    mov ah,9
    int 21h
    ret
newline:
    mov dx,newline_message
    jmp puts
hex_word:
    push ax
    push bx
    push cx
    push dx
    mov bx,ax
    mov cx,4
.next:
    rol bx,4
    mov dl,bl
    and dl,15
    add dl,'0'
    cmp dl,'9'
    jbe .emit
    add dl,7
.emit:
    mov ah,2
    int 21h
    loop .next
    pop dx
    pop cx
    pop bx
    pop ax
    ret

banner: db 'MULTIRD: read-only RDM1 capability check; numbers are hex.',13,10,'$'
trusted_ok: db 'LBA0024..0035:18 trusted single reads PASS; ticks=','$'
batch_message: db 'Batch count=','$'
status_message: db ' status=','$'
count_message: db ' returned=','$'
ticks_message: db ' ticks=','$'
pass_message: db ' DATA/GUARDS PASS',13,10,'$'
skip_message: db 'Batch18 skipped on9-sector media.',13,10,'$'
success_message: db 'MULTIRD: PASS; no media writes performed.',13,10,'$'
batch_error_message: db ' FAIL; larger counts will not be tried.',13,10,'$'
recovery_ok_message: db 'Ordinary single-sector fallback PASS.',13,10,'$'
recovery_error_message: db 'Ordinary single-sector fallback FAILED; status=','$'
baseline_error_message: db 'Trusted single-sector baseline FAILED; status=','$'
duplicate_message: db 'Trusted sectors repeat: capacity test INCONCLUSIVE; no batches tried.',13,10,'$'
no_driver_message: db 'Experimental RDM1 driver not found; nothing tested.',13,10,'$'
geometry_error_message: db 'Unsupported geometry; nothing tested.',13,10,'$'
guard_error_message: db 'BUFFER GUARD FAILED; testing stopped.',13,10,'$'
compare_error_message: db 'BATCH DATA MISMATCH; testing stopped.',13,10,'$'
newline_message: db 13,10,'$'
align 2
trusted_guard_before: times 16 db 0a5h
trusted_buffer: times 18*512 db 0
trusted_guard_after: times 16 db 0a5h
batch_guard_before: times 16 db 0a5h
batch_buffer: times 18*512 db 0
batch_guard_after: times 16 db 0a5h
probe_end:
%if (probe_end-$$+100h)>0f000h
    %error Probe_leaves_insufficient_COM_stack
%endif
