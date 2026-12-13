; AX=FAT12 cluster, DS:SI=complete first FAT. Return AX=12-bit entry.
; Caller restricts clusters2..2848 and supplies all9*512 FAT bytes.
; BX/DX/SI are preserved; no interrupt, disk or port access.
fat12_entry:
    push bx
    push dx
    mov bx,ax
    mov dx,ax
    shr bx,1
    add bx,ax
    mov ax,[si+bx]
    test dl,1
    jz .even
    shr ax,4
.even:
    and ax,0fffh
    pop dx
    pop bx
    ret
