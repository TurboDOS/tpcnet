; TFN.COM: call TurboDOS functions with INT 21h AX = FF00h or FF01h and show
; the registers they return. run/dostest.py compares TPCRDR with TurboDOS/PC.
; nasm -f bin -o tfn.com tfn.asm
        cpu     8086
        org     100h
        mov     [list+5],cs
        mov     si,list
next:   lodsw                   ; AL = 0 C-function, 1 T-function; AH = number
        cmp     al,0FFh
        je      done
        push    ax
        mov     cl,ah
        mov     ah,0FFh
        mov     [fax],ax
        lodsb
        mov     ch,al
        lodsw
        mov     bx,ax
        lodsw
        mov     dx,ax
        push    si
        mov     ax,[fax]
        int     21h
        push    cs
        pop     ds
        push    cs
        pop     es
        cld
        mov     [r_ax],ax
        mov     [r_bx],bx
        mov     [r_cx],cx
        mov     [r_dx],dx
        pop     si
        pop     ax
        push    si
        mov     dl,'C'
        or      al,al
        jz      .c
        mov     dl,'T'
.c:     push    ax
        mov     ah,2
        int     21h
        pop     ax
        mov     bh,ah
        mov     cx,2
        call    hex
        mov     bx,[r_ax]
        call    word4
        mov     bx,[r_bx]
        call    word4
        mov     bx,[r_cx]
        call    word4
        mov     bx,[r_dx]
        call    word4
        mov     si,rec          ; and the start of the record
        mov     cx,12
.r:     push    cx
        lodsb
        mov     bh,al
        mov     cx,2
        call    hex
        pop     cx
        loop    .r
        mov     dx,crlf
        mov     ah,9
        int     21h
        pop     si
        jmp     next
done:   mov     ax,4C00h
        int     21h

word4:  mov     dl,' '
        mov     ah,2
        int     21h
        mov     cx,4
; the CX high digits of BX
hex:    push    cx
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
        loop    hex
        ret

%macro  fn 5                    ; C or T, number, CH, BX, DX
        db      %1,%2,%3
        dw      %4,%5
%endmacro
C       equ     0
T       equ     1
list:   fn      C,51,0,0,0      ; the segment is filled in below
        fn      C,26,0,0,rec
        fn      C,25,0,0,0
        fn      C,32,0,0,0FFh
        fn      T,27,0FFh,0,0FFFFh
        fn      C,15,0,0,fcb1
        fn      C,20,0,0,fcb1
        fn      C,20,0,0,fcb1
        fn      C,33,0,0,fcb1
        fn      C,35,0,0,fcb1
        fn      C,16,0,0,fcb1
        fn      C,15,0,0,fcb2   ; no such file
        fn      C,17,0,0,fcb3
        fn      C,18,0,0,0
        fn      C,18,0,0,0
        fn      C,22,0,0,fcb4
        fn      C,21,0,0,fcb4
        fn      C,16,0,0,fcb4
        fn      C,30,0,0,fcb4
        fn      C,23,0,0,fcb5
        fn      C,19,0,0,fcb6
        fn      C,19,0,0,fcb6
        fn      C,15,0,0,fcb7   ; a drive of the PC
        fn      T,19,0,0,5
        fn      T,20,0,0,5
        fn      T,21,0,0,0FF05h
        fn      T,24,0,0,0
        fn      T,29,0,0,0FFFFh
        fn      T,19,0,0,0      ; a drive of the PC
        fn      C,99,0,0,0
        fn      T,99,0,0,0
        fn      T,27,5,0,0201h  ; spooled on F:, queue B
        fn      T,27,0FFh,0,0FFFFh
        fn      T,27,0FFh,0,1100h       ; 11h is too large
        fn      T,27,0FFh,0,0FFFFh
        fn      T,27,0,0,0FFFFh ; A: is no spool drive
        fn      T,27,0FFh,0,0FFFFh
        fn      T,27,0FFh,0,0FF02h      ; local
        fn      T,27,0FFh,0,0FFFFh
        fn      C,14,0,0,6
        fn      C,25,0,0,0
        fn      C,15,0,0,fcb8   ; on the current drive G:
        fn      C,16,0,0,fcb8
        db      0FFh

%macro  fcb 2
        db      %1,%2
        times 24 db 0
%endmacro
fcb1:   fcb   6,'ONE     TXT'
fcb2:   fcb   6,'NONE    TXT'
fcb3:   fcb   6,'????????TXT'
fcb4:   fcb   6,'NEW     TXT'
fcb5:   db      6,'NEW     TXT',0,0,0,0,6,'RENAMED TXT'
        times 8 db 0
fcb6:   fcb   6,'RENAMED TXT'
fcb7:   fcb   1,'ONE     TXT'
fcb8:   fcb   0,'TWO     TXT'
crlf    db      13,10,'$'
fax     dw      0
r_ax     dw      0
r_bx     dw      0
r_cx     dw      0
r_dx     dw      0
rec     times 128 db 0
