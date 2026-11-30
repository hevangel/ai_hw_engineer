; E9.COM: copy the command tail to the Bochs debug port E9h, then CR LF.
        org 100h
        mov si, 81h
        xor cx, cx
        mov cl, [80h]
        mov dx, 0E9h
.l:     jcxz .done
        lodsb
        out dx, al
        dec cx
        jmp .l
.done:  mov al, 13
        out dx, al
        mov al, 10
        out dx, al
        mov ax, 4C00h
        int 21h
