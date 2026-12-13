; RAM-only tests of the actual FAT12 nibble parser; no drive requests.
; nasm -f bin testfat.asm -o TESTFAT.COM
bits 16
cpu 386
org 100h
    jmp start
%include "FAT12.INC"
%macro CASE 2
    inc word [case_number]
    mov ax,%1
    mov si,fat_fixture
    call fat12_entry
    cmp ax,%2
    jne failed
%endmacro
start:
    push cs
    pop ds
    push cs
    pop es
    cld
    mov byte [fat_fixture],0f0h
    mov word [fat_fixture+1],0ffffh
    mov byte [fat_fixture+3],0f7h
    mov byte [fat_fixture+4],07fh
    mov byte [fat_fixture+5],0ffh
    mov byte [fat_fixture+6],023h
    mov byte [fat_fixture+7],061h
    mov byte [fat_fixture+8],045h
    mov byte [fat_fixture+4269],034h
    mov byte [fat_fixture+4270],070h
    mov byte [fat_fixture+4271],0ffh
    mov byte [fat_fixture+4272],0f7h
    mov byte [fat_fixture+4273],0afh
    CASE 0,0ff0h
    CASE 1,0fffh
    CASE 2,0ff7h
    CASE 3,0ff7h
    CASE 4,0123h
    CASE 5,0456h
    CASE 2846,0034h
    CASE 2847,0ff7h
    CASE 2848,0ff7h
    mov dx,passed
    mov ah,9
    int 21h
    mov ax,4c00h
    int 21h
failed:
    mov dx,failure
    mov ah,9
    int 21h
    mov ax,4c01h
    int 21h
case_number: dw 0
passed: db 'TESTFAT: 9 RAM-only FAT12 parser checks passed.',13,10,'$'
failure: db 'TESTFAT: FAIL.',13,10,'$'
fat_fixture: times 9*512 db 0
