; TurboDOS functions for programs: INT 21h with AX = FF00h (C-functions) or
; FF01h (T-functions), CL = number, as TurboDOS/PC has them (TurboDOS/PC
; Guide, chapter 3), and the print routing behind C5, T27, T28 and T31, which
; follows LSTMGR and SPOOLR of TurboDOS. TURBOPRN, PRINT, PRINTER and
; DATETIME of TurboDOS/PC work with this.
;
; Requests go out with process id 1, so tdfsd keeps the files and searches of
; programs apart from those of DOS (process id 0).

NQUEUE  equ     16              ; printers and queues A-P

old21   dd      0

int21:  cmp     ax,0FF00h
        je      .f
        cmp     ax,0FF01h
        je      .f
        jmp     far [cs:old21]
.f:     push    ax
        mov     al,1
        xchg    al,[cs:busy]
        or      al,al
        jnz     .busy
        pop     ax
        mov     word [cs:body],ffmain
        jmp     enter
.busy:  mov     [cs:busy],al    ; still 1 or 2: see .term
        pop     ax
        mov     ax,0FFh         ; TURBOPRN then tries again later
        iret

; number (80h = T-function), message format code, routine
fftab:  db      5,0
        dw      c5
        db      14,0
        dw      c14
        db      15,28h
        dw      fcbfn
        db      16,28h
        dw      fcbfn
        db      17,68h
        dw      c17
        db      18,68h
        dw      c18
        db      19,08h
        dw      fcbfn
        db      20,68h
        dw      fcbfn
        db      21,38h
        dw      fcbfn
        db      22,28h
        dw      fcbfn
        db      23,08h
        dw      fcbfn
        db      25,0
        dw      c25
        db      26,0
        dw      c26
        db      30,08h
        dw      fcbfn
        db      32,0
        dw      c32
        db      33,68h
        dw      fcbfn
        db      34,38h
        dw      fcbfn
        db      35,28h
        dw      fcbfn
        db      36,28h
        dw      fcbfn
        db      42,28h
        dw      lckfn
        db      43,28h
        dw      lckfn
        db      51,0
        dw      c51
        db      52,0
        dw      c52
        db      80h+0,02h
        dw      t0fn
        db      80h+9,0
        dw      srvfn
        db      80h+10,0
        dw      srvfn
        db      80h+11,0
        dw      drvfn
        db      80h+19,0
        dw      drvfn
        db      80h+20,0
        dw      drvfn
        db      80h+21,0
        dw      drvfn
        db      80h+23,0
        dw      srvfn
        db      80h+24,0
        dw      srvfn
        db      80h+25,0
        dw      drvfn
        db      80h+26,0
        dw      drvfn
        db      80h+27,0
        dw      t27
        db      80h+28,0
        dw      eojob
        db      80h+29,0
        dw      srvfn
        db      80h+30,08h
        dw      fcbfn
        db      80h+31,0
        dw      t31
        db      80h+33,40h
        dw      srvfn
        db      80h+41,50h
        dw      t41fn
        db      80h+42,0
        dw      drvfn
        db      7Fh

; The body of an INT 21h call: registers in r_*, our stack, DS = ES = CS.
ffmain:
%ifndef CKTSMP
        call    endtim
%endif
        mov     al,[r_cx]
        test    al,80h
        jnz     .none
        cmp     byte [r_ax],0
        je      .c
        or      al,80h
.c:     mov     si,fftab
.n:     cmp     byte [si],7Fh
        je      .none
        cmp     al,[si]
        je      .got
        add     si,4
        jmp     .n
.none:  mov     word [r_ax],0FFh
        mov     ah,al
        jmp     .ret
.got:   mov     ah,al
        mov     al,[si+1]
        mov     [q_fn],ax
        mov     word [r_ax],0
        mov     ax,[r_bx]
        mov     [q_bx],ax
        mov     ax,[r_dx]
        mov     [q_dx],ax
        mov     [q_fcb],ax
        mov     ax,[r_ds]
        mov     [q_fcb+2],ax
        mov     ax,[dmaoff]
        mov     [q_dma],ax
        mov     ax,[dmaseg]
        mov     [q_dma+2],ax
        mov     al,[ffuser]
        mov     [q_usr],al
        mov     al,[r_cx+1]
        mov     [q_ch],al
        test    byte [q_fn+1],80h
        jnz     .go
        mov     byte [q_ch],0   ; CH counts records in C-functions; undefined
.go:    push    word [q_fn]     ; for the caller
        call    [si+2]
        pop     ax
        mov     word [errw],0
.ret:   test    ah,80h
        jnz     .r
        cmp     ah,52
        je      .r
        mov     ax,[r_ax]       ; C-functions return BX = AX
        mov     [r_bx],ax
.r:     ret

; --- functions of the PC itself

c14:    mov     al,[r_dx]
        mov     [curdsk],al
        ret
c25:    mov     al,[curdsk]
        mov     [r_ax],al
        ret
c26:    mov     ax,[r_dx]
        mov     [dmaoff],ax
        ret
c51:    mov     ax,[r_dx]
        mov     [dmaseg],ax
        ret
c52:    mov     ax,[dmaseg]
        mov     [r_es],ax
        mov     ax,[dmaoff]
        mov     [r_bx],ax
        ret
c32:    mov     al,[r_dx]
        cmp     al,0FFh
        je      .get
        and     al,1Fh
        mov     [ffuser],al
        ret
.get:   mov     al,[ffuser]
        mov     [r_ax],al
        ret

; --- functions of a server

t0fn:   call    eojob
        call    tosrv
        mov     word [q_fn],RQ_T0
srvfn:  call    tosrv
        jmp     short ffsend

drvfn:  mov     al,[q_dx]       ; DL = drive
        call    setdrv
        jc      fferr
        mov     al,[tdrv]
        mov     [q_dx],al
        jmp     short ffsend

lckfn:  mov     al,[r_cx+1]     ; records to lock - 1
        mov     [q_ch],al
fcbfn:  call    fcbdrv
        jc      fferr
ffsend: call    ffreq
        jc      fferr
; the reply into the caller's registers
ffrep:  mov     [r_ax],al
        test    byte [q_fn+1],80h
        jz      .r
        mov     ax,[rplbuf+M_BL]
        mov     [r_bx],ax
        mov     ax,[rplbuf+M_CL]
        mov     [r_cx],ax
        mov     ax,[rplbuf+M_DL]
        mov     [r_dx],ax
.r:     ret
fferr:  mov     word [r_ax],0FFh
        ret

; Search: C18 has no FCB, so keep the one of C17.
c17:    push    ds
        lds     si,[q_fcb]
        mov     di,sfcb
        mov     cx,36
        rep     movsb
        pop     ds
c18:    mov     word [q_fcb],sfcb
        mov     [q_fcb+2],cs
        jmp     fcbfn

; T41, user-defined function. CH routes it: 1xh = drive x, 2xh and 3xh =
; printer or queue x, FEh = the address in DX, else the default server.
t41fn:  call    tosrv
        mov     al,[q_ch]
        cmp     al,0FEh
        je      .adr
        mov     ah,al
        and     ah,0F0h
        jz      fferr           ; 0 = in this PC: there is none
        cmp     ah,10h
        je      .drv
        cmp     ah,40h
        jb      ffsend
        jmp     short .def
.adr:   mov     ax,[q_dx]
        mov     [q_did],ax
.def:   mov     byte [q_ch],0
        jmp     ffsend
.drv:   and     al,0Fh
        call    setdrv
        jc      fferr
        mov     al,[tdrv]
        or      al,10h
        mov     [q_ch],al
        jmp     ffsend

; The default server gets the request.
tosrv:  mov     ax,[srv_node]
        mov     [q_did],ax
        ret

; Drive AL (0 = A:) gets the request: [drv], [tdrv], [q_did], the root as its
; directory. CF if it isn't ours or doesn't answer.
setdrv: cmp     al,26
        jae     .bad
        mov     bl,al
        xor     bh,bh
        mov     ah,[drvmap+bx]
        cmp     ah,0FFh
        je      .bad
        mov     [drv],al
        mov     [tdrv],ah
        call    setdid
        mov     ax,[reqbuf+M_DID]
        mov     [q_did],ax
        call    chkfat
        jc      .r
        mov     al,[drv]
        add     al,'A'
        mov     [ffroot],al
        mov     si,ffroot
        mov     di,ffroot+2
        push    word [q_fn]
        call    resolve
        pop     word [q_fn]
.r:     ret
.bad:   stc
        ret

; The drive of the FCB at [q_fcb], as setdrv.
fcbdrv: les     bx,[q_fcb]
        mov     al,[es:bx]
        push    cs
        pop     es
        and     al,7Fh
        jz      .cur
        cmp     al,'?'
        je      .cur
        dec     al
        jmp     setdrv
.cur:   mov     al,[curdsk]
        jmp     setdrv

; Send the request in q_* and take the reply. AL = its AL; CF = no answer.
ffreq:  push    cs
        pop     es
        cld
        mov     ax,[q_did]
        mov     [reqbuf+M_DID],ax
        mov     byte [reqbuf+M_PID],1
        mov     byte [reqbuf+M_OPR],1
        mov     di,reqbuf+M_AL
        xor     ax,ax
        stosw
        mov     al,[q_ch]
        stosb
        mov     ax,[q_dx]
        stosw
        mov     ax,[q_bx]
        stosw
        mov     al,[q_usr]
        or      al,0C0h
        stosb
        mov     dx,[q_fn]
        test    dl,FCD_RQFCB
        jz      .norq
        push    ds
        lds     si,[q_fcb]
        mov     cx,36
        rep     movsb
        pop     ds
        mov     al,0B8h
        stosb
        mov     al,[reqbuf+M_FCB]
        cmp     al,'?'
        je      .any
        mov     al,[tdrv]
        inc     al
        mov     [reqbuf+M_FCB],al
.any:   cmp     dh,80h+30       ; queue a print file: who has it
        jne     .norq
        mov     ax,[q_did]
        mov     [reqbuf+M_FCB+14],ax
.norq:  test    dl,FCD_RQREC
        jz      .send
        push    ds
        lds     si,[q_dma]
        mov     cx,64
        rep     movsw
        pop     ds
.send:  mov     ax,dx
        call    rpc
        mov     byte [reqbuf+M_PID],0
        mov     byte [reqbuf+M_OPR],0
        jc      .r
        push    ax
        mov     dx,[q_fn]
        mov     si,rplbuf+M_FCB
        test    dl,FCD_RQFCB
        jz      .rec
        test    dl,FCD_RPFCB
        jz      .skip
        inc     si
        les     di,[q_fcb]
        inc     di
        mov     cx,32           ; without the random record number for the
        cmp     dh,33           ; sequential functions: such an FCB may be
        jb      .cpy            ; 33 bytes long
        mov     cx,35
.cpy:   rep     movsb
.skip:  mov     si,rplbuf+M_REC
.rec:   test    dl,FCD_RPREC
        jz      .done
        les     di,[q_dma]
        mov     cx,64
        rep     movsw
.done:  push    cs
        pop     es
        pop     ax
        clc
.r:     ret

%ifndef CKTSMP                  ; no ports there, and no EOI
; TURBOPRN flushes the print buffer from INT 1Ch. The BIOS calls that inside
; its timer interrupt, before the EOI, so IRQ 0 is still in service: the
; controller holds back every later tick and the network card's interrupt.
; Our waits would then never see a frame nor time out. End IRQ 0 here; the
; EOI that the BIOS sends afterwards finds nothing in service.
endtim: pushf
        cli
        mov     al,0Bh          ; OCW3: read the in-service register
        out     20h,al
        jmp     short $+2
        in      al,20h
        mov     ah,al
        mov     al,0Ah          ; back to the request register
        out     20h,al
        test    ah,1
        jz      .x
        mov     al,60h          ; specific EOI for IRQ 0
        out     20h,al
.x:     popf
        ret
%endif

; ---------------------------------------------------------------------------
; Printing. [pmode] 0 = direct to printer [passgn], 1 = spooled to a file on
; [spdrv] for queue [passgn], 2 = the PC's own printer. [passgn] is 1-16; 0 =
; print nothing (direct) or don't queue the file (spooled).

; T27 get (all FFh) or set the print mode: DL = mode, DH = [passgn], CH =
; spool drive; FFh leaves one as it is. A change ends the job.
t27:    mov     dx,[r_dx]
        mov     cl,[r_cx+1]
        mov     al,cl
        and     al,dl
        and     al,dh
        inc     al
        jnz     .set
        mov     al,[pmode]
        mov     ah,[passgn]
        mov     [r_bx],ax
        mov     al,[spdrv]
        mov     ah,0FFh         ; as TurboDOS/PC
        mov     [r_ax],ax
        ret
.set:   push    cx
        push    dx
        call    eojob
        pop     dx
        pop     cx
        cmp     dh,NQUEUE
        ja      .mode
        mov     [passgn],dh
.mode:  cmp     dl,2
        ja      .drv
        mov     [pmode],dl
.drv:   cmp     cl,26
        jae     .r
        mov     bl,cl
        xor     bh,bh
        cmp     byte [drvmap+bx],0FFh
        je      .r
        mov     [spdrv],cl
.r:     ret

; C5 print the character in DL
c5:     cmp     byte [pmode],1
        ja      .r
        je      .on
        cmp     byte [passgn],0
        je      .r
.on:    cmp     byte [pjob],1
        ja      .r
        je      .put
        mov     byte [pcnt],0
        cmp     byte [pmode],1
        jne     .new
        call    spmake
        jc      pfail
.new:   mov     byte [pjob],1
.put:   mov     bl,[pcnt]
        xor     bh,bh
        mov     al,[r_dx]
        mov     [pbuf+bx],al
        inc     bx
        mov     [pcnt],bl
        cmp     bl,128
        jb      .r
        call    pout
        jc      pfail
.r:     ret

; No server, no such printer or no room: drop the rest of the job.
pfail:  mov     byte [pjob],2
        ret

; T31: what is in the buffer goes out now (direct printing only)
t31:    cmp     byte [pjob],1
        jne     .r
        cmp     byte [pmode],0
        jne     .r
        call    pout
        jc      pfail
        mov     dl,0
        call    lstsnd
        jc      pfail
.r:     ret

; T28, also at the end of each program: the job ends.
eojob:  cmp     byte [pjob],0
        je      .r
        cmp     byte [pjob],1
        mov     byte [pjob],0
        jne     .r
        call    pout
        jc      .r
        cmp     byte [pmode],1
        je      .spl
        mov     dl,0FFh
        jmp     short lstsnd
.spl:   mov     ax,1028h        ; C16 close
        call    spfn
        jc      .r
        mov     bh,[passgn]
        dec     bh
        js      .r
        mov     bl,[root_usr]
        or      bl,80h          ; delete it after printing
        mov     [q_bx],bx
        mov     ax,9E08h        ; T30 queue it
        jmp     spfn
.r:     ret

; The buffer to the printer or the file. CF if that fails.
pout:   mov     dl,[pcnt]
        or      dl,dl
        jz      .r              ; CF = 0
        cmp     byte [pmode],1
        jne     lstsnd
        mov     al,dl           ; a whole record: fill it with zeros
        xor     ah,ah
        mov     di,pbuf
        add     di,ax
        mov     cx,128
        sub     cx,ax
        xor     al,al
        rep     stosb
        mov     byte [pcnt],0
        mov     ax,1538h        ; C21 write
        jmp     short spfn
.r:     ret

; T32 network list out: DL = characters in the buffer, 0 = flush, FFh = end
lstsnd: mov     byte [pcnt],0
        call    tosrv
        mov     dh,[passgn]
        dec     dh
        mov     [q_dx],dx
        mov     ax,0A010h
        call    pbdma
        jmp     short spsend

; Function AX on the spool file. CF if it fails; AL = the function's.
spfn:   mov     word [q_fcb],pfcb
        mov     [q_fcb+2],cs
        mov     [q_fn],ax
        call    pbdma
        call    fcbdrv
        mov     al,0FFh
        jc      spsend.r
        mov     ax,[q_fn]
spsend: mov     [q_fn],ax
        mov     byte [q_ch],0
        mov     al,[root_usr]
        mov     [q_usr],al
        call    ffreq
        jnc     .al
        mov     al,0FFh
.al:    cmp     al,1            ; CF = 1 if AL is not 0
        cmc
.r:     ret
pbdma:  mov     word [q_dma],pbuf
        mov     [q_dma+2],cs
        ret

; Make the spool file -PRINTq.nnn. CF if that fails.
spmake: mov     cx,1000
.n:     push    cx
        mov     bx,2            ; next number
.dig:   inc     byte [pname+8+bx]
        cmp     byte [pname+8+bx],'9'
        jbe     .set
        mov     byte [pname+8+bx],'0'
        dec     bx
        jns     .dig
.set:   mov     al,[passgn]
        or      al,al
        jz      .noq
        add     al,'@'-' '
.noq:   add     al,' '
        mov     [pname+7],al
        mov     al,[spdrv]
        inc     al
        mov     di,pfcb
        stosb
        mov     si,pname
        mov     cx,11
        rep     movsb
        mov     cx,24
        xor     al,al
        rep     stosb
        mov     ax,1628h        ; C22 make
        call    spfn
        pop     cx
        jnc     .r
        push    cx
        mov     ax,1168h        ; C17: is it because there is one?
        call    spfn
        pop     cx
        cmp     al,0FFh
        je      .r2
        loop    .n
.r2:
        stc
.r:     ret

pmode   db      2
passgn  db      0
spdrv   db      0               ; 0 = A:; the first of our drives at start
pjob    db      0               ; 1 = a job is open, 2 = and has failed
pcnt    db      0
pname   db      '-PRINT- 000'
curdsk  db      0
ffuser  db      0
dmaoff  dw      0
dmaseg  dw      0
q_fn    dw      0               ; number, format code
q_did   dw      0
q_bx    dw      0
q_dx    dw      0
q_ch    db      0
q_usr   db      0
q_fcb   dw      0,0
q_dma   dw      0,0
ffroot  db      'A:'
