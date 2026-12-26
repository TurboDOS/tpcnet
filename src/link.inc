; Link protocol to tdfsd over a DOS packet driver, shared by TPCPKT and
; TPCRDR. Needs: cfg_int, cfg_ver, cfg_srv, cfg_flg, my_node; DS = CS.

; Search the packet driver: "PKT DRVR" 3 bytes into its INT handler.
findpd: mov     al,[cfg_int]
        or      al,al
        jz      .scan
        call    chkint
        ret
.scan:  mov     al,60h
.next:  push    ax
        call    chkint
        pop     ax
        jnc     .ret
        inc     al
        cmp     al,81h
        jb      .next
        stc
.ret:   ret

chkint: mov     [pktint],al
        mov     [pktdrv.int+1],al
        xor     bx,bx
        mov     es,bx
        mov     bl,al
        shl     bx,1
        shl     bx,1
        les     di,[es:bx]
        add     di,3
        mov     si,pdsig
        mov     cx,8
        repe    cmpsb
        je      .ok
        stc
        ret
.ok:    clc
        ret

; Call the packet driver (DS = CS here, so DS:SI pointers are ours).
pktdrv:
.int:   int     60h             ; patched by chkint
        ret

; New boot id; forget the server sequence state and say HELLO.
newboot:
        call    tick
        mov     [bootid],ax
        in      al,40h
        mov     ah,al
        in      al,40h
        xor     ax,[mymac+4]
        mov     [bootid+2],ax
        mov     byte [lastrx],0FFh
        mov     byte [txseq],0
        mov     byte [hellook],0
        mov     byte [pings],0
        mov     byte [npend],0  ; answers to requests given up
        call    tick
        mov     [pingat],ax
        call    sendhello0
        ret

sendhello0:
        xor     ah,ah
sendhello:                      ; AH = seq
        mov     si,ctlbuf+HDR
        mov     al,[cfg_ver]
        mov     [si],al
        mov     al,[cfg_flg]
        mov     [si+1],al
        mov     bx,[my_node]
        mov     [si+2],bx
        mov     bx,[bootid]
        mov     [si+4],bx
        mov     bx,[bootid+2]
        mov     [si+6],bx
        mov     al,F_HELLO
        mov     cx,8
        mov     si,ctlbuf
        call    xmit
        call    tick
        mov     [helloat],ax
        ret

; Send a control frame: AL = type, AH = seq, no payload.
sendctl:
        mov     si,ctlbuf
        xor     cx,cx
        ; fall through

; Transmit the frame at DS:SI: AL = type, AH = seq, CX = payload length
; (payload already at SI+HDR).
xmit:   push    es
        push    cs
        pop     es
        mov     [si+16],al
        mov     [si+17],ah
        mov     [si+14],cx
        mov     word [si+12],0B588h
        mov     di,si
        push    si
        push    cx
        mov     si,bcast
        cmp     byte [srvknown],0
        je      .d
        mov     si,srvmac
.d:     mov     cx,3
        rep     movsw
        mov     si,mymac
        mov     cx,3
        rep     movsw
        pop     cx
        pop     si
        add     cx,HDR
        cmp     cx,ETHMIN
        jae     .len
        ; zero the padding
        mov     di,si
        add     di,cx
        push    cx
        neg     cx
        add     cx,ETHMIN
        xor     al,al
        rep     stosb
        pop     cx
        mov     cx,ETHMIN
.len:   mov     ah,4            ; send_pkt DS:SI, CX
        call    pktdrv
        pop     es
        ret

; ---------------------------------------------------------------------------
; Receive upcall from the packet driver (interrupt time).
; AX=0: CX = length, return ES:DI = buffer (0:0 to drop).
; AX=1: the buffer is filled.

upcall: push    bx
        or      ax,ax
        jnz     .done
%ifdef LKSTATS
        inc     word [cs:st_up]
%endif
        xor     di,di
        mov     es,di
        cmp     cx,SLOTSZ
        ja      .x
        cmp     cx,HDR
        jb      .x
        mov     bl,[cs:rin]
        xor     bh,bh
        cmp     byte [cs:slotst+bx],0
        jne     .x
        mov     byte [cs:slotst+bx],1
        mov     [cs:slotlen],cx
        mov     di,bx
        mov     bh,bl           ; BX = slot * 256
        xor     bl,bl
        lea     di,[ring+bx]
        push    cs
        pop     es
.x:
%ifdef LKSTATS
        mov     bx,es
        or      bx,bx
        jnz     .y
        inc     word [cs:st_drop]
.y:
%endif
        pop     bx
        retf
.done:  mov     bl,[cs:rin]
        xor     bh,bh
        mov     byte [cs:slotst+bx],2
        inc     bl
        and     bl,NSLOT-1
        mov     [cs:rin],bl
        pop     bx
        retf

; ---------------------------------------------------------------------------
; service: handle every frame in the ring, then the timers.
; Sets [gone] when the server stopped answering.

service:
        push    es
        push    cs
        pop     es
.next:  cmp     byte [npend],NPEND   ; no room for another message: leave
        jae     .timers                 ; the frames in the ring for later
        mov     bl,[rout]
        xor     bh,bh
        cmp     byte [slotst+bx],2
        jne     .timers
        push    bx
        mov     bh,bl
        xor     bl,bl
        lea     si,[ring+bx]
        call    frame
        pop     bx
        mov     byte [slotst+bx],0
        inc     bl
        and     bl,NSLOT-1
        mov     [rout],bl
        jmp     .next
.timers:
        call    tick
        mov     bx,ax
        cmp     byte [hellook],0
        jne     .ping
        sub     ax,[helloat]
        cmp     ax,T_HELLO
        jb      .ping
        call    sendhello0
.ping:  call    tick
        sub     ax,[pingat]
        cmp     ax,T_PING
        jb      .ret
        call    tick
        mov     [pingat],ax
        inc     byte [pings]
        cmp     byte [pings],MAXPING
        jbe     .sp
        mov     byte [gone],1
        mov     byte [pings],0
        jmp     .ret
.sp:    mov     ax,F_PING
        call    sendctl
.ret:   pop     es
        ret

; One received Ethernet frame at DS:SI.
frame:  ; for us only (unicast to our MAC)
        mov     di,mymac
        push    si
        mov     cx,3
        repe    cmpsw
        pop     si
        jne     .ret
        cmp     word [si+12],0B588h
        jne     .ret
        ; from the server (learn its MAC from the first frame)
        cmp     byte [srvknown],0
        jne     .chk
        lea     bx,[si+6]
        push    si
        mov     si,bx
        mov     di,srvmac
        mov     cx,3
        rep     movsw
        pop     si
        mov     byte [srvknown],1
        jmp     .ok
.chk:   lea     bx,[si+6]
        push    si
        mov     si,bx
        mov     di,srvmac
        mov     cx,3
        repe    cmpsw
        pop     si
        jne     .ret
.ok:    mov     cx,[si+14]      ; payload length
        mov     ax,[slotlen]
        cmp     cx,SLOTSZ-HDR
        ja      .ret
        ; any valid frame is traffic
        call    tick
        mov     [pingat],ax
        mov     byte [pings],0
        mov     al,[si+16]      ; type
        mov     ah,[si+17]      ; seq
        add     si,HDR          ; SI = payload, CX = its length
        cmp     al,F_DATA
        je      .data
        cmp     al,F_ACK
        je      .ack
        cmp     al,F_HELLO
        je      .hello
        cmp     al,F_PING
        je      .ping
        cmp     al,F_UNREACH
        je      .unrch
.ret:   ret

.ack:   cmp     byte [hellook],0
        je      .ret
        and     ah,1
        cmp     byte [waitack],0
        je      .ret
        cmp     ah,[txseq]
        jne     .ret
        mov     byte [waitack],0
        xor     byte [txseq],1
        ret

.ping:  mov     ax,F_PONG
        jmp     sendctl

        ; The machine with this node has gone. If our request went to it, no
        ; reply comes any more: tdfsd passed the request on and forgot it.
.unrch: cmp     cx,2
        jb      .ret
        mov     ax,[si]
%ifdef FAILRST
        cmp     ax,[srv_node]           ; one of our servers? See rpcrecv
        je      .ours
        mov     di,drvnod
        mov     cx,26
        repne   scasw
        jne     .ret
.ours:  mov     [lostnod],ax
%endif
        cmp     ax,[databuf+HDR+1]      ; the node the message is for
        jne     .ret
        mov     byte [nodgone],1
        ret
%ifdef FAILRST
.old:   mov     [lastrx],ah
        jmp     .dup
%endif

.hello: cmp     cx,8
        jb      .ret
        push    ax
        mov     ax,[si+4]
        mov     dx,[si+6]
        cmp     byte [srvboot+4],0
        je      .newsrv
        cmp     ax,[srvboot]
        jne     .rst
        cmp     dx,[srvboot+2]
        je      .same
.rst:   ; the server restarted: its new link takes any seq from us, and
        ; we take any seq from it. (Its sessions are gone; TurboDOS/PC
        ; finds out from the replies.) A request without its ACK is sent
        ; again; one that had its ACK gets no reply any more.
        mov     byte [lastrx],0FFh
%ifndef FAILRST                 ; TPCRDR makes the whole call again
        cmp     byte [waitack],0
        jne     .newsrv
%endif
        mov     byte [reset],1
.newsrv:
        mov     [srvboot],ax
        mov     [srvboot+2],dx
        mov     byte [srvboot+4],1
.same:  cmp     cx,10
        jb      .nonod
        mov     ax,[si+8]
        or      ax,ax
        jz      .nonod
        mov     [my_node],ax
.nonod: pop     ax
        or      ah,ah
        jnz     .hans
        mov     ah,1            ; its own HELLO, not the answer to ours
        jmp     sendhello
.hans:  mov     byte [hellook],1
        ret

.data:  cmp     byte [hellook],0        ; from before we started over: it
        je      .ret                    ; answers a request given up
        test    ah,80h          ; piggybacked ACK?
        jz      .nopig
        push    ax
        push    cx
        mov     al,ah
        mov     cl,6
        shr     al,cl
        and     al,1
        cmp     byte [waitack],0
        je      .p2
        cmp     al,[txseq]
        jne     .p2
        mov     byte [waitack],0
        xor     byte [txseq],1
.p2:    pop     cx
        pop     ax
.nopig: and     ah,1
%ifdef LKSTATS
        inc     word [st_data]
        cmp     ah,[lastrx]
        jne     .new
        inc     word [st_dup]
        jmp     .dup
.new:
%endif
        cmp     ah,[lastrx]
        je      .dup
        cmp     cx,11
        jb      .ret
        cmp     cl,[si]         ; MSGLEN must match the payload
        jne     .ret
        cmp     cx,PENDSZ
        ja      .ret
%ifdef FAILRST
        mov     al,[si+3]       ; an answer to a request that we gave up?
        and     al,1Ch
        cmp     al,[reptag]
        jne     .old
%endif
        cmp     byte [npend],NPEND
%ifdef LKSTATS
        jb      .room
        inc     word [st_full]
        ret
.room:
%else
        jae     .ret            ; no room: no ACK, the retry waits for us
%endif
        ; store it at pending slot (pin + npend) mod NPEND
        push    ax
        mov     al,[pin]
        add     al,[npend]
        and     al,NPEND-1
        mov     bl,PENDSZ
        mul     bl
        mov     di,pend
        add     di,ax
        rep     movsb
        inc     byte [npend]
        pop     ax
        mov     [lastrx],ah
.dup:   mov     al,F_ACK
        jmp     sendctl

; ---------------------------------------------------------------------------
; CL=1: send the message at useg:uoff.

send:   cld
        sti
        cmp     byte [alive],0
        je      .fail
        push    ds
        lds     si,[uptr]
        mov     cl,[si]
        xor     ch,ch
        pop     ds
        or      cx,cx
        jnz     .some
        xor     al,al
        ret
.some:  call    quiet
        ; what waits here answers an earlier request
.old:   mov     byte [npend],0
        call    service
        mov     bl,[rout]
        xor     bh,bh
        cmp     byte [slotst+bx],2
        je      .old
        mov     byte [npend],0
        call    waithello
        jc      .fail
        push    ds
        lds     si,[uptr]
        mov     cl,[si]
        xor     ch,ch
        pop     ds
        ; copy the message into the data frame
        push    ds
        push    cs
        pop     es
        mov     di,databuf+HDR
        push    cx
        lds     si,[cs:uptr]
        rep     movsb
        pop     cx
        pop     ds
        mov     [datalen],cx
%ifdef FAILRST
        mov     al,[reqtag]     ; bits 2-4 of MSGPID: the reply has them too
        or      al,[databuf+HDR+3]
        mov     [databuf+HDR+3],al
        and     al,1Ch
        mov     [reptag],al
%endif
        mov     byte [waitack],1
        mov     byte [reset],0
        mov     byte [gone],0
        mov     byte [nodgone],0
        mov     byte [sends],0
        call    quiet
.tx:    mov     si,databuf
        mov     cx,[datalen]
        mov     al,F_DATA
        mov     ah,[txseq]
        call    xmit
        inc     byte [sends]
        call    tick
        mov     [t0],ax
.wait:  sti
        call    service
        cmp     byte [waitack],0
        je      .ok
%ifdef FAILRST
        cmp     byte [reset],0
        jne     .lost
%endif
        cmp     byte [gone],0
        jne     .lost
        call    tick
        sub     ax,[t0]
        cmp     ax,T_RETRY
        jb      .wait
        cmp     byte [sends],MAXTX
        jb      .tx
.lost:  ; no ACK: tell tdfsd we start over, and report the failure
        mov     byte [waitack],0
        call    newboot
.fail:  mov     al,0FFh
        ret
.ok:    xor     al,al
        ret

; Wait until the server has answered our HELLO, T_INIT at most. CF if not.
waithello:
        call    tick
        mov     [t0],ax
.w:     cmp     byte [hellook],0
        jne     .r              ; CF = 0
        sti
        call    service
        call    tick
        sub     ax,[t0]
        cmp     ax,T_INIT
        jb      .w
        stc
.r:     ret

; ---------------------------------------------------------------------------
; CL=0: receive the next message into useg:uoff.

receive:
        cld
        sti
        cmp     byte [alive],0
        je      .fail
        mov     byte [gone],0
        call    quiet
.wait:  cmp     byte [npend],0
        jne     .have
        sti
        call    service
        cmp     byte [npend],0
        jne     .have
        cmp     byte [nodgone],0
        jne     .fail           ; the link to tdfsd itself is fine
        cmp     byte [reset],0
        jne     .over
        cmp     byte [gone],0
        je      .wait
.over:  call    newboot
.fail:  mov     al,0FFh
        ret
.have:  mov     al,[pin]
        mov     bl,PENDSZ
        mul     bl
        mov     si,pend
        add     si,ax
        mov     cl,[si]         ; message length
        les     di,[uptr]
        mov     al,[es:di]      ; buffer size
        cmp     al,cl
        jae     .fit
        mov     cl,al
.fit:   xor     ch,ch
        rep     movsb
        cli
        inc     byte [pin]
        and     byte [pin],NPEND-1
        dec     byte [npend]
        sti
        xor     al,al
        ret

; ---------------------------------------------------------------------------
; Helpers

; Start the silence timer over: we were not listening between calls.
quiet:  call    tick
        mov     [pingat],ax
        mov     byte [pings],0
        ret

tick:   push    ds
        xor     ax,ax
        mov     ds,ax
        mov     ax,[046Ch]
        pop     ds
        ret

puts:   mov     ah,9
        int     21h
        ret

putc:   push    ax
        push    dx
        mov     dl,al
        mov     ah,2
        int     21h
        pop     dx
        pop     ax
        ret

puthex: push    ax
        mov     cl,4
        shr     al,cl
        call    .dig
        pop     ax
        and     al,0Fh
.dig:   add     al,'0'
        cmp     al,'9'
        jbe     .p
        add     al,7
.p:     jmp     putc

putmac: mov     cx,6
.l:     lodsb
        push    cx
        call    puthex
        pop     cx
        cmp     cx,1
        je      .n
        mov     al,':'
        call    putc
.n:     loop    .l
        ret
