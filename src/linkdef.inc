; Link protocol constants (see link.inc).

F_DATA  equ     1
F_ACK   equ     2
F_HELLO equ     3
F_PING  equ     4
F_PONG  equ     5
F_UNREACH equ   6               ; that machine has gone (link protocol version 3)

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
