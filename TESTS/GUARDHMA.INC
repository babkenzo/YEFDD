; Appended HMA-safe far-buffer trampolines. No existing resident label moves.
; EAX linear addresses are bounded by the final representable byte10FFEFh.
; Ordinary pointers use offset0..15; high pointers use FFFF:offset.
; All external spans are checked before their first memory/disk transfer.

hma_linear_address:
    movzx eax,ax
    movzx edx,dx
    shl edx,4
    add eax,edx
    ret
hma_check_span:
    test ecx,ecx
    jz .bad
    mov edx,eax
    add edx,ecx
    jc .bad
    dec edx
    cmp edx,0010ffefh
    ja .bad
    clc
    ret
.bad:
    stc
    ret
hma_encode_pointer:
    cmp eax,000ffff0h
    jbe .ordinary
    sub eax,000ffff0h
    mov dx,0ffffh
    ret
.ordinary:
    mov edx,eax
    shr edx,4
    and ax,15
    ret

