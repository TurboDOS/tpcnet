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

%include "linkdef.inc"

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
        call    endtim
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
        call    endtim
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

; ---------------------------------------------------------------------------
; Network parameter block (Guide chapter 4). Patch it in the file (no tool yet).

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

%define my_node npb+7
%include "link.inc"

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
%include "linkdata.inc"

DRVLEN  equ     $-entry
