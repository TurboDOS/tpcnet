; TPCNAME - answer INT 21h AH=60h (canonical "truename") for TurboDOS/PC
; remote drives on MS-DOS 3.x.
;
; MS-DOS 3.31 COMMAND.COM COPY compares the truenames of source and target.
; DOS itself fails AH=60h for drive letters past LASTDRIVE, which is where
; TurboDOS/PC puts its remote drives, and COPY then reports "File cannot be
; copied onto itself". TPCNAME builds the name itself for those drives:
; "X:\" + current directory (AH=47h, which TurboDOS/PC answers) + the path,
; upper case, with "." and ".." resolved. Other drives go to DOS as before.
;
; Load after TURBOPC2. Assemble: nasm -f bin -o TPCNAME.COM tpcname.asm

        cpu     8086
        bits    16
        org     100h

start:  jmp     install

old21   dd      0
lastdr  db      0               ; drives below this are DOS's own

int21:  cmp     ah,60h
        je      .tn
        jmp     far [cs:old21]
.tn:    push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        ; which drive?
        mov     al,[si]
        cmp     byte [si+1],':'
        jne     .cur
        and     al,0DFh
        sub     al,'A'
        add     si,2
        jmp     short .drv
.cur:   mov     ah,19h
        int     21h
.drv:   mov     [cs:drvsave],al
        cmp     al,[cs:lastdr]
        jb      .dos
        cmp     al,26
        jae     .dos
        mov     bp,si           ; BP = rest of the path (DS)
        ; output: "X:\"
        mov     bl,al
        add     al,'A'
        cld
        stosb
        mov     al,':'
        stosb
        mov     al,'\'
        stosb
        mov     bx,di           ; BX = start of the components (ES)
        mov     byte [es:di],0
        mov     al,[ds:bp]
        cmp     al,'\'
        je      .path
        cmp     al,'/'
        je      .path
        ; relative: the current directory first (AH=47h writes DS:SI)
        push    ds
        push    es
        pop     ds
        mov     si,bx
        mov     dl,[cs:drvsave]
        inc     dl
        mov     ah,47h
        int     21h
        pop     ds
        jc      .fail
        ; DI = end of the current directory
        mov     di,bx
        mov     cx,0FFFFh
        xor     al,al
        repne   scasb
        dec     di
.path:  mov     si,bp
        ; SI = path (DS), DI = end of output (ES), BX = component start
.comp:  lodsb
        cmp     al,'\'
        je      .comp
        cmp     al,'/'
        je      .comp
        or      al,al
        jz      .done
        dec     si
        ; DX = where this component starts in the output
        cmp     di,bx
        je      .first
        mov     al,'\'
        stosb
.first: mov     dx,di
.ch:    lodsb
        or      al,al
        jz      .end
        cmp     al,'\'
        je      .end
        cmp     al,'/'
        je      .end
        cmp     al,'a'
        jb      .st
        cmp     al,'z'
        ja      .st
        sub     al,20h
.st:    stosb
        jmp     .ch
.end:   dec     si
        mov     byte [es:di],0
        ; "." and ".."
        mov     cx,di
        sub     cx,dx
        push    di
        mov     di,dx
        cmp     cx,1
        jne     .dd
        cmp     byte [es:di],'.'
        jne     .keep
        jmp     short .drop
.dd:    cmp     cx,2
        jne     .keep
        cmp     word [es:di],'..'
        jne     .keep
        ; ".." : drop it and the component before it
        pop     di
        mov     di,dx
        call    .back           ; drop the separator before ".."
        call    .up
        jmp     .comp
.drop:  pop     di
        mov     di,dx
        call    .back
        jmp     .comp
.keep:  pop     di
        jmp     .comp
.done:  mov     byte [es:di],0
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        xor     ax,ax
        push    bp
        mov     bp,sp
        and     byte [bp+6],0FEh        ; clear CF in the caller's flags
        pop     bp
        iret
.fail:  pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        mov     ax,3
        push    bp
        mov     bp,sp
        or      byte [bp+6],1
        pop     bp
        iret
.dos:   pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        jmp     far [cs:old21]

; step DI back over one "\" (not before BX)
.back:  cmp     di,bx
        je      .r
        dec     di
        mov     byte [es:di],0
.r:     ret
; remove the last component (back to the previous "\" or BX)
.up:    cmp     di,bx
        je      .r
        dec     di
        cmp     byte [es:di],'\'
        jne     .up1
        mov     byte [es:di],0
        ret
.up1:   mov     byte [es:di],0
        jmp     .up

drvsave db      0

resend:

install:
        ; LASTDRIVE from the List of Lists (DOS 3.1-3.3: offset 21h)
        mov     ah,52h
        int     21h
        mov     al,[es:bx+21h]
        mov     [lastdr],al
        mov     ax,3521h
        int     21h
        mov     [old21],bx
        mov     [old21+2],es
        mov     dx,int21
        mov     ax,2521h
        int     21h
        mov     dx,msg
        mov     ah,9
        int     21h
        mov     dl,[lastdr]
        add     dl,'A'
        mov     ah,2
        int     21h
        mov     dx,msg2
        mov     ah,9
        int     21h
        mov     es,[2Ch]
        mov     ah,49h
        int     21h
        mov     dx,(resend-start+100h+15)/16
        mov     ax,3100h
        int     21h

msg     db      'TPCNAME 1.0: truenames for drives $'
msg2    db      ' and up',13,10,'$'
