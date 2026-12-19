; TPCPKT - TurboDOS/PC network driver (TURBOPC.DRV) for a packet driver.
;
; TURBOPC2.COM (TurboDOS/PC 1.08) loads this file on a paragraph boundary
; and calls offset 0 with a far call:
;   CL=0FFh  initialise; return AX = resident length, BX = parameter block
;   CL=0     receive the next message into DS:DX (byte 0 = buffer size)
;   CL=1     send the message at DS:DX (byte 0 = message length)
;   AL=0 ok, AL=0FFh failure.
; See the TurboDOS/PC 1.0 Guide, chapter 4 (Implementor's Guide).
;
; The messages go to tdfsd in raw Ethernet frames through any DOS packet
; driver (FTP Software spec), using the tdfsd link protocol (version 1,
; plain ACKs) exactly as the TurboDOS CKTNE2 driver does:
;   dest(6) src(6) 88 B5 | length(word LE) type seq | payload, pad to 60
; See tdfsd docs/link-protocol.md.
;
; Assemble: nasm -f bin -o TURBOPC.DRV tpcpkt.asm

        cpu     8086
        bits    16
        org     0

F_DATA  equ     1
F_ACK   equ     2
F_HELLO equ     3
F_PING  equ     4
F_PONG  equ     5

LKVER   equ     1               ; link protocol version we speak
T_RETRY equ     9               ; ticks (55 ms) before resending DATA: 500 ms
MAXTX   equ     6               ; sends before giving up
T_HELLO equ     18              ; ticks between HELLOs until answered: 1 s
T_PING  equ     36              ; ticks of silence before a PING: 2 s
MAXPING equ     3               ; unanswered PINGs before the server is gone
T_INIT  equ     55              ; ticks to wait for tdfsd at start: 3 s

NSLOT   equ     8               ; receive ring slots (power of 2)
SLOTSZ  equ     256             ; bytes per slot (largest frame we take)
NPEND   equ     4               ; received messages waiting for TurboDOS/PC
PENDSZ  equ     192             ; bytes per waiting message (184 max)
ETHMIN  equ     60              ; shortest Ethernet frame, without FCS
HDR     equ     18              ; Ethernet header + length + type + seq

; ---------------------------------------------------------------------------
; Offset 0: entry point, then a fixed header that tools can find and patch.

entry:  jmp     short dispatch
        db      'TPCPKT'        ; 0002 signature
        db      1               ; 0008 header version
        db      0               ; 0009 reserved
cfg_npb dw      npb             ; 000A offset of the network parameter block
cfg_int db      0               ; 000C packet driver INT (0 = search 60h-80h)
cfg_ver db      LKVER           ; 000D link protocol version sent in HELLO
cfg_srv db      0,0,0,0,0,0     ; 000E tdfsd MAC (all 0 = learn from HELLO)
cfg_flg db      1               ; 0014 HELLO flags: 1 = polled peer (tdfsd
                                ;      must not time us out between requests)

dispatch:
        cmp     cl,0FFh
        je      do_init
        cmp     cl,0
        je      do_rcv
        cmp     cl,1
        je      do_snd
        retf

do_init:
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        push    cs
        pop     ds
        call    init
        mov     ax,DRVLEN
        mov     bx,[cfg_npb]
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        retf

do_rcv: push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        mov     [cs:useg],ds
        mov     [cs:uoff],dx
        push    cs
        pop     ds
        call    receive
        jmp     short leave

do_snd: push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        mov     [cs:useg],ds
        mov     [cs:uoff],dx
        push    cs
        pop     ds
        call    send
leave:  pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        retf

; ---------------------------------------------------------------------------
; Network parameter block (Guide chapter 4). Patch with tools/tpccfg.py.

npb:
        db      0               ; 0  user number of the root directory
        db      0FFh            ; 1  MKDIR/RMDIR allowed
        db      0B8h            ; 2  TurboDOS compatibility flags
        db      2               ; 3  print mode (0 direct, 1 spool, 2 local)
        db      0               ; 4  queue/printer assignment
        db      1               ; 5  spool drive
        db      0               ; 6  end-of-print character
        dw      0100h           ; 7  network address of this PC
        dw      0101h           ; 9  network address of the default server
        db      0FFh            ; 11 local drives (FF = ask DOS)
        db      8               ; 12 remote drives
        dw      dsktab          ; 13 drive table
        db      1               ; 15 remote printers
        dw      prttab          ; 16 printer table
        db      1               ; 18 remote queues
        dw      quetab          ; 19 queue table

dsktab: db      0
        dw      0101h
        db      1
        dw      0101h
        db      2
        dw      0101h
        db      3
        dw      0101h
        db      4
        dw      0101h
        db      5
        dw      0101h
        db      6
        dw      0101h
        db      7
        dw      0101h
        times   8*3 db 0        ; room for 16 drives in all
prttab: db      0
        dw      0101h
        times   3*3 db 0        ; room for 4 printers
quetab: db      0
        dw      0101h
        times   3*3 db 0        ; room for 4 queues

; ---------------------------------------------------------------------------
; Initialisation

init:   cld
        mov     dx,msg_ban
        call    puts
        call    findpd
        jnc     .found
        mov     dx,msg_nopd
        jmp     .fail
.found: mov     al,[pktint]
        call    puthex
        ; access_type: class 1 (DIX Ethernet), any type, number 0
        mov     ax,0201h
        mov     bx,0FFFFh
        xor     dl,dl
        mov     si,ethtype
        mov     cx,2
        push    cs
        pop     es
        mov     di,upcall
        call    pktdrv
        jnc     .gotH
        mov     dx,msg_noacc
        jmp     .fail
.gotH:  mov     [handle],ax
        ; get_address
        mov     ah,6
        mov     bx,[handle]
        push    cs
        pop     es
        mov     di,mymac
        mov     cx,6
        call    pktdrv
        jnc     .gotA
        mov     dx,msg_noaddr
        jmp     .fail
.gotA:  mov     dx,msg_mac
        call    puts
        mov     si,mymac
        call    putmac
        ; a preset server MAC?
        mov     si,cfg_srv
        mov     cx,6
        xor     al,al
.srv:   or      al,[si]
        inc     si
        loop    .srv
        or      al,al
        jz      .nosrv
        mov     si,cfg_srv
        mov     di,srvmac
        push    cs
        pop     es
        mov     cx,6
        rep     movsb
        mov     byte [srvknown],1
.nosrv: call    newboot
        mov     byte [alive],1
        ; wait up to T_INIT ticks for tdfsd to answer the HELLO
        call    tick
        mov     [t0],ax
.wait:  sti
        call    service
        cmp     byte [hellook],0
        jne     .up
        call    tick
        sub     ax,[t0]
        cmp     ax,T_INIT
        jb      .wait
        mov     dx,msg_noans
        call    puts
        ret
.up:    mov     dx,msg_srv
        call    puts
        mov     si,srvmac
        call    putmac
        mov     dx,msg_crlf
        call    puts
        ret
.fail:  call    puts
        mov     byte [alive],0
        ret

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
        mov     bx,[npb+7]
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
.x:     pop     bx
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
.next:  mov     bl,[rout]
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
.ret:   ret

.ack:   and     ah,1
        cmp     byte [waitack],0
        je      .ret
        cmp     ah,[txseq]
        jne     .ret
        mov     byte [waitack],0
        xor     byte [txseq],1
        ret

.ping:  mov     ax,F_PONG
        jmp     sendctl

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
        ; finds out from the replies.)
        mov     byte [lastrx],0FFh
.newsrv:
        mov     [srvboot],ax
        mov     [srvboot+2],dx
        mov     byte [srvboot+4],1
.same:  mov     byte [hellook],1
        pop     ax
        or      ah,ah
        jnz     .ret
        mov     ah,1
        jmp     sendhello

.data:  and     ah,1
        cmp     ah,[lastrx]
        je      .dup
        cmp     cx,11
        jb      .ret
        cmp     cl,[si]         ; MSGLEN must match the payload
        jne     .ret
        cmp     cx,PENDSZ
        ja      .ret
        cmp     byte [npend],NPEND
        jae     .ret            ; no room: no ACK, the retry waits for us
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
        jcxz    .ok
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
        mov     byte [waitack],1
        mov     byte [reset],0
        mov     byte [gone],0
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
        cmp     byte [reset],0
        jne     .lost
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
        cmp     byte [gone],0
        je      .wait
        call    newboot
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

; ---------------------------------------------------------------------------
; Data

msg_ban    db  'TPCPKT 1.0 packet driver network driver for tdfsd',13,10
           db  'Packet driver at INT $'
msg_mac    db  'h, address $'
msg_srv    db  13,10,'tdfsd at $'
msg_crlf   db  13,10,'$'
msg_nopd   db  'TPCPKT: no packet driver found',13,10,'$'
msg_noacc  db  13,10,'TPCPKT: packet driver refused EtherType 88B5',13,10,'$'
msg_noaddr db  13,10,'TPCPKT: cannot read the Ethernet address',13,10,'$'
msg_noans  db  13,10,'TPCPKT: tdfsd is not answering yet',13,10,'$'
pdsig      db  'PKT DRVR'
ethtype    db  88h,0B5h
bcast      db  0FFh,0FFh,0FFh,0FFh,0FFh,0FFh

uptr:
uoff       dw  0
useg       dw  0
pktint     db  0
alive      db  0
handle     dw  0
mymac      times 6 db 0
srvmac     times 6 db 0
srvknown   db  0
srvboot    times 5 db 0         ; boot id + known flag
bootid     dw  0,0
hellook    db  0
helloat    dw  0
pingat     dw  0
pings      db  0
gone       db  0
reset      db  0
txseq      db  0
lastrx     db  0FFh
waitack    db  0
sends      db  0
datalen    dw  0
t0         dw  0
rin        db  0
rout       db  0
slotst     times NSLOT db 0
slotlen    dw  0
pin        db  0
npend      db  0

        align   2
ctlbuf     times HDR+16 db 0
databuf    times HDR+192 db 0
pend       times NPEND*PENDSZ db 0
        align   16
ring       times NSLOT*SLOTSZ db 0

DRVLEN  equ     $-entry
