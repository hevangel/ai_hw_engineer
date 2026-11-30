; SHUTDOWN.COM: write "Shutdown" to the Bochs shutdown port 8900h. The
; trace plugin closes the trace when it sees the sequence.
        org 100h
        mov si, msg
        mov dx, 8900h
        mov cx, 8
        cld
.l:     lodsb
        out dx, al
        loop .l
        hlt
        jmp $
msg:    db "Shutdown"
