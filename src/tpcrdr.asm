; TPCRDR - tdfsd drives for DOS through the INT 2Fh network redirector.
;
; A TSR that makes TurboDOS drives served by tdfsd look like network drives
; to MS-DOS 3.1+ and FreeDOS. It hooks INT 2Fh AX=11xxh (the interface
; MSCDEX, EtherDFS and LAN Manager use), marks the drive letters as network
; drives in the CDS, and turns each request into TurboDOS 1.4x messages, the
; same ones TurboDOS/PC 1.08 sends (C and T functions, TPCSUP lengths).
; The messages travel in tdfsd link frames through any DOS packet driver
; (link.inc, shared with TPCPKT).
;
; Sub-directories are TurboDOS/PC style: a directory entry is an empty file
; with attributes f2 (directory) and t1 (read-only) whose last-record byte
; count is the user number that holds the directory's files, and every
; sub-directory has "." and ".." entries of the same kind.
;
;   TPCRDR [X:=Y ...]      map DOS drive X to tdfsd drive Y (default
;                          F:=A G:=B ... M:=H). Needs LASTDRIVE=Z or so.
;
; NET.COM (net.asm) changes the drives afterwards and removes TPCRDR.
;
; Assemble: nasm -f bin -i src/ -o TPCRDR.COM tpcrdr.asm
;
; With CKTSMP defined this is CKTRDR, for FreeDOS on an application processor
; of a TurboDOS86 PC (TurboDOS86 pcsmp/freedos-ap, which has cktrdr.asm, the
; link cktlink.inc and the installation cktinst.inc). The messages go through
; shared memory to the TurboDOS master, which passes on those for tdfsd. The
; processor may not use I/O ports.

        cpu     8086
        bits    16
        org     100h

%include "linkdef.inc"
%include "netapi.inc"

NFILE   equ     24              ; files open at once
FSZ     equ     40              ; file slot: used, drive, user, DOS drive, FCB(36)
STKSZ   equ     768
%ifdef CKTSMP
MAXRD   equ     8               ; records per read request: the ring has 8 slots
%else
MAXRD   equ     128             ; records per read request (tdfsd LK_TXQ 160)
%endif
CDIRMAX equ     80              ; longest directory path kept in the cache
DOSDATE equ     0021h           ; 1 Jan 1980: TurboDOS keeps no dates

; TurboDOS message (tdfsd src/tdfsd.h)
M_LEN   equ     00h
M_DID   equ     01h
M_PID   equ     03h
M_SID   equ     04h
M_OID   equ     06h
M_OPR   equ     08h
M_FCD   equ     0Ah
M_AL    equ     0Bh
M_CL    equ     0Ch
M_CH    equ     0Dh
M_DL    equ     0Eh
M_DH    equ     0Fh
M_BL    equ     10h
M_BH    equ     11h
M_USR   equ     12h
M_FCB   equ     13h
M_REC   equ     38h
FCD_CONT  equ   04h
FCD_RQFCB equ   08h
FCD_RQREC equ   10h
FCD_RPFCB equ   20h
FCD_RPREC equ   40h

; FCB fields
F_EX    equ     12
F_S1    equ     13
F_S2    equ     14
F_RC    equ     15
F_CR    equ     32
F_R0    equ     33

; requests: AH = function (80h = T-function), AL = format code
RQ_C16  equ     1028h           ; close
RQ_C17  equ     1168h           ; search first (entry in the record)
RQ_C18  equ     1268h           ; search next
RQ_C19  equ     1308h           ; delete
RQ_C23  equ     1708h           ; rename
RQ_C30  equ     1E08h           ; set attributes
RQ_C33  equ     2168h           ; read random (CH+1 records)
RQ_C34  equ     2238h           ; write random
RQ_T0   equ     8002h           ; end of session
RQ_T19  equ     9300h           ; disk information
RQ_T41  equ     0A958h          ; user function (FCB pad + record in & out)
RQ_T41_NR equ   0A910h          ; user function (record in only)
RQ_T41_0 equ    0A900h          ; user function (no record)
RQ_T44  equ     0AC28h          ; open (BL=1: CR = byte count, FF: length)
RQ_T45  equ     0AD28h          ; make
RQ_T46  equ     0AE18h          ; lock bytes: offset and length in the record
RQ_T47  equ     0AF18h          ; unlock them
RQ_T48  equ     0B018h          ; set the byte length from the record

; ---------------------------------------------------------------------------
; Fixed header, patchable like TPCPKT's.

start:  jmp     install
        db      'TPCRDR'        ; 0103 signature
        db      1               ; 0109 header version
cfg_int db      0               ; 010A packet driver INT (0 = search 60h-80h)
cfg_ver db      3               ; 010B link protocol version (3 = node routing)
cfg_srv db      0,0,0,0,0,0     ; 010C tdfsd MAC (0 = learn it)
cfg_flg db      3               ; 0112 HELLO flags: polled peer + ask for node
my_node dw      0100h           ; 0113 our network address
%ifdef CKTSMP
srv_node dw     0200h           ; 0115 the TurboDOS master
%else
srv_node dw     0101h           ; 0115 tdfsd's network address
%endif
root_usr db     0               ; 0117 user number of the root directory

; Offsets for NET.COM, in the order of netapi.inc.
netapi  dw      drvmap, drvnod, drvfat, srv_node, my_node, clen, live
        dw      ftab, NFILE, FSZ, int2f, old2f, int21, old21
%ifdef CKTSMP
        dw      0, 0, 0, 0
%else
        dw      handle, pktint, srvmac, hellook
%endif

; ---------------------------------------------------------------------------
; INT 2Fh

old2f   dd      0

; what each AL=00h-2Eh call names its drive by: 0 not ours, 1 SFT at ES:DI,
; 2 search block at ES:DI, 3 CDS at ES:DI, 4 file name in the SDA
fnkind  db      0,4,0,4,0,4,1,1,1,1,1,1,3,0,4,4         ; 00-0F
        db      0,4,0,4,0,0,4,4,0,0,0,4,2,0,0,0         ; 10-1F
        db      0,1,0,0,0,0,0,0,0,0,0,0,0,1,4           ; 20-2E

int2f:
%ifdef CKTSMP
        cmp     ax,1680h        ; idle: give up the time slice
        je      cktidle
%endif
        cmp     ah,11h
        jne     .chain
        or      al,al
        jnz     .fn
        mov     al,0FFh         ; installation check
        iret
.fn:    cmp     al,22h
        je      .term
        cmp     al,2Eh
        ja      .net
        push    bx
        mov     bl,al
        xor     bh,bh
        mov     bl,[cs:fnkind+bx]
        or      bl,bl
        jz      .chain0
        push    ax
        push    si
        push    ds
        cmp     bl,1
        jne     .k2
        mov     ax,[es:di+5]    ; SFT device information word
        test    ah,80h          ; remote file?
        jz      .not
        and     al,3Fh
        jmp     short .chk
.k2:    cmp     bl,2
        jne     .k3
        mov     al,[es:di]      ; search block: drive + 80h
        test    al,80h
        jz      .not
        and     al,1Fh
        jmp     short .chk
.k3:    cmp     bl,3
        jne     .k4
        mov     al,[es:di]      ; CDS path "X:\..."
        jmp     short .let
.k4:    lds     si,[cs:sda]
        add     si,[cs:o_fn1]
        mov     al,[si]
.let:   and     al,0DFh
        sub     al,'A'
.chk:   cmp     al,26
        jae     .not
        mov     bl,al
        xor     bh,bh
        mov     ah,[cs:drvmap+bx]
        cmp     ah,0FFh
        je      .not
        mov     [cs:drv],al
        mov     [cs:tdrv],ah
        pop     ds
        pop     si
        pop     ax
        pop     bx
        jmp     ours
.not:   pop     ds
        pop     si
        pop     ax
.chain0:
        pop     bx
.chain: jmp     far [cs:old2f]

.net:   cmp     ax,NA_FN        ; NET.COM looks for us
        jne     .chain
        cmp     bx,NA_ASK
        jne     .chain
        push    cs
        pop     es
        mov     bx,netapi
        mov     cx,NA_VER
        mov     ax,NA_ANS
        iret

; A program ends. If that was Abort at our prompt, the call it was in is over.
; Its print job ends too.
.term:  cmp     byte [cs:busy],2
        jne     .job
        mov     byte [cs:busy],0
.job:   cmp     byte [cs:pjob],0
        je      .chain
        push    ax
        push    cx
        mov     ax,0FF01h
        mov     cl,28
        pushf
        push    cs
        call    int21
        pop     cx
        pop     ax
        jmp     .chain

; A request for one of our drives: save the registers, change to our stack.
ours:   push    ax
        mov     al,1
        xchg    al,[cs:busy]
        or      al,al
        jz      .free
        mov     [cs:busy],al    ; still 1 or 2: see .term
        pop     ax
        mov     ax,1Fh          ; we are not re-entrant
        stc
        retf    2
.free:  pop     ax
        mov     word [cs:body],rdmain

; [busy] is ours: run [body] on our stack and return from the interrupt.
enter:  mov     [cs:r_ax],ax
        mov     [cs:r_bx],bx
        mov     [cs:r_cx],cx
        mov     [cs:r_dx],dx
        mov     [cs:r_si],si
        mov     [cs:r_di],di
        mov     [cs:r_bp],bp
        mov     [cs:r_ds],ds
        mov     [cs:r_es],es
        mov     bp,sp
        mov     ax,[ss:bp+6]    ; the word above IP, CS, flags
        mov     [cs:stkw],ax
        cli
        mov     [cs:oldss],ss
        mov     [cs:oldsp],sp
        mov     ax,cs
        mov     ss,ax
        mov     sp,stktop
        sti
        mov     ds,ax
        mov     es,ax
        cld
        mov     word [errw],0
        call    [body]
        cli                     ; [busy] keeps an interrupt from using r_*
        mov     ss,[oldss]      ; and the stack until the very end
        mov     sp,[oldsp]
        mov     bx,[r_bx]
        mov     cx,[r_cx]
        mov     dx,[r_dx]
        mov     si,[r_si]
        mov     di,[r_di]
        mov     bp,[r_bp]
        mov     es,[r_es]
        cmp     word [body],rdmain
        jne     .int21
        mov     ax,[errw]
        or      ax,ax
        jnz     .err
        mov     ax,[r_ax]
.err:   mov     ds,[cs:r_ds]
        cmp     word [cs:errw],1        ; CF = no error
        cmc
        mov     byte [cs:busy],0
        sti
        retf    2
.int21: mov     ax,[r_ax]
        mov     ds,[cs:r_ds]
        mov     byte [cs:busy],0
        iret

; One of the calls of a network drive.
rdmain: mov     bl,[r_ax]
        mov     word [r_ax],0
        xor     bh,bh
        shl     bx,1
        mov     [opnum],bx
        mov     byte [again],0
        mov     si,r_bx         ; keep the arguments for another try
        mov     di,a_bx
        mov     cx,3
        rep     movsw
.op:    call    chkfat
        jc      .done
        mov     bx,[opnum]
        call    [optab+bx]
.done:  cmp     word [errw],15h ; no answer from the server?
        jne     .r
        call    lost
        jc      .r
        push    cs
        pop     es
        cld
        mov     si,a_bx
        mov     di,r_bx
        mov     cx,3
        rep     movsw
        mov     word [r_ax],0
        mov     word [errw],0
        jmp     .op
.r:     ret

; The server did not answer. Try once more: tdfsd opens files again by name
; after a restart. Then let DOS ask "Abort, Retry, Fail?" as it does for a
; disk: a program that ignores the error of a read (COPY in DOS 3.31) would
; take it for the end of the file. CF = give up, NC = do the call again.
lost:   xor     byte [again],1
        jnz     .r              ; CF = 0
        mov     bx,[opnum]
        mov     ah,1Eh          ; read, data area; retry and fail allowed
        cmp     bx,09h*2
        jne     .rd
        inc     ah              ; write
.rd:    mov     al,[drv]
        push    ax
        mov     dl,0
        call    sdacpy
        pop     ax
        mov     byte [busy],2   ; Abort does not come back: see .term
        pop     word [lostip]
        cli                     ; DOS wants its own stack
        mov     ss,[oldss]
        mov     sp,[oldsp]
        sti
        push    ax              ; AX for INT 24h
        mov     bx,[sda_off]    ; COMMAND.COM shows the extended error
        push    ds
        mov     ds,[sda_seg]
        mov     word [bx+4],15h ; not ready
        pop     ds
        cmp     byte [cs:fdos],0
        je      .ask
        call    hook24
.ask:   mov     di,2            ; not ready
        xor     si,si
        mov     bp,si
        mov     ax,1206h        ; invoke critical error
        int     2Fh
        mov     bx,cs
        mov     ds,bx
        cli
        mov     ss,bx
        mov     sp,stktop-2     ; the return address of [body] is there
        sti
        mov     byte [busy],1
        push    word [lostip]
        cmp     byte [fdos],0
        je      .ans
        call    free24
        mov     al,[ans24]
.ans:
        cmp     al,1            ; Retry
        stc
        jne     .r
        mov     dl,1
        call    sdacpy
        clc
.r:     ret

; FreeDOS 1.4 gives AL back unchanged from its second critical error on, so
; there TPCRDR reads the answer itself as the INT 24h handler returns it.
hook24: xor     ax,ax
        mov     ds,ax
        mov     byte [cs:ans24],3
        mov     bx,new24
        mov     cx,cs
        cmp     [24h*4],bx      ; still there: a program left its handler
        jne     .h              ; without an answer
        cmp     [24h*4+2],cx
        je      .r
.h:     cli
        xchg    bx,[24h*4]
        xchg    cx,[24h*4+2]
        sti
        mov     [cs:old24],bx
        mov     [cs:old24+2],cx
.r:     push    cs
        pop     ds
        ret

new24:  pushf
        call    far [cs:old24]
        mov     [cs:ans24],al
        iret

free24: push    ds
        push    ax
        lds     bx,[old24]
        mov     cx,ds
        xor     ax,ax
        mov     ds,ax
        cli
        mov     [24h*4],bx
        mov     [24h*4+2],cx
        sti
        pop     ax
        pop     ds
        ret

; Save (DL = 0) or put back (DL = 1) what the call was given in the DOS data
; area. The INT 24h handler of FreeCOM uses files, and FreeDOS keeps no copy.
; The reply buffer is free between two tries.
svtab:  dw      o_dta,0,4, o_fn1,0,256, o_found,-21,21
        dw      o_sattr,0,1, o_mode,0,1, o_xact,0,2, o_xmode,0,2, 0
%if 4+256+21+1+1+2+2 > 256+128
%error the saved DOS data does not fit in rplbuf and wbuf
%endif
sdacpy: mov     si,svtab
        mov     di,rplbuf
.n:     lodsw
        or      ax,ax
        jz      .r
        mov     bx,ax
        lodsw
        add     ax,[bx]
        add     ax,[sda_off]
        xchg    ax,cx
        lodsw
        xchg    ax,cx           ; AX = where in the data area, CX = length
        cmp     word [bx],0     ; a field that only DOS 4 and later have
        je      .n
        push    si
        mov     si,ax
        push    cs
        pop     es
        or      dl,dl
        jnz     .back
        mov     ds,[sda_seg]
        rep     movsb
        push    cs
        pop     ds
        jmp     short .x
.back:  mov     es,[sda_seg]
        xchg    si,di
        rep     movsb
        mov     di,si
.x:     pop     si
        jmp     .n
.r:     ret

optab:  dw      op_none, op_rmdir, op_none, op_mkdir            ; 00
        dw      op_none, op_chdir, op_close, op_ok              ; 04
        dw      op_read, op_write, op_lock, op_unlock           ; 08
        dw      op_space, op_none, op_setattr, op_getattr      ; 0C
        dw      op_none, op_rename, op_none, op_delete          ; 10
        dw      op_none, op_none, op_open, op_create            ; 14
        dw      op_none, op_none, op_none, op_ffirst            ; 18
        dw      op_fnext, op_none, op_none, op_none             ; 1C
        dw      op_none, op_seekend, op_none, op_none           ; 20
        dw      op_none, op_none, op_none, op_none              ; 24
        dw      op_none, op_none, op_none, op_none              ; 28
        dw      op_none, op_2d, op_xopen                        ; 2C

op_none:
        mov     word [errw],1
op_ok:  ret

op_2d:  mov     word [r_ax],2   ; as MSCDEX and EtherDFS do
        ret

; ---------------------------------------------------------------------------
; CHDIR: the path must be a directory (DOS updates the CDS itself).

op_chdir:
        call    getfn1
        mov     si,path
        call    strend
        call    resolve
        ret

; ---------------------------------------------------------------------------
; Disk space: T19. Returns AX sectors/cluster, BX clusters, CX bytes/sector,
; DX free clusters.

op_space:
        mov     al,[root_usr]
        call    newreq
        mov     al,[tdrv]
        mov     [reqbuf+M_DL],al
        mov     ax,RQ_T19
        call    rpc
        jc      .r
        mov     cl,al
        and     cl,0Fh          ; block = 128 << CL
        mov     ax,1
        mov     bx,512
        sub     cl,2
        jae     .s
        add     cl,2
        mov     bx,128
        shl     bx,cl
        jmp     short .t
.s:     shl     ax,cl
.t:     mov     [r_ax],ax
        mov     [r_cx],bx
        mov     ax,[rplbuf+M_BL]
        mov     [r_bx],ax
        mov     ax,[rplbuf+M_DL]
        mov     [r_dx],ax
.r:     ret

; ---------------------------------------------------------------------------
; Find first / find next: C17/C18 in the directory's user, one entry per file
; (extent 0). The search block keeps: 00 drive+80h, 01 template, 0C attribute,
; 0D entries taken, 0F user, 11 search id. tdfsd keeps one search per
; session, so if another search ran in between, search again and skip.

op_ffirst:
        call    getfn1
        mov     si,path
        call    split
        mov     bx,[o_sattr]
        call    sdaes
        mov     al,[es:bx]
        mov     [sattr],al
        cmp     byte [fatfcn],0
        jne     .fatf
        cmp     al,08h          ; volume label only: there is none
        jne     .f
        mov     word [errw],12h
        ret
.fatf:  mov     si,path
        mov     di,[lastbs]
        call    resolve
        jc      .r
        mov     si,[nameptr]
        mov     di,fname
        call    mkname
        mov     bx,0Ch
        call    sdaes
        les     di,[es:bx]
        mov     [sdbp],di
        mov     [sdbp+2],es
        mov     al,[drv]
        or      al,80h
        stosb
        mov     si,fname
        mov     cx,11
        rep     movsb
        mov     al,[sattr]
        stosb
        xor     ax,ax
        stosw                   ; idx = 0
        dec     ax
        stosw                   ; dir_cl = FFFFh (use current WCWD)
        inc     ax
        stosw                   ; srchid
        stosw
        mov     byte [smode],1
        jmp     fatfind
.f:     mov     si,path
        mov     di,[lastbs]
        call    resolve
        jc      .r
        mov     [suser],al
        mov     si,[nameptr]
        mov     di,fname
        call    mkname
        mov     bx,0Ch          ; the DTA: the search block in the SDA
        call    sdaes
        les     di,[es:bx]
        mov     [sdbp],di
        mov     [sdbp+2],es
        mov     al,[drv]
        or      al,80h
        stosb
        mov     si,fname
        mov     cx,11
        rep     movsb
        mov     al,[sattr]
        stosb
        xor     ax,ax
        stosw
        mov     al,[suser]
        stosw
        inc     word [srchid]
        mov     ax,[srchid]
        mov     [live],ax
        stosw
        xor     ax,ax
        stosw
        mov     byte [smode],1
        jmp     search
.r:     ret

op_fnext:
        mov     ax,[r_di]
        mov     [sdbp],ax
        mov     ax,[r_es]
        mov     [sdbp+2],ax
        push    ds
        lds     si,[sdbp]
        mov     al,[si+0Ch]
        mov     ah,[si+0Fh]
        inc     si
        mov     di,fname
        mov     cx,11
        rep     movsb
        pop     ds
        mov     [sattr],al
        mov     [suser],ah
        mov     byte [smode],0
        cmp     byte [fatfcn],0
        jne     fatfind
        les     di,[sdbp]
        mov     ax,[es:di+11h]
        cmp     ax,[live]
        je      search
        inc     word [srchid]   ; our search state is gone: start over
        mov     ax,[srchid]
        mov     [live],ax
        mov     [es:di+11h],ax
        mov     byte [smode],2
        ; fall through

; smode 1: new search, 0: next entry, 2: search again and skip the entries
; already taken.
search: les     di,[sdbp]
        mov     ax,[es:di+0Dh]
        cmp     byte [smode],2
        je      .sk
        xor     ax,ax
.sk:    mov     [skipn],ax
        cmp     byte [smode],0
        je      .next
        mov     al,[suser]
        call    newreq
        mov     ax,RQ_C17
        jmp     short .rq
.next:  mov     al,[suser]
        call    newreq
        mov     ax,RQ_C18
.rq:    call    rpc
        jc      .r
        cmp     al,3
        ja      .none
        cmp     word [skipn],0
        je      .take
        dec     word [skipn]
        jmp     .next
.take:  les     di,[sdbp]
        inc     word [es:di+0Dh]
        mov     bl,al
        xor     bh,bh
        mov     cl,5
        shl     bx,cl
        lea     si,[rplbuf+M_REC+bx]
        mov     [entp],si
        inc     si
        call    dosattr
        mov     [eattr],al
        mov     ah,[sattr]      ; hidden, system and directory entries only
        not     ah              ; when the search asks for them
        and     ah,al
        test    ah,16h
        jnz     .next
        mov     bx,[o_found]
        call    sdaes
        mov     di,bx
        mov     si,[entp]
        inc     si
        call    putent
.r:     ret
.none:  mov     word [errw],12h
        cmp     byte [smode],1
        jne     .r
        mov     word [errw],2
        ret

fatfind:
        les     di,[sdbp]
        mov     ax,[es:di+0Dh]
        mov     [reqbuf+M_REC],ax
        mov     ax,[es:di+0Fh]
        mov     [reqbuf+M_REC+22],ax
        mov     al,[sattr]
        mov     [reqbuf+M_REC+2],al
        push    cs
        pop     es
        mov     si,fname
        mov     di,reqbuf+M_REC+3
        mov     cx,11
        rep     movsb
        mov     al,5
        xor     dx,dx
        xor     ch,ch
        mov     ah,50h          ; FCD_RQREC | FCD_RPREC
        call    t41fat
        jc      .ffr
        or      al,al
        jnz     search.none
        les     di,[sdbp]
        mov     ax,[rplbuf+M_REC]
        mov     [es:di+0Dh],ax
        mov     ax,[rplbuf+M_REC+22]
        mov     [es:di+0Fh],ax
        mov     bx,[o_found]
        call    sdaes
        mov     di,bx
        mov     si,rplbuf+M_REC+2
        mov     cx,12           ; 11B name + 1B attr
        rep     movsb
        xor     ax,ax
        mov     cx,5
        rep     stosw
        mov     ax,[rplbuf+M_REC+14]
        stosw                   ; ftime
        mov     ax,[rplbuf+M_REC+16]
        stosw                   ; fdate
        xor     ax,ax
        stosw                   ; cluster
        mov     ax,[rplbuf+M_REC+18]
        stosw                   ; size lo
        mov     ax,[rplbuf+M_REC+20]
        stosw                   ; size hi
.ffr:   ret

; Write a DOS directory entry at ES:DI for the TurboDOS entry at [entp]
; (name at SI), attributes [eattr].
putent: mov     cx,11
.n:     lodsb
        and     al,7Fh
        stosb
        loop    .n
        mov     al,[eattr]
        stosb
        xor     ax,ax
        mov     cx,5
        rep     stosw
        stosw                   ; time
        mov     ax,DOSDATE
        stosw
        xor     ax,ax
        stosw                   ; cluster
        push    es
        push    di
        call    entsize
        pop     di
        pop     es
        stosw
        mov     ax,dx
        stosw
        ret

; DX:AX = file length of the directory entry at [entp]
entsize:
        mov     si,[entp]
        xor     ax,ax
        xor     dx,dx
        test    byte [si+2],80h ; a directory
        jnz     .r
        mov     al,[si+F_RC]
        cmp     al,128
        jae     .big
        or      al,al
        jz      .r
        mov     bl,[si+F_S1]    ; bytes in the last record (0 = 128)
        xor     bh,bh
        or      bl,bl
        jz      .full
        dec     ax
        mov     cl,7
        shl     ax,cl
        add     ax,bx
        ret
.full:  mov     cl,7
        shl     ax,cl
.r:     ret
.big:   inc     si              ; 16K or more: ask for the length
        push    cs
        pop     es
        mov     di,fname
        mov     cx,11
.n:     lodsb
        and     al,7Fh
        stosb
        loop    .n
        mov     al,[suser]
        mov     bl,0FFh
        xor     ch,ch
        call    t44
        jc      .est
        or      al,al
        jnz     .est
        call    rlen
        push    ax
        push    dx
        call    closerpl
        pop     dx
        pop     ax
        ret
.est:   mov     word [errw],0
        mov     ax,4000h
        xor     dx,dx
        ret

; ---------------------------------------------------------------------------
; Open (16h), create (17h), extended open (2Eh)

op_open:
        mov     bx,[o_mode]
        call    sdaes
        mov     al,[es:bx]
        mov     [omode],al
        call    pathname
        jc      .r
        call    nowild
        jc      .r
        call    allocslot
        jc      .r
        call    t44open
        jc      .r
        or      al,al
        jz      .ok
        mov     word [errw],2
        ret
.ok:    call    notdir
        jc      .r
        call    rlen
        call    fillsft
.r:     ret

op_create:
        mov     byte [omode],2
        call    pathname
        jc      .r
        call    nowild
        jc      .r
        call    allocslot
        jc      .r
        call    mkfile
        jc      .r
        xor     ax,ax
        xor     dx,dx
        call    fillsft
.r:     ret

op_xopen:
        mov     bx,[o_xact]
        call    sdaes
        mov     al,[es:bx]
        mov     [xact],al
        mov     bx,[o_xmode]
        call    sdaes
        mov     al,[es:bx]
        and     al,7Fh
        mov     [omode],al
        call    pathname
        jc      .r
        call    nowild
        jc      .r
        call    allocslot
        jc      .r
        call    t44open
        jc      .r
        or      al,al
        jnz     .absent
        call    notdir
        jc      .r
        mov     al,[xact]
        and     al,0Fh
        cmp     al,1
        je      .open
        push    ax
        call    closerpl
        pop     ax
        cmp     al,2
        je      .repl
        mov     word [errw],50h ; file exists
        ret
.open:  call    rlen
        call    fillsft
        mov     word [r_cx],1
        ret
.repl:  call    mkfile
        jc      .r
        mov     word [r_cx],3
        jmp     short .new
.absent:
        test    byte [xact],0F0h
        jnz     .mk
        mov     word [errw],2
        ret
.mk:    call    mkfile
        jc      .r
        mov     word [r_cx],2
.new:   xor     ax,ax
        xor     dx,dx
        call    fillsft
.r:     ret

; T44 open of fname in [ouser] with the sharing for [omode], length wanted
t44open:
        mov     al,[omode]
        call    sharevec
        mov     al,[ouser]
        mov     bl,0FFh
        jmp     t44

; After a successful open: refuse a directory.
notdir: test    byte [rplbuf+M_FCB+2],80h
        jz      .r
        call    closerpl
        mov     word [errw],5
        stc
        ret
.r:     clc
        ret

; Create fname in [ouser]: delete any old file, then T45.
mkfile: mov     al,[ouser]
        call    newreq
        mov     ax,RQ_C19
        call    rpc
        jc      .r
        mov     al,[omode]
        call    sharevec
        mov     al,[ouser]
        call    t45
        jc      .r
        or      al,al
        jz      .r
        mov     word [errw],5
        stc
.r:     ret

; DOS open mode in AL -> TurboDOS sharing vector in CH
; (DR DW DC DP | AR AW AC AP, tdfsd share_mode).
sharevec:
        mov     ah,al
        and     al,7
        mov     ch,08h
        cmp     al,1
        jne     .a
        mov     ch,04h
.a:     cmp     al,2
        jne     .b
        mov     ch,0Ch
.b:     mov     al,ah
        and     al,70h
        jz      .compat
        cmp     al,10h
        je      .all
        cmp     al,20h
        je      .dw
        cmp     al,30h
        jne     .r
        or      ch,80h
.r:     ret
.compat:
        cmp     ch,08h
        jne     .all
.dw:    or      ch,40h
        ret
.all:   or      ch,0C0h
        ret

; Fill the file slot from the reply FCB and the SFT at r_es:r_di.
; DX:AX = file length.
fillsft:
        push    cs
        pop     es
        mov     di,[slotp]
        mov     byte [di],1
        mov     bl,[tdrv]
        mov     [di+1],bl
        mov     bl,[ouser]
        mov     [di+2],bl
        mov     bl,[drv]
        mov     [di+3],bl
        add     di,4
        mov     si,rplbuf+M_FCB
        mov     cx,36
        rep     movsb
        mov     si,rplbuf+M_FCB+1
        push    ax
        call    dosattr
        mov     bl,al
        pop     ax
        mov     es,[r_es]
        mov     di,[r_di]
        mov     [es:di+4],bl
        mov     [es:di+11h],ax
        mov     [es:di+13h],dx
        xor     ax,ax
        mov     [es:di+15h],ax
        mov     [es:di+17h],ax
        mov     [es:di+7],ax
        mov     [es:di+9],ax
        mov     [es:di+0Dh],ax
        mov     word [es:di+0Fh],DOSDATE
        mov     [es:di+1Dh],ax
        dec     ax
        mov     [es:di+19h],ax
        mov     [es:di+1Bh],ax
        mov     byte [es:di+1Fh],0FFh
        test    byte [es:di+3],80h      ; an FCB open keeps DOS's mode
        jnz     .fcb
        mov     al,[omode]
        mov     [es:di+2],al
.fcb:   mov     al,[drv]
        mov     ah,80h
        or      al,40h
        mov     [es:di+5],ax
        mov     ax,[slotn]
        mov     [es:di+0Bh],ax
        add     di,20h
        mov     si,fname
        mov     cx,11
        rep     movsb
        sub     di,20h+11
        test    byte [es:di+3],80h
        jz      .r
        push    ds              ; FCB open: DOS's "set SFT owner" (as
        mov     ds,[sda_seg]    ; PHANTOM does), else the FCB is refused
        mov     ax,120Ch
        int     2Fh
        pop     ds
.r:     ret

allocslot:
        mov     bx,ftab
        xor     ax,ax
.l:     cmp     byte [bx],0
        je      .f
        add     bx,FSZ
        inc     ax
        cmp     ax,NFILE
        jb      .l
        mov     word [errw],4
        stc
        ret
.f:     mov     [slotp],bx
        mov     [slotn],ax
        clc
        ret

; The file slot of the SFT at r_es:r_di -> [slotp], BX; ES:DI = SFT.
sftslot:
        mov     es,[r_es]
        mov     di,[r_di]
        mov     ax,[es:di+0Bh]
        cmp     ax,NFILE
        jae     .bad
        mov     bl,FSZ
        mul     bl
        add     ax,ftab
        mov     bx,ax
        cmp     byte [bx],0
        je      .bad
        mov     [slotp],bx
        clc
        ret
.bad:   mov     word [errw],6
        stc
        ret

; Start a request on the open file in slot BX.
fcbreq: push    cs
        pop     es
        call    setdid
        mov     di,reqbuf+M_AL
        mov     cx,M_FCB-M_AL
        xor     al,al
        rep     stosb
        mov     al,[bx+2]
        or      al,0C0h
        mov     [reqbuf+M_USR],al
        lea     si,[bx+4]
        mov     di,reqbuf+M_FCB
        mov     cx,36
        rep     movsb
        mov     byte [reqbuf+M_FCB+36],0B8h
        ret

; Put the record number DX:AX in the request FCB.
setrec: mov     [reqbuf+M_FCB+F_R0],ax
        mov     [reqbuf+M_FCB+F_R0+2],dl
        ret

; ---------------------------------------------------------------------------
; Close, read, write, seek from end

op_close:
        call    sftslot
        jc      .r
        mov     ax,[es:di]
        or      ax,ax
        jz      .c
        dec     ax
        mov     [es:di],ax
        jnz     .r
.c:     call    fcbreq
        mov     ax,RQ_C16
        call    rpc
        mov     word [errw],0
        mov     bx,[slotp]
        mov     byte [bx],0
.r:     ret

op_read:
        call    sftslot
        jc      .r
        mov     al,[es:di+2]
        and     al,7
        cmp     al,1
        jne     .rd
        mov     word [errw],5
.r:     ret
.rd:    mov     cx,[r_cx]
        mov     ax,[es:di+11h]  ; bytes left = size - position
        mov     dx,[es:di+13h]
        sub     ax,[es:di+15h]
        sbb     dx,[es:di+17h]
        jb      .zero
        or      dx,dx
        jnz     .n
        cmp     ax,cx
        jae     .n
        mov     cx,ax
.n:     mov     [r_cx],cx
        jcxz    .r
        mov     [remain],cx
        mov     ax,[es:di+15h]
        mov     dx,[es:di+17h]
        mov     bl,al
        and     bl,7Fh
        mov     [skip],bl
        call    shr7
        mov     [rec],ax
        mov     [rec+2],dx
        mov     bx,0Ch
        call    sdaes
        mov     ax,[es:bx]
        mov     [xfer],ax
        mov     ax,[es:bx+2]
        mov     [xfer+2],ax
.loop:  mov     cx,[remain]
        jcxz    .done
        mov     ax,MAXRD        ; records in this request
        cmp     cx,MAXRD*128
        jae     .k
        mov     ax,cx
        mov     bl,[skip]
        xor     bh,bh
        add     ax,bx
        add     ax,127
        mov     cl,7
        shr     ax,cl
        cmp     ax,MAXRD
        jbe     .k
        mov     ax,MAXRD
.k:     dec     ax
        push    ax
        mov     bx,[slotp]
        call    fcbreq
        pop     ax
        mov     [reqbuf+M_CH],al
        mov     ax,[rec]
        mov     dx,[rec+2]
        call    setrec
        mov     ax,RQ_C33
        call    rpcsend
        jc      .fail
.rx:    call    rpcrecv
        jc      .fail
        test    byte [rplbuf+M_FCD],FCD_RPREC
        jz      .end
        call    cprec
.end:   test    byte [rplbuf+M_FCD],FCD_CONT
        jnz     .rx
        mov     al,[rplbuf+M_AL]
        or      al,al
        je      .loop
        cmp     al,1            ; end of the file
        je      .done
        mov     word [errw],21h ; a record is locked
        cmp     al,8
        je      .fail
        mov     word [errw],1Eh ; read fault: say the file has no handle on
                                ; the server any more. A short count would
                                ; look like the end of the file.
.fail:  mov     word [r_cx],0
        ret
.done:  mov     ax,[r_cx]
        sub     ax,[remain]
        mov     [r_cx],ax
        mov     es,[r_es]
        mov     di,[r_di]
        add     [es:di+15h],ax
        adc     word [es:di+17h],0
        ret
.zero:  mov     word [r_cx],0
        ret

; Copy the wanted part of the received record to [xfer].
cprec:  mov     cx,[remain]
        jcxz    .r
        mov     al,128
        sub     al,[skip]
        xor     ah,ah
        cmp     cx,ax
        jbe     .c
        mov     cx,ax
.c:     mov     si,rplbuf+M_REC
        mov     al,[skip]
        xor     ah,ah
        add     si,ax
        les     di,[xfer]
        sub     [remain],cx
        add     [xfer],cx
        rep     movsb
        mov     byte [skip],0
        add     word [rec],1
        adc     word [rec+2],0
.r:     ret

op_write:
        call    sftslot
        jc      .r
        mov     al,[es:di+2]
        and     al,7
        jnz     .wr
        mov     word [errw],5
.r:     ret
.wr:    mov     ax,[es:di+11h]
        mov     [osize],ax
        mov     ax,[es:di+13h]
        mov     [osize+2],ax
        mov     ax,[es:di+15h]
        mov     dx,[es:di+17h]
        mov     cx,[r_cx]
        or      cx,cx
        jz      .trunc
        mov     [remain],cx
        mov     bl,al
        and     bl,7Fh
        mov     [skip],bl
        push    ax
        push    dx
        add     ax,cx           ; end of the write
        adc     dx,0
        mov     [wend],ax
        mov     [wend+2],dx
        mov     [nsize],ax      ; new size = max(old size, end)
        mov     [nsize+2],dx
        cmp     dx,[osize+2]
        ja      .big
        jb      .old
        cmp     ax,[osize]
        jae     .big
.old:   mov     ax,[osize]
        mov     [nsize],ax
        mov     ax,[osize+2]
        mov     [nsize+2],ax
.big:   pop     dx
        pop     ax
        call    shr7
        mov     [rec],ax
        mov     [rec+2],dx
        mov     bx,0Ch
        call    sdaes
        mov     ax,[es:bx]
        mov     [xfer],ax
        mov     ax,[es:bx+2]
        mov     [xfer+2],ax
.loop:  mov     cx,[remain]
        or      cx,cx
        jz      .fin
        mov     al,128
        sub     al,[skip]
        xor     ah,ah
        cmp     cx,ax
        jbe     .c
        mov     cx,ax
.c:     mov     [chunk],cx
        cmp     cx,128
        je      .full
        call    oldrec          ; a partial record: start from what is there
        jc      .fail
.full:  mov     di,wbuf
        mov     al,[skip]
        xor     ah,ah
        add     di,ax
        mov     cx,[chunk]
        push    ds
        lds     si,[xfer]
        push    cs
        pop     es
        rep     movsb
        pop     ds
        mov     cx,[chunk]
        add     [xfer],cx
        sub     [remain],cx
        mov     bx,[slotp]
        call    fcbreq
        mov     ax,[rec]
        mov     dx,[rec+2]
        call    setrec
        mov     si,wbuf
        mov     di,reqbuf+M_REC
        mov     cx,64
        rep     movsw
        mov     ax,RQ_C34
        cmp     word [remain],0
        je      .last
        or      al,FCD_CONT     ; more records follow: no reply to this one
.last:  call    rpc
        jc      .fail
        cmp     word [remain],0
        jne     .nx
        or      al,al
        jnz     .full2
.nx:    mov     byte [skip],0
        add     word [rec],1
        adc     word [rec+2],0
        jmp     .loop
.full2: mov     word [r_cx],0
        cmp     al,2            ; disk full: nothing written, no error
        je      .fail
        mov     word [errw],21h ; a record is locked
        cmp     al,8
        je      .fail
        mov     word [errw],1Dh ; write fault
.fail:  ret
.fin:   ; records are whole on the host: set the byte length when this
        ; write touched the file's last record
        mov     ax,[nsize]
        test    al,7Fh
        jz      .upd
        mov     dx,[nsize+2]
        sub     ax,1
        sbb     dx,0
        call    shr7
        mov     bx,ax
        mov     si,dx
        mov     ax,[wend]
        mov     dx,[wend+2]
        sub     ax,1
        sbb     dx,0
        call    shr7
        cmp     ax,bx
        jne     .upd
        cmp     dx,si
        jne     .upd
        mov     ax,[nsize]
        mov     dx,[nsize+2]
        call    setlen
        jc      .fail
.upd:   mov     es,[r_es]
        mov     di,[r_di]
        mov     ax,[wend]
        mov     [es:di+15h],ax
        mov     ax,[wend+2]
        mov     [es:di+17h],ax
        mov     ax,[nsize]
        mov     [es:di+11h],ax
        mov     ax,[nsize+2]
        mov     [es:di+13h],ax
        ret
.trunc: ; writing 0 bytes sets the file length to the position
        push    ax
        push    dx
        call    setlen
        pop     dx
        pop     ax
        jc      .r2
        mov     es,[r_es]
        mov     di,[r_di]
        mov     [es:di+11h],ax
        mov     [es:di+13h],dx
.r2:    ret

; wbuf = record [rec] as it is now (zeros past the end of the file)
oldrec: push    cs
        pop     es
        mov     di,wbuf
        mov     cx,64
        xor     ax,ax
        rep     stosw
        mov     ax,[rec]        ; record start < old size?
        mov     dx,[rec+2]
        mov     cx,7
.sh:    shl     ax,1
        rcl     dx,1
        loop    .sh
        cmp     dx,[osize+2]
        ja      .none
        jb      .rd
        cmp     ax,[osize]
        jae     .none
.rd:    mov     bx,[slotp]
        call    fcbreq
        mov     ax,[rec]
        mov     dx,[rec+2]
        call    setrec
        mov     ax,RQ_C33
        call    rpc
        jc      .r
        or      al,al
        jnz     .none
        mov     si,rplbuf+M_REC
        mov     di,wbuf
        mov     cx,64
        rep     movsw
.none:  clc
.r:     ret

; T48: set the length of the file in slot [slotp] to DX:AX.
setlen: push    ax
        push    dx
        mov     bx,[slotp]
        call    fcbreq
        pop     dx
        pop     ax
        mov     [reqbuf+M_REC],ax
        mov     [reqbuf+M_REC+2],dx
        mov     ax,RQ_T48
        call    rpc
        jc      .r
        or      al,al
        jz      .r
        mov     word [errw],5
        stc
.r:     ret

; Lock (110Ah) and unlock (110Bh) a region of the file.
; DOS 4 and later: BL = 0 lock, 1 unlock, DS:DX -> offset and length (dwords).
; DOS 3.x: CX:DX = offset, SI = high word of the length, low word on the stack.
; TurboDOS/PC locks whole 128-byte records; so do we, to share with it.
op_unlock:
        mov     word [locfn],RQ_T47
        jmp     short lkreg
op_lock:
        mov     word [locfn],RQ_T46
        cmp     word [o_xact],0
        je      lkreg           ; DOS 3.x
        cmp     byte [r_bx],0
        je      lkreg
        mov     word [locfn],RQ_T47
lkreg:  call    sftslot
        jc      .r
        mov     ax,[r_dx]       ; SI:DI = offset, CX:AX = length
        mov     di,ax
        mov     si,[r_cx]
        mov     cx,[r_si]
        mov     ax,[stkw]
        cmp     word [o_xact],0
        je      .got
        mov     es,[r_ds]
        mov     bx,[r_dx]
        mov     di,[es:bx]
        mov     si,[es:bx+2]
        mov     ax,[es:bx+4]
        mov     cx,[es:bx+6]
.got:   mov     dx,ax
        or      dx,cx
        jz      .r              ; no bytes: nothing to do
        add     ax,di           ; CX:AX = end, rounded up
        adc     cx,si
        jc      .top
        add     ax,127
        adc     cx,0
        jnc     .end
.top:   mov     ax,0FFFFh
        mov     cx,ax
.end:   and     al,80h
        and     di,0FF80h
        sub     ax,di
        sbb     cx,si
        push    ax
        push    cx
        push    di
        push    si
        mov     bx,[slotp]
        call    fcbreq
        pop     word [reqbuf+M_REC+2]
        pop     word [reqbuf+M_REC]
        pop     word [reqbuf+M_REC+6]
        pop     word [reqbuf+M_REC+4]
        mov     ax,[locfn]
        call    rpc
        jc      .r
        or      al,al
        jz      .r
        mov     word [errw],21h ; lock violation
.r:     ret

op_seekend:
        mov     es,[r_es]
        mov     di,[r_di]
        mov     ax,[es:di+11h]
        mov     dx,[es:di+13h]
        add     ax,[r_dx]
        adc     dx,[r_cx]
        jns     .p
        xor     ax,ax
        xor     dx,dx
.p:     mov     [es:di+15h],ax
        mov     [es:di+17h],dx
        mov     [r_ax],ax
        mov     [r_dx],dx
        ret

; ---------------------------------------------------------------------------
; Attributes, delete, rename

op_getattr:
        call    pathname
        jc      .r
        mov     si,[nameptr]
        cmp     byte [si],0
        jne     .f
        mov     word [r_ax],10h ; the root
        ret
.f:     call    nowild2
        jc      .r
        cmp     byte [fatfcn],0
        je      .cpm
        push    cs
        pop     es
        mov     si,fname
        mov     di,reqbuf+M_REC
        mov     cx,11
        rep     movsb
        mov     al,6
        xor     dx,dx
        xor     ch,ch
        mov     ah,50h
        call    t41fat
        jc      .r
        or      al,al
        jz      .fok
        mov     word [errw],2
        ret
.fok:   mov     al,[rplbuf+M_REC+13]
        xor     ah,ah
        mov     [r_ax],ax
        mov     ax,[rplbuf+M_REC+14]
        mov     [r_cx],ax
        mov     ax,[rplbuf+M_REC+16]
        mov     [r_dx],ax
        mov     ax,[rplbuf+M_REC+18]
        mov     [r_di],ax
        mov     ax,[rplbuf+M_REC+20]
        mov     [r_bx],ax
        mov     word [errw],0
        ret
.cpm:   mov     al,[ouser]
        mov     bl,0FFh
        xor     ch,ch
        call    t44
        jc      .r
        or      al,al
        jz      .ok
        mov     word [errw],2
        ret
.ok:    mov     si,rplbuf+M_FCB+1
        call    dosattr
        xor     ah,ah
        mov     [r_ax],ax
        call    rlen
        mov     [r_di],ax
        mov     [r_bx],dx
        mov     word [r_cx],0
        mov     word [r_dx],DOSDATE
        call    closerpl
        mov     word [errw],0
.r:     ret

; DOS read-only = t1, hidden or system = f3 (t2, TurboDOS SYS, also reads as
; hidden+system), archive = t3 clear.
op_setattr:
        call    pathname
        jc      .r
        call    nowild2
        jc      .r
        cmp     byte [fatfcn],0
        je      .cpm
        push    cs
        pop     es
        mov     si,fname
        mov     di,reqbuf+M_REC
        mov     cx,11
        rep     movsb
        mov     al,[stkw]
        stosb
        mov     al,6
        mov     dh,1
        xor     ch,ch
        mov     ah,10h
        call    t41fat
        jc      .r
        or      al,al
        jz      .r
        mov     word [errw],5
        cmp     al,2
        jne     .r
        mov     word [errw],2
        ret
.cpm:   mov     al,[ouser]
        mov     bl,0FFh
        xor     ch,ch
        call    t44
        jc      .r
        or      al,al
        jz      .ok
        mov     word [errw],2
.r:     ret
.ok:    call    notdir
        jc      .r
        push    cs
        pop     es
        mov     si,rplbuf+M_FCB+1
        mov     di,fname
        mov     cx,11
        rep     movsb
        call    closerpl
        jc      .r
        mov     si,fname
        and     byte [si+2],7Fh
        mov     cx,4
.cl:    and     byte [si+4],7Fh ; f5-f8: interface bits, f6 = byte count
        inc     si
        loop    .cl
        mov     si,fname
        and     byte [si+8],7Fh
        and     byte [si+9],7Fh
        or      byte [si+10],80h
        mov     al,[stkw]
        test    al,01h
        jz      .h
        or      byte [si+8],80h
.h:     test    al,06h
        jz      .a
        or      byte [si+2],80h
.a:     test    al,20h
        jz      .s
        and     byte [si+10],7Fh
.s:     mov     al,[ouser]
        call    newreq
        mov     ax,RQ_C30
        call    rpc
        jc      .r
        or      al,al
        jz      .r
        mov     word [errw],5
        ret

op_delete:
        call    pathname
        jc      .r
        mov     al,[ouser]
        call    newreq
        mov     ax,RQ_C19
        call    rpc
        jc      .r
        or      al,al
        jz      .r
        mov     word [errw],2
        cmp     byte [wild],0
        jne     .r
        call    exists          ; there but not deleted: read-only or in use
.r:     ret

; errw = 5 if fname is in [ouser], else 2.
exists: mov     al,[ouser]
        xor     bl,bl
        xor     ch,ch
        call    t44
        jc      .r
        or      al,al
        mov     word [errw],2
        jnz     .r
        call    closerpl
        mov     word [errw],5
.r:     stc
        ret

op_rename:
        cmp     byte [fatfcn],0
        je      .cpm
        call    getfn1
        mov     al,[path]
        and     al,0DFh
        sub     al,'A'
        cmp     al,[drv]
        jne     .diff
        push    cs
        pop     es
        mov     si,path+2
        mov     di,reqbuf+M_REC
        mov     cx,63
.cp1:   lodsb
        stosb
        or      al,al
        jz      .p2
        loop    .cp1
        mov     byte [es:di],0
.p2:    mov     bx,[o_fn2]
        mov     di,path
        call    getstr
        mov     al,[path]
        and     al,0DFh
        sub     al,'A'
        cmp     al,[drv]
        jne     .diff
        push    cs
        pop     es
        mov     si,path+2
        mov     di,reqbuf+M_REC+64
        mov     cx,63
.cp2:   lodsb
        stosb
        or      al,al
        jz      .go
        loop    .cp2
        mov     byte [es:di],0
.go:    mov     al,7
        xor     dx,dx
        xor     ch,ch
        mov     ah,10h
        call    t41fat
        jc      .r
        call    nocache
        or      al,al
        jz      .r
        xor     ah,ah
        mov     [errw],ax
        ret
.diff:  mov     word [errw],11h
        ret
.cpm:   call    pathname
        jc      .r
        call    nowild2
        jc      .r
        mov     al,[ouser]
        mov     [u1],al
        push    cs
        pop     es
        mov     si,fname
        mov     di,oname
        mov     cx,11
        rep     movsb
        mov     bx,[o_fn2]
        mov     di,path
        call    getstr
        mov     al,[path]
        and     al,0DFh
        sub     al,'A'
        cmp     al,[drv]
        je      .same
        mov     word [errw],11h ; not the same device
        ret
.same:  mov     si,path
        call    split
        mov     si,path
        mov     di,[lastbs]
        call    resolve
        jc      .r
        mov     ah,[u1]
        mov     [ouser],ah
        cmp     al,ah
        je      .dir
        mov     word [errw],5   ; TurboDOS cannot move a file between users
        ret
.dir:   mov     si,[nameptr]
        mov     di,nname
        call    mkname
        cmp     byte [wild],0
        jne     .bad
        push    cs
        pop     es
        mov     si,oname
        mov     di,fname
        mov     cx,11
        rep     movsb
        mov     al,[ouser]
        call    newreq
        mov     al,[reqbuf+M_FCB]
        mov     [reqbuf+M_FCB+16],al
        mov     si,nname
        mov     di,reqbuf+M_FCB+17
        mov     cx,11
        rep     movsb
        mov     ax,RQ_C23
        call    rpc
        jc      .r
        call    nocache
        or      al,al
        jz      .r
        call    exists
.r:     ret
.bad:   mov     word [errw],2
        ret

; ---------------------------------------------------------------------------
; MKDIR, RMDIR (as TurboDOS/PC does them)

op_mkdir:
        cmp     byte [fatfcn],0
        je      .cpm
        call    getfn1
        push    cs
        pop     es
        mov     si,path+2
        mov     di,reqbuf+M_REC
        mov     cx,127
.cp:    lodsb
        stosb
        or      al,al
        jz      .go
        loop    .cp
        mov     byte [es:di],0
.go:    mov     al,3
        xor     dx,dx
        xor     ch,ch
        mov     ah,10h
        call    t41fat
        jc      .r
        or      al,al
        jz      .r
        xor     ah,ah
        mov     [errw],ax
        ret
.cpm:   call    pathname
        jc      .r
        call    nowild
        jc      .r
        mov     si,fname
        cmp     byte [si],' '
        je      .bad
        cmp     byte [si],'.'
        je      .bad
        push    cs
        pop     es
        mov     di,nname
        mov     cx,11
        rep     movsb
        mov     al,[ouser]      ; the name must be free
        xor     bl,bl
        xor     ch,ch
        call    t44
        jc      .r
        or      al,al
        jnz     .free
        call    closerpl
.bad:   mov     word [errw],5
.r:     ret
.free:  mov     byte [nuser],0  ; a user number with no "." entry
.u:     inc     byte [nuser]
        cmp     byte [nuser],32
        jae     .bad
        mov     al,[nuser]
        cmp     al,[root_usr]
        je      .u
        mov     ax,1
        call    dotname
        mov     al,[nuser]
        xor     bl,bl
        xor     ch,ch
        call    t44
        jc      .r
        or      al,al
        jnz     .got
        call    closerpl
        jmp     .u
.got:   mov     si,nname
        mov     di,fname
        mov     cx,11
        rep     movsb
        mov     al,[ouser]
        mov     ah,[nuser]
        call    mkent
        jc      .r
        mov     ax,1
        call    dotname
        mov     al,[nuser]
        mov     ah,al
        call    mkent
        jc      .r
        mov     ax,2
        call    dotname
        mov     al,[nuser]
        mov     ah,[ouser]
        call    mkent
        ret

; fname = "." (AX=1) or ".." (AX=2)
dotname:
        push    cs
        pop     es
        mov     di,fname
        push    ax
        mov     cx,11
        mov     al,' '
        rep     stosb
        pop     cx
        mov     di,fname
        mov     al,'.'
        rep     stosb
        ret

; Make directory entry fname in user AL pointing at user AH.
mkent:  mov     [mku],al
        mov     [mkt],ah
        mov     ch,0CCh
        call    t45
        jc      .r
        or      al,al
        jz      .ok
        mov     word [errw],5
        stc
.r:     ret
.ok:    call    closerpl
        jc      .r
        mov     al,[mku]
        call    newreq
        or      byte [reqbuf+M_FCB+2],80h       ; f2: directory
        or      byte [reqbuf+M_FCB+6],80h       ; f6: set the byte count
        or      byte [reqbuf+M_FCB+9],80h       ; t1: read-only
        mov     al,[mkt]
        mov     [reqbuf+M_FCB+F_CR],al
        mov     ax,RQ_C30
        call    rpc
        jc      .r
        or      al,al
        jz      .r
        mov     word [errw],5
        stc
        ret

op_rmdir:
        cmp     byte [fatfcn],0
        je      .cpm
        call    getfn1
        mov     bx,[o_cds]
        call    sdaes
        les     di,[es:bx]
        mov     si,path
.fcmp:  lodsb
        mov     ah,[es:di]
        inc     di
        cmp     al,ah
        jne     .fgo
        or      al,al
        jnz     .fcmp
        mov     word [errw],10h
        ret
.fgo:   push    cs
        pop     es
        mov     si,path+2
        mov     di,reqbuf+M_REC
        mov     cx,127
.fcp:   lodsb
        stosb
        or      al,al
        jz      .fgo2
        loop    .fcp
        mov     byte [es:di],0
.fgo2:  mov     al,4
        xor     dx,dx
        xor     ch,ch
        mov     ah,10h
        call    t41fat
        jc      .r
        call    nocache
        or      al,al
        jz      .r
        xor     ah,ah
        mov     [errw],ax
        ret
.cpm:   call    pathname
        jc      .r
        call    nowild
        jc      .r
        mov     bx,[o_cds]      ; not the current directory
        call    sdaes
        les     di,[es:bx]
        mov     si,path
.cmp:   lodsb
        mov     ah,[es:di]
        inc     di
        cmp     al,ah
        jne     .find
        or      al,al
        jnz     .cmp
        mov     word [errw],10h
        ret
.find:  push    cs
        pop     es
        mov     si,fname
        mov     di,nname
        mov     cx,11
        rep     movsb
        mov     al,[ouser]
        mov     bl,1
        xor     ch,ch
        call    t44
        jc      .r
        or      al,al
        jnz     .nf
        mov     al,[rplbuf+M_FCB+2]
        mov     ah,[rplbuf+M_FCB+F_CR]
        and     ah,1Fh
        mov     [nuser],ah
        push    ax
        call    closerpl
        pop     ax
        test    al,80h
        jnz     .dir
.nf:    mov     word [errw],3
.r:     ret
.dir:   push    cs
        pop     es
        mov     di,fname        ; empty apart from "." and ".."?
        mov     cx,11
        mov     al,'?'
        rep     stosb
        mov     al,[nuser]
        call    newreq
        mov     ax,RQ_C17
        mov     word [live],0
.s:     call    rpc
        jc      .r
        cmp     al,3
        ja      .empty
        mov     bl,al
        xor     bh,bh
        mov     cl,5
        shl     bx,cl
        mov     al,[rplbuf+M_REC+1+bx]
        and     al,7Fh
        cmp     al,'.'
        jne     .full
        mov     ax,RQ_C18
        jmp     .s
.full:  mov     word [errw],5
        ret
.empty: mov     ax,1
        call    dotname
        mov     al,[nuser]
        call    rment
        jc      .r
        mov     ax,2
        call    dotname
        mov     al,[nuser]
        call    rment
        jc      .r
        mov     si,nname
        mov     di,fname
        mov     cx,11
        rep     movsb
        mov     al,[ouser]
        call    rment
        call    nocache
        ret

; Remove directory entry fname from user AL: clear its attributes, delete.
rment:  mov     [mku],al
        call    newreq
        mov     ax,RQ_C30
        call    rpc
        jc      .r
        mov     al,[mku]
        call    newreq
        mov     ax,RQ_C19
        call    rpc
        jc      .r
        or      al,al
        jz      .r
        mov     word [errw],5
        stc
.r:     ret

; ---------------------------------------------------------------------------
; Paths

; path = SDA file name 1
getfn1: mov     bx,[o_fn1]
        mov     di,path
        ; fall through
; Copy the string at SDA offset BX to DS:DI (128 bytes at most).
getstr: push    ds
        mov     si,bx
        add     si,[sda_off]
        mov     ds,[sda_seg]
        push    cs
        pop     es
        mov     cx,127
.l:     lodsb
        stosb
        or      al,al
        jz      .e
        loop    .l
        mov     byte [es:di],0
.e:     pop     ds
        ret

; ES:BX = SDA + BX
sdaes:  mov     es,[sda_seg]
        add     bx,[sda_off]
        ret

; DI = the 0 at the end of the string at SI
strend: mov     di,si
.l:     cmp     byte [di],0
        je      .r
        inc     di
        jmp     .l
.r:     ret

; [lastbs] = the last '\' in the string at SI, [nameptr] = the name after it
split:  mov     bx,si
.l:     lodsb
        or      al,al
        jz      .e
        cmp     al,'\'
        jne     .l
        lea     bx,[si-1]
        jmp     .l
.e:     mov     [lastbs],bx
        inc     bx
        mov     [nameptr],bx
        ret

; FN1 -> [ouser] = user of its directory, fname = its last name, [wild].
pathname:
        call    getfn1
        mov     si,path
        call    split
        mov     si,path
        mov     di,[lastbs]
        call    resolve
        jc      .r
        mov     [ouser],al
        mov     si,[nameptr]
        mov     di,fname
        call    mkname
        clc
.r:     ret

nowild: cmp     byte [wild],0
        je      .r
        mov     word [errw],3
        stc
.r:     ret

nowild2:
        cmp     byte [wild],0
        je      .r
        mov     word [errw],2
        stc
.r:     ret

nocache:
        mov     word [clen],0FFFFh
        ret

; The user number of the directory SI..DI ("X:" or "X:\A\B", DI = end).
; AL = user; CF and errw = 3 if it is not a directory.
resolve:
        mov     cx,di
        sub     cx,si
        cmp     cx,[clen]
        jne     .walk
        push    si
        push    di
        mov     di,cdir
        push    cs
        pop     es
        repe    cmpsb
        pop     di
        pop     si
        jne     .walk
        mov     al,[cuser]
        clc
        ret
.walk:  cmp     byte [fatfcn],0
        je      .cpmwalk
        mov     [rs_beg],si
        mov     [rs_end],di
        push    cs
        pop     es
        mov     cx,di
        sub     cx,si
        cmp     cx,2
        ja      .fsub
        mov     word [reqbuf+M_REC],005Ch       ; "\"
        jmp     short .fgo
.fsub:  add     si,2
        sub     cx,2
        cmp     cx,127
        jbe     .fcpy
        mov     cx,127
.fcpy:  mov     di,reqbuf+M_REC
        rep     movsb
        mov     byte [es:di],0
.fgo:   xor     al,al           ; BL=0 CHDIR
        xor     dx,dx
        xor     ch,ch
        mov     ah,10h
        call    t41fat
        jc      .r
        or      al,al
        jnz     .nf
        mov     byte [cur_u],0
        jmp     .done
.cpmwalk:
        mov     [rs_beg],si
        mov     [rs_end],di
        mov     al,[root_usr]
        mov     [cur_u],al
        add     si,2
.next:  cmp     si,[rs_end]
        jae     .done
        cmp     byte [si],'\'
        jne     .comp
        inc     si
        jmp     .next
.comp:  mov     di,fname
        call    mkname
        push    si
        mov     al,[cur_u]
        mov     bl,1
        xor     ch,ch
        call    t44
        pop     si
        jc      .r
        or      al,al
        jnz     .nf
        mov     al,[rplbuf+M_FCB+2]
        mov     ah,[rplbuf+M_FCB+F_CR]
        push    si
        push    ax
        call    closerpl
        pop     ax
        pop     si
        mov     word [errw],0
        test    al,80h
        jz      .nf
        and     ah,1Fh
        mov     [cur_u],ah
        jmp     .next
.done:
%ifdef CKTSMP
        jmp     short .nc       ; the master doesn't tell us when tdfsd has
%endif                          ; restarted and forgotten the directory
        mov     si,[rs_beg]
        mov     cx,[rs_end]
        sub     cx,si
        cmp     cx,CDIRMAX
        ja      .long
        mov     [clen],cx
        mov     di,cdir
        push    cs
        pop     es
        rep     movsb
        mov     al,[cur_u]
        mov     [cuser],al
.nc:    mov     al,[cur_u]
        clc
.r:     ret
.long:  mov     word [clen],0FFFFh
        jmp     .nc
.nf:    mov     word [errw],3
        stc
        ret

; The name at SI (up to 0 or '\') as an 11-byte FCB name at DI; '*' and '?'
; become '?' and set [wild]. SI ends on the 0 or '\'.
mkname: push    cs
        pop     es
        mov     bx,di
        push    di
        mov     cx,11
        mov     al,' '
        rep     stosb
        pop     di
        mov     byte [wild],0
        cmp     byte [si],'.'
        jne     .base
        mov     byte [bx],'.'   ; "." and ".."
        inc     si
        cmp     byte [si],'.'
        jne     .skip
        mov     byte [bx+1],'.'
        inc     si
        jmp     short .skip
.base:  mov     cx,8
        call    field
        cmp     byte [si],'.'
        jne     .skip
        inc     si
        lea     di,[bx+8]
        mov     cx,3
        call    field
.skip:  mov     al,[si]
        or      al,al
        jz      .r
        cmp     al,'\'
        je      .r
        inc     si
        jmp     .skip
.r:     ret

field:  mov     al,[si]
        or      al,al
        jz      .r
        cmp     al,'\'
        je      .r
        cmp     al,'.'
        je      .r
        inc     si
        cmp     al,'*'
        je      .star
        cmp     al,'?'
        jne     .st
        mov     byte [wild],1
.st:    jcxz    field
        cmp     al,'a'
        jb      .up
        cmp     al,'z'
        ja      .up
        sub     al,20h
.up:    stosb
        dec     cx
        jmp     field
.star:  mov     byte [wild],1
        mov     al,'?'
        rep     stosb
        jmp     field
.r:     ret

; DOS attributes (AL) of the TurboDOS name at SI (attribute bits in bit 7)
dosattr:
        xor     al,al
        test    byte [si+9],80h ; t2: SYS
        jnz     .hs
        test    byte [si+2],80h ; f3: hidden
        jz      .d
.hs:    mov     al,06h
.d:     test    byte [si+1],80h ; f2: directory
        jz      .f
        or      al,10h
        ret
.f:     test    byte [si+8],80h ; t1: read-only
        jz      .a
        or      al,01h
.a:     test    byte [si+10],80h        ; t3: archived
        jnz     .r
        or      al,20h
.r:     ret

; DX:AX >>= 7
shr7:   mov     cx,7
.l:     shr     dx,1
        rcr     ax,1
        loop    .l
        ret

; ---------------------------------------------------------------------------
; Messages

; Set reqbuf+M_DID from drvnod[drv] (or srv_node if 0), and M_SID/M_OID from my_node.
setdid: push    bx
        mov     ax,[my_node]
        mov     [reqbuf+M_SID],ax
        mov     [reqbuf+M_OID],ax
        mov     bl,[drv]
        xor     bh,bh
        shl     bx,1
        mov     ax,[drvnod+bx]
        or      ax,ax
        jnz     .s
        mov     ax,[srv_node]
.s:     mov     [reqbuf+M_DID],ax
        pop     bx
        ret

; Start a request: clear the body, FCB = drive and fname, user AL.
newreq: push    cs
        pop     es
        push    ax
        call    setdid
        mov     di,reqbuf+M_AL
        mov     cx,M_REC-M_AL
        xor     al,al
        rep     stosb
        pop     ax
        or      al,0C0h
        mov     [reqbuf+M_USR],al
        mov     al,[tdrv]
        inc     al
        mov     [reqbuf+M_FCB],al
        mov     si,fname
        mov     di,reqbuf+M_FCB+1
        mov     cx,11
        rep     movsb
        mov     byte [reqbuf+M_FCB+36],0B8h
        ret

; Check if current [drv] is a native FAT drive; sets [fatfcn] (0=CP/M, >0=T41
; base). CF and errw if the server did not answer.
chkfat: mov     bl,[drv]
        xor     bh,bh
        mov     al,[drvfat+bx]
        cmp     al,0FFh
        je      .probe
        mov     [fatfcn],al
        clc
        ret
.probe: mov     byte [fatfcn],0
        push    cs
        pop     es
        call    setdid
        mov     di,reqbuf+M_AL
        mov     cx,M_REC-M_AL
        xor     al,al
        rep     stosb
        mov     byte [reqbuf+M_USR],0E0h
        mov     si,mod_fat
        mov     di,reqbuf+M_REC
        mov     cx,8
        rep     movsb
        mov     ax,RQ_T41
        call    rpc
        jc      .r
        or      al,al
        jz      .no
        mov     [fatfcn],al
        mov     al,2            ; BL+2: probe drive
        xor     dx,dx
        xor     ch,ch
        xor     ah,ah
        call    t41fat
        jc      .r
        or      al,al
        jnz     .no
        mov     al,[fatfcn]
        jmp     short .save
.no:    xor     al,al
.save:  mov     bl,[drv]
        xor     bh,bh
        mov     [drvfat+bx],al
        mov     [fatfcn],al
        mov     word [errw],0
        clc
.r:     ret

; T41 FATDIR call: AL=subfn offset, DH=dh, CH=ch, AH=FCD. Returns AL=reply AL.
t41fat: push    ax
        push    dx
        push    cx
        push    cs
        pop     es
        call    setdid
        mov     di,reqbuf+M_AL
        mov     cx,M_FCB-M_AL
        xor     al,al
        rep     stosb
        mov     byte [reqbuf+M_USR],0E0h
        pop     cx
        pop     dx
        pop     bx              ; BL=subfn, BH=FCD
        or      bh,08h          ; always include FCB pad so RECPTR = M_REC
        add     bl,[fatfcn]
        mov     [reqbuf+M_BL],bl
        mov     al,[tdrv]
        mov     [reqbuf+M_DL],al
        mov     [reqbuf+M_DH],dh
        mov     [reqbuf+M_CH],ch
        mov     al,bh
        mov     ah,0A9h         ; T-41
        jmp     rpc

; T44 open fname in user AL; BL = what CR returns, CH = sharing.
t44:    push    bx
        push    cx
        call    newreq
        pop     cx
        pop     bx
        mov     [reqbuf+M_BL],bl
        mov     [reqbuf+M_CH],ch
        mov     ax,RQ_T44
        jmp     rpc

; T45 make fname in user AL, CH = sharing.
t45:    push    cx
        call    newreq
        pop     cx
        mov     [reqbuf+M_CH],ch
        mov     ax,RQ_T45
        jmp     rpc

; Close the file of the last reply (C16 with its FCB).
closerpl:
        push    cs
        pop     es
        mov     si,rplbuf+M_FCB
        mov     di,reqbuf+M_FCB
        mov     cx,36
        rep     movsb
        mov     ax,RQ_C16
        jmp     rpc

; DX:AX = the 32-bit length a T44 with BL=FF put in CR, R0-R2
rlen:   mov     ax,[rplbuf+M_FCB+F_CR]
        mov     dx,[rplbuf+M_FCB+F_CR+2]
        ret

; Send reqbuf (AH = function, bit 7 = T-function; AL = format code) and
; wait for the reply unless it is a continuation. AL = reply AL.
; CF and errw on a link failure.
rpc:    call    rpcsend
        jc      rpcr
        test    byte [reqbuf+M_FCD],FCD_CONT
        jnz     rpcr
rpcrecv:
        mov     word [uoff],rplbuf
        mov     [useg],cs
        mov     byte [rplbuf],0FFh
        call    receive
        or      al,al
        jnz     rpcf
%ifndef CKTSMP
        cmp     byte [rplbuf+M_AL],0FFh
        jne     rpcok
        mov     ax,[reqbuf+M_DID]
        cmp     ax,[lostnod]
        je      rpcask
rpcok:
%endif
        mov     al,[rplbuf+M_AL]
        clc
rpcr:   ret
%ifndef CKTSMP
; tdfsd answers FFh itself for a server that has gone, which also means "not
; found", and DOS 3.31's COPY takes a failed read for the end of the file. So
; after UNREACH ask the server something that it always answers: T10, date and
; time. Without the server BX comes back as it was.
rpcask: mov     si,reqbuf
        mov     di,askbuf
        mov     cx,13h
        rep     movsb
        mov     byte [askbuf+M_LEN],13h
        mov     byte [askbuf+M_FCD],0
        mov     byte [askbuf+M_CL],10
        mov     word [askbuf+M_BL],0FFFFh
        or      byte [askbuf+M_USR],20h
        mov     word [uoff],askbuf
        call    send
        or      al,al
        jnz     rpcf
        mov     byte [askbuf],13h
        call    receive
        or      al,al
        jnz     rpcf
        cmp     word [askbuf+M_BL],0FFFFh
        je      rpcf
        mov     word [lostnod],0        ; it is back: FFh was its own answer
        jmp     rpcok
%endif
rpcf:
%ifndef CKTSMP
        mov     al,[reqtag]             ; a late reply does not fit any more
        add     al,4
        and     al,1Ch
        mov     [reqtag],al
%endif
        mov     word [clen],0FFFFh      ; our session is gone, and with it the
        mov     word [live],0           ; directory and the search
        mov     word [errw],15h ; not ready
        stc
        ret

rpcsend:
        push    ax
%ifndef CKTSMP
        call    waithello       ; it may give us another node
        mov     ax,[srvboot]    ; another tdfsd than last time?
        cmp     ax,[lastsrv]
        jne     .new
        mov     ax,[srvboot+2]
        cmp     ax,[lastsrv+2]
        je      .same
.new:   mov     ax,[srvboot]
        mov     [lastsrv],ax
        mov     ax,[srvboot+2]
        mov     [lastsrv+2],ax
        cmp     word [clen],0FFFFh
        je      .same
        pop     ax              ; it doesn't know the directory that this call
        jmp     rpcf            ; found in our cache: start the call again
.same:
%endif
        mov     ax,[my_node]
        mov     [reqbuf+M_SID],ax
        mov     [reqbuf+M_OID],ax
        pop     ax
        mov     [reqbuf+M_FCD],al
        mov     al,ah
        and     al,7Fh
        mov     [reqbuf+M_CL],al
        and     byte [reqbuf+M_USR],0DFh
        test    ah,80h
        jz      .c
        or      byte [reqbuf+M_USR],20h
.c:     mov     al,[reqbuf+M_FCD]
        mov     ah,13h
        test    al,FCD_RQFCB
        jz      .a
        add     ah,25h
.a:     test    al,FCD_RQREC
        jz      .b
        add     ah,80h
.b:     mov     [reqbuf+M_LEN],ah
        mov     word [uoff],reqbuf
        mov     [useg],cs
        call    send
        or      al,al
        jnz     rpcf
        clc
        ret

%include "tdfn.inc"
%ifdef CKTSMP
%include "cktlink.inc"
%else
%define FAILRST
%include "link.inc"
%endif

; ---------------------------------------------------------------------------
; Resident data

; SDA offsets: DOS 3.1-3.3 here, DOS 4+ and FreeDOS copied over at start
o_dta   dw      0Ch             ; the transfer address
o_fn1   dw      092h
o_fn2   dw      112h
o_found dw      1A7h
o_sattr dw      23Ah
o_mode  dw      23Bh
o_cds   dw      26Ch
o_xact  dw      0               ; extended open: DOS 4+ only
o_xmode dw      0
OFFSETS equ     ($-o_fn1)/2

sda:
sda_off dw      0
sda_seg dw      0
drvmap  times 26 db 0FFh        ; DOS drive -> tdfsd drive (FF = not ours)
drvnod  times 26 dw 0           ; DOS drive -> server node (0 = srv_node)
drvfat  times 26 db 0FFh        ; DOS drive -> FATDIR T41 base (FF=unknown, 0=CP/M)
fatfcn  db      0
mod_fat db      'FATDIR  '
busy    db      0               ; 1 = in a call, 2 = and DOS asks Abort, Retry
body    dw      0
opnum   dw      0               ; the call: 2 * AL
again   db      0               ; 1 = tried a second time
lostip  dw      0
lastsrv dw      0,0             ; boot id of the tdfsd of the last request
%ifndef CKTSMP
askbuf  times 13h db 0
%endif
fdos    db      0               ; 1 = FreeDOS
ans24   db      0
old24   dd      0
a_bx    dw      0,0,0           ; BX, CX, DX as DOS passed them
drv     db      0
tdrv    db      0
r_ax    dw      0
r_bx    dw      0
r_cx    dw      0
r_dx    dw      0
r_si    dw      0
r_di    dw      0
r_bp    dw      0
r_ds    dw      0
r_es    dw      0
stkw    dw      0
oldss   dw      0
oldsp   dw      0
errw    dw      0
lastbs  dw      0
nameptr dw      0
wild    db      0
ouser   db      0
omode   db      0
xact    db      0
u1      db      0
nuser   db      0
mku     db      0
mkt     db      0
cur_u   db      0
rs_beg  dw      0
rs_end  dw      0
clen    dw      0FFFFh
cuser   db      0
sattr   db      0
suser   db      0
smode   db      0
skipn   dw      0
srchid  dw      0
live    dw      0
sdbp    dd      0
entp    dw      0
eattr   db      0
slotp   dw      0
slotn   dw      0
remain  dw      0
skip    db      0
chunk   dw      0
rec     dw      0,0
xfer    dd      0
osize   dw      0,0
nsize   dw      0,0
wend    dw      0,0
locfn   dw      0

%ifndef CKTSMP
%include "linkdata.inc"
%endif

fname   times 11 db ' '
oname   times 11 db ' '
nname   times 11 db ' '
path    times 128 db 0
cdir    times CDIRMAX db 0
reqbuf  times 184 db 0
rplbuf  times 256 db 0
wbuf    times 128 db 0
pbuf    times 128 db 0          ; characters to print
pfcb    times 36 db 0           ; the spool file
sfcb    times 36 db 0           ; the FCB of the last C17
ftab    times NFILE*FSZ db 0
        align   2
stack   times STKSZ db 0
stktop:

resend:

; ---------------------------------------------------------------------------
; Installation (not resident)

o_v4    dw      09Eh, 11Eh, 1B3h, 24Dh, 24Eh, 282h, 2DDh, 2E1h

install:
        cld
        mov     dx,msg_ban
        call    puts
        mov     ah,30h
        int     21h
        cmp     bh,0FDh
        jne     .msdos
        inc     byte [fdos]
.msdos: cmp     al,3
        jb      .badver
        ja      .v4
        cmp     ah,10
        jb      .badver
        jmp     short .ver
.v4:    mov     si,o_v4
        mov     di,o_fn1
        mov     cx,OFFSETS
        rep     movsw
        mov     word [cdssz],88
.ver:   push    ds
        mov     ax,5D06h        ; swappable data area
        int     21h
        mov     ax,ds
        pop     ds
        jc      .badver
        mov     [sda_off],si
        mov     [sda_seg],ax
        mov     ah,52h          ; list of lists: CDS, LASTDRIVE
        int     21h
        mov     ax,[es:bx+16h]
        mov     [cdsp],ax
        mov     ax,[es:bx+18h]
        mov     [cdsp+2],ax
        mov     al,[es:bx+21h]
        mov     [lastdrv],al
        call    args
        jc      .usage
        call    chkdrv
        jc      .exit
        call    linkup
        jc      .exit
        ; the reply header: from us to tdfsd, session = our address
        mov     ax,[srv_node]
        mov     [reqbuf+M_DID],ax
        mov     ax,[my_node]
        mov     [reqbuf+M_SID],ax
        mov     [reqbuf+M_OID],ax
%ifndef CKTSMP                  ; there it would close the image that DOS
        cmp     byte [hellook],0        ; runs from
        je      .hook
        mov     byte [reqbuf+M_PID],0FFh        ; T0: forget our old files
        xor     al,al
        call    newreq
        mov     ax,RQ_T0
        call    rpc
        mov     byte [reqbuf+M_PID],0
%endif
.hook:  mov     ax,352Fh
        int     21h
        mov     [old2f],bx
        mov     [old2f+2],es
        mov     dx,int2f
        mov     ax,252Fh
        int     21h
        mov     ax,3521h
        int     21h
        mov     [old21],bx
        mov     [old21+2],es
        mov     dx,int21
        mov     ax,2521h
        int     21h
        mov     si,drvmap-1     ; spool files go to our first drive
.spd:   inc     si
        cmp     byte [si],0FFh
        je      .spd
        sub     si,drvmap
        mov     ax,si
        mov     [spdrv],al
%ifdef CKTSMP
        call    ckthook
%endif
        call    setcds
        mov     es,[2Ch]        ; free the environment
        mov     ah,49h
        int     21h
        mov     dx,(resend-start+100h+15)/16
        mov     ax,3100h
        int     21h
.badver:
        mov     dx,msg_ver
        jmp     short .msg
.usage: mov     dx,msg_use
.msg:   call    puts
.exit:  mov     ax,4C01h
        int     21h

; Command line: [/N:HHHH] X:=[HHHH:]Y[:] pairs. None = F:=A ... M:=H.
args:   mov     si,81h
.n:     lodsb
        cmp     al,13
        je      .end
        cmp     al,' '
        jbe     .n
        cmp     al,'/'
        jne     .drv
        lodsb
        call    upper
        cmp     al,'N'
        jne     .bad
        lodsb
        cmp     al,':'
        jne     .bad
        call    gethex
        jc      .bad
        mov     [srv_node],dx
        jmp     .n
.drv:   call    upper
        sub     al,'A'
        cmp     al,26
        jae     .bad
        mov     bl,al
        xor     bh,bh
        lodsb
        cmp     al,':'
        jne     .bad
        lodsb
        cmp     al,'='
        jne     .bad
        ; Check if HHHH:Y or Y
        push    si
        call    gethex
        jc      .nohex
        cmp     byte [si],':'
        jne     .nohex
        cmp     byte [si+1],' ' ; "A:" and nothing more is a drive letter
        jbe     .nohex          ; that happens to be a hex digit
        inc     si
        add     sp,2
        push    bx
        shl     bx,1
        mov     [drvnod+bx],dx
        pop     bx
        lodsb
        jmp     short .ydrv
.nohex: pop     si
        lodsb
.ydrv:  call    upper
        sub     al,'A'
        cmp     al,16
        jae     .bad
        mov     [drvmap+bx],al
        inc     byte [nmaps]
        cmp     byte [si],':'
        jne     .n
        inc     si
        jmp     .n
.end:   cmp     byte [nmaps],0
        jne     .ok
        mov     bx,5
        xor     al,al
.d:     mov     [drvmap+bx],al
        inc     bx
        inc     al
        cmp     al,8
        jb      .d
.ok:    clc
        ret
.bad:   stc
        ret

; Parse 1-4 hex digits at DS:SI -> DX, CF=1 if none.
gethex: xor     dx,dx
        xor     cx,cx
.l:     mov     al,[si]
        call    upper
        cmp     al,'0'
        jb      .done
        cmp     al,'9'
        jbe     .dig
        cmp     al,'A'
        jb      .done
        cmp     al,'F'
        ja      .done
        sub     al,'A'-10
        jmp     short .add
.dig:   sub     al,'0'
.add:   shl     dx,1
        shl     dx,1
        shl     dx,1
        shl     dx,1
        or      dl,al
        inc     si
        inc     cx
        cmp     cx,4
        jb      .l
.done:  or      cx,cx
        jz      .err
        clc
        ret
.err:   stc
        ret

upper:  cmp     al,'a'
        jb      .r
        cmp     al,'z'
        ja      .r
        sub     al,20h
.r:     ret

; ES:DI = CDS entry of drive BX
cdsent: mov     ax,[cdssz]
        mul     bx
        les     di,[cdsp]
        add     di,ax
        ret

; Drop drives past LASTDRIVE or already in use. CF if none is left.
chkdrv: xor     bx,bx
        mov     byte [nmaps],0
.c:     cmp     byte [drvmap+bx],0FFh
        je      .n
        mov     dx,msg_last
        cmp     bl,[lastdrv]
        jae     .drop
        call    cdsent
        mov     dx,msg_used
%ifdef CKTSMP
        or      bl,bl           ; A: may take the place of the boot image
        jz      .keep
%endif
        test    word [es:di+43h],0C000h
        jz      .keep
.drop:  mov     byte [drvmap+bx],0FFh
        push    dx
        mov     al,bl
        add     al,'A'
        call    putc
        pop     dx
        call    puts
        jmp     short .n
.keep:  inc     byte [nmaps]
.n:     inc     bx
        cmp     bx,26
        jb      .c
        cmp     byte [nmaps],0
        jne     .r
        mov     dx,msg_none
        call    puts
        stc
.r:     ret

; Mark our drives as network drives and list them.
setcds: xor     bx,bx
.c:     mov     al,[drvmap+bx]
        cmp     al,0FFh
        je      .n
        push    ax
        call    cdsent
        mov     al,bl
        add     al,'A'
        mov     ah,':'
        mov     [es:di],ax
        mov     word [es:di+2],'\'
        mov     word [es:di+43h],0C000h
        xor     ax,ax
        mov     [es:di+45h],ax
        mov     [es:di+47h],ax
        mov     [es:di+49h],ax
        mov     [es:di+4Bh],ax
        mov     [es:di+4Dh],ax
        mov     word [es:di+4Fh],2
        mov     al,bl
        add     al,'A'
        mov     [msg_map],al
        pop     ax
        add     al,'A'
        mov     [msg_map+5],al
        mov     dx,msg_map
        call    puts
.n:     inc     bx
        cmp     bx,26
        jb      .c
        ret

%ifdef CKTSMP
%include "cktinst.inc"
%else
; Find the packet driver, take EtherType 88B5, say HELLO to tdfsd.
linkup: call    findpd
        jnc     .pd
        mov     dx,msg_nopd
        jmp     .fail
.pd:    mov     dx,msg_pd
        call    puts
        mov     al,[pktint]
        call    puthex
        mov     ax,0201h        ; access_type: class 1, any type, number 0
        mov     bx,0FFFFh
        xor     dl,dl
        mov     si,ethtype
        mov     cx,2
        push    cs
        pop     es
        mov     di,upcall
        call    pktdrv
        jnc     .h
        mov     dx,msg_noacc
        jmp     .fail
.h:     mov     [handle],ax
        mov     ah,6            ; get_address
        mov     bx,[handle]
        push    cs
        pop     es
        mov     di,mymac
        mov     cx,6
        call    pktdrv
        jnc     .a
        mov     ah,3            ; release_type
        mov     bx,[handle]
        call    pktdrv
        mov     dx,msg_noaddr
        jmp     .fail
.a:     mov     dx,msg_mac
        call    puts
        mov     si,mymac
        call    putmac
        mov     si,cfg_srv
        mov     cx,6
        xor     al,al
.s:     or      al,[si]
        inc     si
        loop    .s
        or      al,al
        jz      .ns
        mov     si,cfg_srv
        mov     di,srvmac
        push    cs
        pop     es
        mov     cx,6
        rep     movsb
        mov     byte [srvknown],1
.ns:    call    newboot
        mov     byte [alive],1
        call    tick
        mov     [t0],ax
.w:     sti
        call    service
        cmp     byte [hellook],0
        jne     .up
        call    tick
        sub     ax,[t0]
        cmp     ax,T_INIT
        jb      .w
        mov     dx,msg_noans
        call    puts
        clc
        ret
.up:    mov     dx,msg_srv
        call    puts
        mov     si,srvmac
        call    putmac
        mov     dx,msg_crlf
        call    puts
        clc
        ret
.fail:  call    puts
        stc
        ret
%endif

cdssz   dw      81
cdsp    dd      0
lastdrv db      0
nmaps   db      0

msg_ban    db  'TPCRDR 1.0 tdfsd drives through the DOS network redirector',13,10,'$'
msg_ver    db  'TPCRDR: needs DOS 3.1 or later',13,10,'$'
msg_use    db  'Usage: TPCRDR [X:=Y ...]  DOS drive X = tdfsd drive Y',13,10
           db  '       (default F:=A G:=B ... M:=H)',13,10,'$'
msg_last   db  ': is past LASTDRIVE (set LASTDRIVE=Z in CONFIG.SYS)',13,10,'$'
msg_used   db  ': is already in use',13,10,'$'
msg_none   db  'TPCRDR: no drives to attach, not installed',13,10,'$'
msg_map    db  'X: = A',13,10,'$'
msg_pd     db  'Packet driver at INT $'
msg_mac    db  'h, address $'
msg_srv    db  13,10,'tdfsd at $'
msg_crlf   db  13,10,'$'
msg_nopd   db  'TPCRDR: no packet driver found',13,10,'$'
msg_noacc  db  13,10,'TPCRDR: packet driver refused EtherType 88B5',13,10,'$'
msg_noaddr db  13,10,'TPCRDR: cannot read the Ethernet address',13,10,'$'
msg_noans  db  13,10,'TPCRDR: tdfsd is not answering yet',13,10,'$'
