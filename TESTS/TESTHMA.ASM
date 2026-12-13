; Arithmetic-only HMA tests. HMA pointers are values, never dereferenced.
; NASM -I../src/ -f bin TESTHMA.ASM -o TESTHMA.COM
bits 16
cpu 386
org 100h
    jmp start
%include "../SRC/HMABUF.INC"
io_load_parameters:
    les bx,[io_param_ptr]
    ret
rw_remaining: dw 0
rw_offset: dw 0
rw_segment: dw 0
io_remaining: dw 0
io_cursor_offset: dw 0
io_cursor_segment: dw 0
io_param_ptr: dd 0
io_function: db 60h
packet: times 32 db 0
test_number: db 1
vector_pointer: dw vectors
vectors_left: db 18
expected_offset: dw 0
expected_segment: dw 0
expected_cf: db 0
returned_flags: dw 0
; original offset/segment, byte span, canonical offset/segment, CF.
vectors:
    dw 0,0
    dd 512
    dw 0,0
    db 0
    dw 0fff0h,1234h
    dd 512
    dw 0,2233h
    db 0
    dw 0,0ffffh
    dd 512
    dw 0,0ffffh
    db 0
    dw 15,0ffffh
    dd 512
    dw 15,0ffffh
    db 0
    dw 10h,0ffffh
    dd 512
    dw 10h,0ffffh
    db 0
    dw 200h,0fff0h
    dd 512
    dw 110h,0ffffh
    db 0
    dw 0fe00h,0ffffh
    dd 512
    dw 0fe00h,0ffffh
    db 0
    dw 0fe01h,0ffffh
    dd 512
    dw 0,0
    db 1
    dw 0fc00h,0ffffh
    dd 1024
    dw 0fc00h,0ffffh
    db 0
    dw 0fc01h,0ffffh
    dd 1024
    dw 0,0
    db 1
    dw 0ffffh,0ffffh
    dd 1
    dw 0ffffh,0ffffh
    db 0
    dw 0ffffh,0ffffh
    dd 2
    dw 0,0
    db 1
    dw 10h,0ffffh
    dd 0
    dw 0,0
    db 1
    dw 0ffe0h,0ffffh
    dd 32
    dw 0ffe0h,0ffffh
    db 0
    dw 0ffe1h,0ffffh
    dd 32
    dw 0,0
    db 1
    dw 0ff90h,0ffffh
    dd 112
    dw 0ff90h,0ffffh
    db 0
    dw 0ff91h,0ffffh
    dd 112
    dw 0,0
    db 1
    dw 10h,0ffefh
    dd 512
    dw 0,0fff0h
    db 0

start:
    push cs
    pop ds
    push cs
    pop es
    cld
.vector:
    mov si,[vector_pointer]
    mov ax,[si+8]
    mov [expected_offset],ax
    mov ax,[si+10]
    mov [expected_segment],ax
    mov al,[si+12]
    mov [expected_cf],al
    mov ax,[si]
    mov dx,[si+2]
    mov ecx,[si+4]
    call hma_linear_address
    call hma_check_span
    jc .captured
    call hma_encode_pointer
    clc
.captured:
    pushf
    pop word [returned_flags]
    mov bx,[returned_flags]
    and bl,1
    cmp bl,[expected_cf]
    jne fail
    or bl,bl
    jnz .vector_passed
    cmp ax,[expected_offset]
    jne fail
    cmp dx,[expected_segment]
    jne fail
.vector_passed:
    add word [vector_pointer],13
    inc byte [test_number]
    dec byte [vectors_left]
    jnz .vector

    ; 19: real cursor wrapper crosses1MB; preserve complete386 registers.
    mov word [rw_remaining],2
    mov word [rw_offset],15
    mov word [rw_segment],0fff0h
    mov eax,12345678h
    mov ebx,23456789h
    mov ecx,3456789ah
    mov edx,456789abh
    mov esi,56789abch
    mov edi,6789abcdh
    mov ebp,789abcdeh
    call hma_block_advance
    cmp eax,12345678h
    jne fail
    cmp ebx,23456789h
    jne fail
    cmp ecx,3456789ah
    jne fail
    cmp edx,456789abh
    jne fail
    cmp esi,56789abch
    jne fail
    cmp edi,6789abcdh
    jne fail
    cmp ebp,789abcdeh
    jne fail
    cmp word [rw_segment],0ffffh
    jne fail
    cmp word [rw_offset],11fh
    jne fail

    inc byte [test_number]       ; 20: last unused cursor is not advanced
    mov word [rw_remaining],1
    mov word [rw_offset],0fe00h
    mov word [rw_segment],0ffffh
    call hma_block_advance
    cmp word [rw_offset],0fe00h
    jne fail
    cmp word [rw_segment],0ffffh
    jne fail

    inc byte [test_number]       ; 21: track second sector ends exactlyFFFF
    mov word [io_remaining],2
    mov word [io_cursor_offset],0fc00h
    mov word [io_cursor_segment],0ffffh
    call hma_track_advance
    cmp word [io_cursor_offset],0fe00h
    jne fail
    cmp word [io_cursor_segment],0ffffh
    jne fail

    inc byte [test_number]       ; 22: track final cursor remains valid
    mov word [io_remaining],1
    call hma_track_advance
    cmp word [io_cursor_offset],0fe00h
    jne fail

    inc byte [test_number]       ; 23: block input pointer is private data
    push cs
    pop es
    mov bx,packet
    mov word [packet+0eh],10h
    mov word [packet+10h],0ffffh
    mov word [rw_remaining],1
    call hma_block_normalize
    jc fail
    cmp word [rw_offset],10h
    jne fail
    cmp word [rw_segment],0ffffh
    jne fail

    inc byte [test_number]       ; 24: reject whole2-sector span by one byte
    mov word [packet+0eh],0fc01h
    mov word [rw_remaining],2
    call hma_block_normalize
    jnc fail
    cmp al,5
    jne fail
    cmp word [rw_offset],10h    ; no partial publication on failure
    jne fail

    inc byte [test_number]       ; 25: valid track pointer, no data access
    mov word [packet+9],0fc00h
    mov word [packet+11],0ffffh
    mov word [io_remaining],2
    call hma_track_normalize
    jc fail
    cmp word [io_cursor_offset],0fc00h
    jne fail
    cmp word [io_cursor_segment],0ffffh
    jne fail

    inc byte [test_number]       ; 26: invalid track span before any access
    mov word [packet+9],0fc01h
    call hma_track_normalize
    jnc fail
    cmp al,5
    jne fail

    inc byte [test_number]       ; 27: GET parameters only returns ES:BX
    mov word [packet+13h],0ffe0h
    mov word [packet+15h],0ffffh
    mov byte [io_function],60h
    call hma_parameter_normalize
    jc fail
    mov ax,es
    cmp ax,0ffffh
    jne fail
    cmp bx,0ffe0h
    jne fail

    inc byte [test_number]       ; 28: invalid GET span, no HMA dereference
    push cs
    pop es
    mov bx,packet
    mov word [packet+13h],0ffe1h
    call hma_parameter_normalize
    jnc fail
    cmp al,5
    jne fail

    inc byte [test_number]       ; 29: invalid SET header, no count read
    mov word [packet+13h],0ffd9h
    mov byte [io_function],40h
    call hma_parameter_normalize
    jnc fail
    cmp al,5
    jne fail
    mov dx,passed
    mov ah,9
    int 21h
    mov ax,4c00h
    int 21h
fail:
    push cs
    pop ds
    mov dx,failed
    mov ah,9
    int 21h
    mov al,[test_number]
    shr al,4
    call digit
    mov al,[test_number]
    and al,15
    call digit
    mov dx,newline
    mov ah,9
    int 21h
    mov ax,4c01h
    int 21h
digit:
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
passed: db 'TESTHMA: PASS (29 arithmetic/private-memory tests; no HMA access)',13,10,'$'
failed: db 'TESTHMA: FAIL at test0x','$'
newline: db 13,10,'$'

hw_read_chunk_count: dw 1
