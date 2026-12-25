; LOCKS.COM: keep F:\LOCK.DAT open, lock and unlock regions of it by key.
; a-f lock region 1-6, A-F unlock it, q ends. Each key prints itself and
; "ok" or the DOS error code. run/dostest.py uses it.
; nasm -f bin -o locks.com locks.asm
        cpu     8086
        org     100h
        mov     ax,3D42h        ; read and write, deny none
        mov     dx,fname
        int     21h
        mov     [hnd],ax
        mov     dl,'='
        call    show
key:    mov     ah,8
        int     21h
        cmp     al,'q'
        je      quit
        mov     [k],al
        mov     bl,al
        and     bl,0DFh
        sub     bl,'A'
        cmp     bl,6
        jae     key
        xor     bh,bh
        mov     cl,3
        shl     bx,cl
        mov     dx,[tab+bx]
        mov     cx,[tab+bx+2]
        mov     di,[tab+bx+4]
        mov     si,[tab+bx+6]
        mov     ah,5Ch
        mov     al,[k]
        and     al,20h
        xor     al,20h
        rol     al,1
        rol     al,1
        rol     al,1            ; 0 = lock, 1 = unlock
        mov     bx,[hnd]
        int     21h
        mov     dl,[k]
        call    show
        jmp     key
quit:   mov     ax,4C00h
        int     21h

; "<DL> ok" or "<DL> <AX>" when CF is set
show:   pushf
        push    ax
        mov     ah,2
        int     21h
        mov     dl,' '
        int     21h
        pop     ax
        popf
        jc      .err
        mov     dx,ok
        mov     ah,9
        int     21h
        ret
.err:   mov     bx,ax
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
        mov     dx,crlf
        mov     ah,9
        int     21h
        ret

tab     dd      0,100           ; a: in record 0
        dd      50,10           ; b: in record 0, inside a
        dd      128,128         ; c: record 1
        dd      100,100         ; d: records 0 and 1
        dd      40000000h,1     ; e: far past the end of the file
        dd      300,1           ; f: record 2
fname   db      'F:\LOCK.DAT',0
ok      db      'ok'
crlf    db      13,10,'$'
hnd     dw      0
k       db      0
