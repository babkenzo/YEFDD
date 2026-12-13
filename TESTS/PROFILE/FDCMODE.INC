; FDC SPECIFY timing selected independently of transfer batching.
; At500kbps,8F/10 gives8ms step,240ms unload,16ms head load,ND0.
; The360 failed repeated long seeks withDF/02 and passed with8F/10.
; Keep the physically established Cirrus timing unchanged.
; MOV-AL contract: only AL changes; all other registers/FLAGS preserved.
fdc_specify_step:
    pushf
    mov al,0dfh
    cmp byte [cs:exca_controller_profile],1
    je .done
    mov al,08fh
.done:
    popf
    ret
fdc_specify_load:
    pushf
    mov al,2
    cmp byte [cs:exca_controller_profile],1
    je .done
    mov al,10h
.done:
    popf
    ret
