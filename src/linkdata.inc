; Link protocol data (see link.inc).

pdsig      db  'PKT DRVR'
ethtype    db  88h,0B5h
bcast      db  0FFh,0FFh,0FFh,0FFh,0FFh,0FFh

%ifdef LKSTATS
           db  'LKST'
st_up      dw  0
st_drop    dw  0
st_full    dw  0
st_data    dw  0
st_dup     dw  0
%endif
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
nodgone    db  0                ; the machine our request went to has gone
%ifdef FAILRST
reqtag     db  0                ; goes into MSGPID, another one after a failure
reptag     db  0                ; what the reply must have there
lostnod    dw  0                ; a server of ours that has gone, 0 = none
%endif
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
ctlbuf     times ETHMIN db 0      ; xmit pads it to the shortest frame
databuf    times HDR+192 db 0
pend       times NPEND*PENDSZ db 0
        align   16
ring       times NSLOT*SLOTSZ db 0
