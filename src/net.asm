; NET - change the drives and the printer of TPCRDR or CKTRDR, set the clock,
; and remove TPCRDR from memory. An ordinary program: nothing stays resident.
;
;   NET                          show the server, the drives and the printer
;   NET USE X: [node:]Y          X: = drive Y of the server
;   NET USE X: /D                X: is free again
;   NET USE LPT1: P              print on printer P
;   NET USE LPT1: QUEUE=Q        spool to a drive of the server, then queue Q
;   NET USE LPT1: /D             print on the PC's own printer
;   NET TIME                     set the PC's clock from the server
;   NET STOP                     remove TPCRDR from memory
;
; NET finds the resident program and its tables as netapi.inc describes, and
; changes them itself, with the CDS entries of DOS. The print mode and the
; clock go through the TurboDOS functions of TPCRDR (tdfn.inc).
;
; Exit code: 0 = done, 1 = not.
; Assemble: nasm -f bin -i src/ -o NET.COM net.asm

        cpu     8086
        bits    16
        org     100h

%include "netapi.inc"

; BX = the offset in the resident program that table entry %1 holds, ES = its
; segment.
%macro  res 1
        mov     es,[rseg]
        mov     bx,[api+%1]
%endmacro
%macro  say 1
        mov     dx,%1
        call    puts
%endmacro
%macro  fail 1
        mov     dx,%1
        jmp     die
%endmacro

start:  cld
        mov     dx,m_dos
        mov     ah,30h
        int     21h
        cmp     al,3
        jb      die
        ja      .v4
        cmp     ah,10
        jb      die
        jmp     short .ver
.v4:    mov     word [cdssz],88
.ver:   mov     ah,52h          ; list of lists: CDS, LASTDRIVE
        int     21h
        mov     ax,[es:bx+16h]
        mov     [cdsp],ax
        mov     ax,[es:bx+18h]
        mov     [cdsp+2],ax
        mov     al,[es:bx+21h]
        mov     [lastdrv],al

        mov     si,81h          ; the command line in capitals, 0 at its end
.up:    lodsb
        cmp     al,13
        je      .z
        call    upper
        mov     [si-1],al
        jmp     .up
.z:     mov     byte [si-1],0
        mov     si,81h

        call    blanks
        mov     di,w_help
        call    word_
        je      usage
        mov     di,w_qm
        call    word_
        je      usage
        call    find
        call    blanks
        jz      show
        mov     di,w_use
        call    word_
        je      use
        mov     di,w_time
        call    word_
        je      time
        mov     di,w_stop
        call    word_
        jne     bad
        jmp     stop

bad:    say     m_bad
        mov     al,1
        jmp     short us
usage:  xor     al,al
us:     push    ax
        say     m_use
        pop     ax
        jmp     short exit

die:    call    puts
        mov     al,1
exit:   mov     ah,4Ch
        int     21h
done:   xor     al,al
        jmp     exit

; The resident program: [rseg] and its table in [api].
find:   push    si
        mov     ax,NA_FN
        mov     bx,NA_ASK
        xor     cx,cx
        int     2Fh
        push    cs
        pop     ds
        cld
        cmp     ax,NA_ANS
        jne     .no
        cmp     cx,NA_VER
        jne     .old
        mov     [rseg],es
        push    ds
        push    es
        pop     ds
        pop     es
        mov     si,bx
        mov     di,api
        mov     cx,NA_HELO/2+1
        rep     movsw
        push    cs
        pop     ds
        pop     si
        ret
.no:    fail    m_none
.old:   fail    m_other

; ---------------------------------------------------------------------------
; NET, NET USE: what there is

use:    call    blanks
        jnz     use1
show:   call    last
        mov     bx,0FFFFh       ; T10, date and time: does the server answer?
        mov     cl,10
        call    tfn
        push    ax
        push    bx
        say     m_srv
        res     NA_SRV
        mov     ax,[es:bx]
        call    putnod
        pop     bx
        pop     ax
        and     bh,bl           ; without an answer BX is as it was
        and     al,bh
        mov     dx,m_quiet
        inc     al
        jz      .q
        mov     dx,m_ok
.q:     call    puts
        cmp     word [api+NA_HND],0
        je      .me
        res     NA_HELO
        cmp     byte [es:bx],0
        je      .me
        say     m_mac
        res     NA_MAC
        mov     cx,6
.mac:   mov     al,[es:bx]
        inc     bx
        call    hex2
        cmp     cx,1
        je      .m1
        mov     al,':'
        call    putc
.m1:    loop    .mac
.me:    say     m_me
        res     NA_MY
        mov     ax,[es:bx]
        call    putnod
        call    crlf
        xor     bp,bp           ; the drives
        xor     di,di
.d:     call    getmap
        cmp     al,0FFh
        je      .n
        inc     di
        call    putmap
.n:     inc     bp
        cmp     bp,26
        jb      .d
        or      di,di
        jnz     .p
        say     m_nodrv
.p:     call    putprn
        jmp     done

; "X: = [node:]Y" for drive BP. Keeps BP and DI.
putmap: mov     ax,bp
        add     al,'A'
        call    putc
        say     m_is
        call    getnod
        or      ax,ax
        jz      .def
        res     NA_SRV
        cmp     ax,[es:bx]
        je      .def
        call    putnod
        mov     al,':'
        call    putc
.def:   call    getmap
        add     al,'A'
        call    putc
        jmp     crlf

; Where LPT1: goes
putprn: say     m_lpt
        call    getprn
        cmp     bl,2
        jne     .net
        say     m_local
        ret
.net:   or      bh,bh
        jnz     .to
        or      bl,bl
        jnz     .to
        say     m_off
        ret
.to:    cmp     bl,1
        je      .spl
        push    bx
        say     m_prn
        pop     bx
        call    .let
        jmp     short .end
.spl:   push    bx
        push    ax
        say     m_spl
        pop     ax
        add     al,'A'
        call    putc
        mov     al,':'
        call    putc
        pop     bx
        or      bh,bh           ; PRINT FILE: spooled, and not queued
        jz      .end
        push    bx
        say     m_que
        pop     bx
        call    .let
.end:   call    crlf
        call    prnin           ; TPCRDR gets only what TURBOPRN gives it
        je      .r
        say     m_needp
.r:     ret
.let:   mov     al,bh
        add     al,'A'-1
        jmp     putc

; Z = TURBOPRN has the printer interrupt.
prnin:  push    es
        xor     ax,ax
        mov     es,ax
        les     di,[es:17h*4]
        mov     si,prnsig
        mov     cx,PRNLEN
        repe    cmpsb
        pop     es
        ret
prnsig: push    dx              ; the start of its I17ISR
        push    cx
        push    bx
        push    ax
        mov     dx,0FFFFh
        mov     ch,0FFh
        mov     cl,27
PRNLEN  equ     $-prnsig

; ---------------------------------------------------------------------------
; NET USE X: ..., NET USE LPT1: ...

use1:   mov     di,w_lpt1
        call    word_
        je      uselpt
        mov     di,w_lpt1c
        call    word_
        je      uselpt
        lodsb
        sub     al,'A'
        cmp     al,26
        jae     bad
        cbw
        mov     bp,ax           ; BP = the drive of the PC
        lodsb
        cmp     al,':'
        jne     bad
        call    blanks
        cmp     byte [si],'='   ; as in TPCRDR X:=Y
        jne     .eq
        inc     si
        call    blanks
.eq:    call    isdel
        je      drop

        call    getnode         ; [node:]
        mov     [node],dx
        lodsb
        sub     al,'A'
        cmp     al,16
        jae     .bad
        mov     [tdrv],al
        cmp     byte [si],':'
        jne     .e
        inc     si
.e:     call    last
        mov     ax,bp
        cmp     al,[lastdrv]
        jb      .in
        fail    m_last
.bad:   jmp     bad
.in:    call    getmap
        cmp     al,0FFh
        jne     .ours
        call    cds             ; is it free?
        test    word [es:di+43h],0C000h
        jz      .set
        fail    m_used
.ours:  call    unused
.set:   mov     al,[tdrv]
        mov     dx,[node]
        call    setmap
        mov     ax,0C000h       ; a network drive
        call    setcds
        call    spool
        call    putmap
        mov     dx,bp           ; T21, drive status: is there such a drive?
        mov     dh,0FFh
        mov     cl,21
        call    tfn
        or      al,al
        jnz     .none
        or      bl,bl
        jnz     .r
        say     m_nosuch
.r:     jmp     done
.none:  say     m_noans
        jmp     done

drop:   call    last
        call    getmap
        cmp     al,0FFh
        jne     .ok
        fail    m_notnet
.ok:    or      bp,bp           ; CKTRDR A:=A took the place of the diskette
        jnz     .d
        fail    m_dropa
.d:     call    unused
        mov     al,0FFh
        xor     dx,dx
        call    setmap
        xor     ax,ax
        call    setcds
        call    spool
        mov     ax,bp
        add     al,'A'
        call    putc
        say     m_free
        jmp     done

; Drive BP may change: it isn't the current drive, no file is open on it and
; nothing is spooled to it. The print job ends.
unused: mov     ah,19h
        int     21h
        xor     ah,ah
        cmp     ax,bp
        jne     .f
        fail    m_cur
.f:     mov     cl,28           ; T28, end of print job
        call    tfn
        call    getprn
        cmp     bl,1
        jne     .o
        xor     ah,ah
        cmp     ax,bp
        jne     .o
        fail    m_spool
.o:     call    files
        jc      .open
        ret
.open:  fail    m_open

; CF if a file is open on drive BP, or on any drive if BP = FFFFh.
files:  mov     es,[rseg]
        mov     di,[api+NA_FTAB]
        mov     cx,[api+NA_NF]
        mov     ax,bp
.l:     cmp     byte [es:di],0
        je      .n
        cmp     ax,0FFFFh
        je      .yes
        cmp     al,[es:di+3]
        je      .yes
.n:     add     di,[api+NA_FSZ]
        loop    .l
        clc
        ret
.yes:   stc
        ret

; Drive BP leads to drive AL of node DX (AL = FFh: nowhere). What TPCRDR
; remembers of the old one goes: its kind, the directory, the search.
setmap: mov     es,[rseg]
        cli
        mov     bx,[api+NA_MAP]
        add     bx,bp
        mov     [es:bx],al
        mov     bx,[api+NA_FAT]
        add     bx,bp
        mov     byte [es:bx],0FFh
        mov     bx,[api+NA_NOD]
        add     bx,bp
        add     bx,bp
        mov     [es:bx],dx
        mov     bx,[api+NA_CLEN]
        mov     word [es:bx],0FFFFh
        mov     bx,[api+NA_LIVE]
        mov     word [es:bx],0
        sti
        ret

getmap: res     NA_MAP          ; AL = drvmap[BP]
        add     bx,bp
        mov     al,[es:bx]
        ret
getnod: res     NA_NOD          ; AX = drvnod[BP]
        add     bx,bp
        add     bx,bp
        mov     ax,[es:bx]
        ret

; ES:DI = CDS entry of drive BP
cds:    mov     ax,[cdssz]
        mul     bp
        les     di,[cdsp]
        add     di,ax
        ret

; The CDS entry of drive BP: root directory, flags AX.
setcds: push    ax
        call    cds
        mov     ax,bp
        add     al,'A'
        mov     ah,':'
        cli
        mov     [es:di],ax
        mov     word [es:di+2],'\'
        pop     word [es:di+43h]
        push    di
        add     di,45h
        xor     ax,ax
        mov     cx,5
        rep     stosw
        pop     di
        mov     word [es:di+4Fh],2
        sti
        ret

; The spool drive must be one of ours: if it isn't any more, the first is.
spool:  push    bp
        call    getprn
        xor     ah,ah
        mov     bp,ax
        call    getmap
        cmp     al,0FFh
        jne     .r
        xor     bp,bp
.l:     call    getmap
        cmp     al,0FFh
        jne     .set
        inc     bp
        cmp     bp,26
        jb      .l
.r:     pop     bp
        ret
.set:   mov     ax,bp
        mov     ch,al
        mov     dx,0FFFFh
        call    setprn
        jmp     .r

uselpt: call    blanks
        cmp     byte [si],'='
        jne     .eq
        inc     si
        call    blanks
.eq:    mov     dx,0FF02h       ; local
        call    isdel
        je      .set
        xor     dl,dl           ; direct
        mov     di,w_queue
        call    prefix
        je      .q
        mov     di,w_q
        call    prefix
        jne     .p
.q:     inc     dl              ; spooled
        jmp     short .let
.p:     mov     di,w_prn
        call    prefix
        je      .let
        mov     di,w_p
        call    prefix
.let:   lodsb
        sub     al,'A'
        cmp     al,16
        jae     .bad
        inc     al
        mov     dh,al
        cmp     byte [si],':'
        jne     .set
        inc     si
.set:   call    last
        cmp     dl,1
        jne     .t
        push    dx
        call    getprn          ; the spool drive
        xor     ah,ah
        mov     bp,ax
        call    getmap
        pop     dx
        cmp     al,0FFh
        jne     .t
        fail    m_nospl
.t:     mov     ch,0FFh
        call    setprn
        call    putprn
        jmp     done
.bad:   jmp     bad

; T27: AL = spool drive, BH = printer or queue (1 = A), BL = mode
getprn: mov     dx,0FFFFh
        mov     ch,0FFh
setprn: mov     cl,27
; T-function CL
tfn:    mov     ax,0FF01h
        int     21h
        push    cs
        pop     ds
        push    cs
        pop     es
        cld
        ret

; ---------------------------------------------------------------------------
; NET TIME

time:   call    last
        mov     bx,0FFFFh
        mov     cl,10           ; T10: BX = days since 31 Dec 1947, DH:DL:CH
        call    tfn
        mov     ah,bh
        and     ah,bl
        and     al,ah
        inc     al
        jnz     .ok
        fail    m_notime
.ok:    mov     [hhmm],dx
        mov     [secs],ch
        mov     cx,1948
.y:     mov     ax,366          ; days of year CX
        test    cl,3
        jnz     .n
        cmp     cx,2100
        jne     .c
.n:     dec     ax
.c:     cmp     bx,ax
        jbe     .m
        sub     bx,ax
        inc     cx
        jmp     .y
.m:     mov     byte [feb],28
        cmp     ax,366
        jne     .f
        inc     byte [feb]
.f:     mov     si,mdays
        mov     dh,1
        xor     ah,ah
.mo:    lodsb
        cmp     bx,ax
        jbe     .d
        sub     bx,ax
        inc     dh
        jmp     .mo
.d:     mov     dl,bl
        mov     [date],dx
        mov     [year],cx
        mov     ah,2Bh
        int     21h
        or      al,al
        jnz     .no
        mov     cx,[hhmm]
        mov     dh,[secs]
        xor     dl,dl
        mov     ah,2Dh
        int     21h
        or      al,al
        jz      .set
.no:    fail    m_badtim
.set:   say     m_time
        mov     ax,[year]       ; 2026-12-26 14:05:33
        mov     bl,100
        div     bl
        push    ax
        call    dec2
        pop     ax
        mov     al,ah
        call    dec2
        mov     al,'-'
        call    putc
        mov     al,[date+1]
        call    dec2
        mov     al,'-'
        call    putc
        mov     al,[date]
        call    dec2
        mov     al,' '
        call    putc
        mov     al,[hhmm+1]
        call    dec2
        mov     al,':'
        call    putc
        mov     al,[hhmm]
        call    dec2
        mov     al,':'
        call    putc
        mov     al,[secs]
        call    dec2
        call    crlf
        jmp     done

; ---------------------------------------------------------------------------
; NET STOP

stop:   call    last
        cmp     word [api+NA_HND],0
        jne     .tpc
        fail    m_ckt           ; it also gives the heartbeat of the AP
.tpc:   call    prnin
        jne     .prn
        fail    m_hasprn
.prn:   mov     ah,19h
        int     21h
        xor     ah,ah
        mov     bp,ax
        call    getmap
        cmp     al,0FFh
        je      .cur
        fail    m_cur2
.cur:   mov     bp,0FFFFh
        call    files
        jnc     .vec
        fail    m_open2
.vec:   xor     ax,ax           ; are its interrupts still its own?
        mov     es,ax
        mov     dx,[rseg]
        mov     ax,[api+NA_N2F]
        cmp     [es:2Fh*4],ax
        jne     .late
        cmp     [es:2Fh*4+2],dx
        jne     .late
        mov     ax,[api+NA_N21]
        cmp     [es:21h*4],ax
        jne     .late
        cmp     [es:21h*4+2],dx
        je      .go
.late:  fail    m_late
.go:    mov     cl,0            ; T0: end of the print job and the session
        call    tfn
        ; no more frames into memory that is about to be free
        res     NA_PKT
        mov     al,[es:bx]
        mov     [.int+1],al
        res     NA_HND
        mov     bx,[es:bx]
        mov     ah,3            ; release_type
.int:   int     60h
        push    cs
        pop     ds
        cld
        jnc     .rel
        fail    m_pkt
.rel:   xor     bp,bp           ; DOS forgets the drives
.d:     call    getmap
        cmp     al,0FFh
        je      .n
        xor     ax,ax
        call    setcds
.n:     inc     bp
        cmp     bp,26
        jb      .d
        mov     ds,[rseg]
        xor     ax,ax
        mov     es,ax
        cli
        mov     di,2Fh*4
        mov     si,[cs:api+NA_O2F]
        movsw
        movsw
        mov     di,21h*4
        mov     si,[cs:api+NA_O21]
        movsw
        movsw
        sti
        push    cs
        pop     ds
        mov     bx,[rseg]       ; close the handles it was started with
        mov     ah,50h
        int     21h
        xor     bx,bx
.h:     mov     ah,3Eh
        int     21h
        inc     bx
        cmp     bx,20
        jb      .h
        mov     bx,cs
        mov     ah,50h
        int     21h
        mov     es,[rseg]
        mov     ah,49h
        int     21h
        jnc     .free
        fail    m_mem
.free:  say     m_stop
        jmp     done

; ---------------------------------------------------------------------------
; Command line

; SI to the next word. Z = there is none.
blanks: cmp     byte [si],' '
        je      .n
        cmp     byte [si],9
        je      .n
        cmp     byte [si],0
        ret
.n:     inc     si
        jmp     blanks

; Z and SI after it if the word at SI is the string at DI.
word_:  call    prefix
        jne     .r
        cmp     byte [si],0
        je      .r
        cmp     byte [si],' '
        je      .r
        cmp     byte [si],9
        je      .r
        mov     si,[was]
.r:     ret

; Z and SI after it if the text at SI starts with the string at DI.
prefix: mov     [was],si
.l:     mov     al,[di]
        or      al,al
        jz      .r
        cmp     al,[si]
        jne     .no
        inc     si
        inc     di
        jmp     .l
.no:    mov     si,[was]
.r:     ret

; Z = /D or /DELETE is next
isdel:  mov     di,w_del
        call    word_
        je      .r
        mov     di,w_delete
        call    word_
.r:     ret

; Nothing may follow.
last:   call    blanks
        jz      .r
        jmp     bad
.r:     ret

; DX = the node in front of a drive: 1 to 4 hex digits, a colon and a letter.
; If it isn't that, DX = 0 and SI stays.
getnode:
        push    si
        xor     dx,dx
        mov     cx,5
.l:     lodsb
        cmp     al,':'
        je      .c
        sub     al,'0'
        cmp     al,10
        jb      .d
        sub     al,'A'-'0'
        cmp     al,6
        jae     .no
        add     al,10
.d:     shl     dx,1
        shl     dx,1
        shl     dx,1
        shl     dx,1
        or      dl,al
        loop    .l
        jmp     short .no
.c:     cmp     cl,5            ; no digit at all
        je      .no
        cmp     byte [si],'A'   ; "A:" alone is a drive
        jb      .no
        add     sp,2
        ret
.no:    pop     si
        xor     dx,dx
        ret

upper:  cmp     al,'a'
        jb      .r
        cmp     al,'z'
        ja      .r
        sub     al,20h
.r:     ret

; ---------------------------------------------------------------------------
; Output

puts:   mov     ah,9
        int     21h
        ret
crlf:   mov     dx,m_crlf
        jmp     puts
putc:   push    ax
        push    dx
        mov     dl,al
        mov     ah,2
        int     21h
        pop     dx
        pop     ax
        ret
dec2:   aam                     ; AL = 0-99
        add     ax,'00'
        push    ax
        mov     al,ah
        call    putc
        pop     ax
        jmp     putc
putnod: push    ax              ; AX as 4 digits
        mov     al,ah
        call    hex2
        pop     ax
hex2:   push    ax
        push    cx
        mov     cl,4
        shr     al,cl
        pop     cx
        call    .dig
        pop     ax
        and     al,0Fh
.dig:   add     al,'0'
        cmp     al,'9'
        jbe     .p
        add     al,7
.p:     jmp     putc

; ---------------------------------------------------------------------------

w_help   db     'HELP',0
w_qm     db     '/?',0
w_use    db     'USE',0
w_time   db     'TIME',0
w_stop   db     'STOP',0
w_lpt1   db     'LPT1',0
w_lpt1c  db     'LPT1:',0
w_del    db     '/D',0
w_delete db     '/DELETE',0
w_queue  db     'QUEUE=',0
w_q      db     'Q=',0
w_prn    db     'PRINTER=',0
w_p      db     'P=',0

mdays   db      31
feb     db      28,31,30,31,30,31,31,30,31,30,31

m_use   db      'NET                      show the server, the drives and the printer',13,10
        db      'NET USE H: A             H: = drive A of the server',13,10
        db      'NET USE O: 0120:O        O: = drive O of server 0120',13,10
        db      'NET USE H: /D            disconnect H:',13,10
        db      'NET USE LPT1: A          print on printer A of the server',13,10
        db      'NET USE LPT1: QUEUE=A    print by way of queue A',13,10
        db      'NET USE LPT1: /D         print on this PC',13,10
        db      'NET TIME                 set the clock of this PC from the server',13,10
        db      'NET STOP                 remove TPCRDR from memory',13,10,'$'
m_bad   db      'NET: wrong command',13,10,'$'
m_dos   db      'NET: needs DOS 3.1 or later',13,10,'$'
m_none  db      'NET: TPCRDR is not loaded, or it is older than NET',13,10,'$'
m_other db      'NET: TPCRDR is of another version',13,10,'$'
m_srv   db      'Server $'
m_ok    db      ' answers$'
m_quiet db      ' does not answer$'
m_mac   db      ', address $'
m_me    db      13,10,'This PC is node $'
m_is    db      ': = $'
m_nodrv db      'No drives',13,10,'$'
m_lpt   db      'LPT1: = $'
m_local db      'local printer',13,10,'$'
m_off   db      'nowhere',13,10,'$'
m_prn   db      'printer $'
m_spl   db      'spooled on $'
m_que   db      ' for queue $'
m_needp db      'Load TURBOPRN, or DOS still prints on this PC',13,10,'$'
m_last  db      'NET: the letter is past LASTDRIVE (set LASTDRIVE=Z in CONFIG.SYS)',13,10,'$'
m_used  db      'NET: the letter is already in use',13,10,'$'
m_notnet db     'NET: this is not a drive of TPCRDR',13,10,'$'
m_dropa db      'NET: A: cannot be disconnected',13,10,'$'
m_free  db      ': is disconnected',13,10,'$'
m_cur   db      'NET: this is the current drive. Change to another one first',13,10,'$'
m_cur2  db      'NET: the current drive is on the server. Change to another one first',13,10,'$'
m_open  db      'NET: a file is open on this drive',13,10,'$'
m_open2 db      'NET: a file is open on the server',13,10,'$'
m_spool db      'NET: printing is spooled to this drive. First enter NET USE LPT1: /D',13,10,'$'
m_nospl db      'NET: no drive to spool to',13,10,'$'
m_nosuch db     'Warning: the server has no such drive, or it is not ready',13,10,'$'
m_noans db      'Warning: the server does not answer',13,10,'$'
m_notime db     'NET: the server does not tell the time',13,10,'$'
m_badtim db     'NET: DOS refuses the date or time of the server',13,10,'$'
m_time  db      'The clock is set to $'
m_ckt   db      'NET: CKTRDR cannot be removed. Restart this processor instead',13,10,'$'
m_hasprn db     'NET: TURBOPRN is loaded and needs TPCRDR',13,10,'$'
m_late  db      'NET: another resident program was loaded after TPCRDR',13,10,'$'
m_pkt   db      'NET: the packet driver does not release TPCRDR',13,10,'$'
m_mem   db      'NET: TPCRDR is off, but DOS does not free its memory',13,10,'$'
m_stop  db      'TPCRDR is removed'
m_crlf  db      13,10,'$'

cdssz   dw      81              ; 88 from DOS 4 on
cdsp    dd      0
lastdrv db      0
rseg    dw      0
was     dw      0
node    dw      0
tdrv    db      0
hhmm    dw      0
secs    db      0
year    dw      0
date    dw      0
api     times NA_HELO/2+1 dw 0
