; LOADSEG.COM: show the segment DOS loads programs at, to see how much memory
; the resident programs take. nasm -f bin -o loadseg.com loadseg.asm
        cpu     8086
        org     100h
        mov     bx,cs
        mov     cx,4
.d:     push    cx
        mov     cl,4
        rol     bx,cl
        mov     al,bl
        and     al,0Fh
        add     al,90h
        daa
        adc     al,40h
        daa
        mov     dl,al
        mov     ah,2
        int     21h
        pop     cx
        loop    .d
        mov     ax,4C00h
        int     21h
