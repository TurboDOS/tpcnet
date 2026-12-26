; What TPCRDR and CKTRDR tell NET.COM (net.asm): INT 2Fh with AX = NA_FN and
; BX = NA_ASK returns AX = NA_ANS, CX = NA_VER and ES:BX -> a table of offsets
; in segment ES. Everybody else on INT 2Fh leaves AX alone or returns an error.
; NET does all of its work itself, so that TPCRDR stays small. A change of the
; table or of what it points to needs another NA_VER.

NA_FN   equ     11FEh
NA_ASK  equ     4E45h           ; 'NE'
NA_ANS  equ     5452h           ; 'TR'
NA_VER  equ     1

NA_MAP  equ     0               ; drvmap: 26 bytes, drive of the server or FFh
NA_NOD  equ     2               ; drvnod: 26 words, node or 0 = the default
NA_FAT  equ     4               ; drvfat: 26 bytes, FFh = not asked yet
NA_SRV  equ     6               ; srv_node: node of the default server
NA_MY   equ     8               ; my_node: our own node
NA_CLEN equ     10              ; clen: FFFFh = no directory is cached
NA_LIVE equ     12              ; live: 0 = no search is under way
NA_FTAB equ     14              ; ftab: NA_NF slots of NA_FSZ bytes, byte 0 =
                                ; in use, byte 3 = DOS drive
NA_NF   equ     16
NA_FSZ  equ     18
NA_N2F  equ     20              ; int2f and int21, and the vectors before them
NA_O2F  equ     22
NA_N21  equ     24
NA_O21  equ     26
NA_HND  equ     28              ; packet driver handle, 0 = this is CKTRDR,
                                ; which has none of the last four
NA_PKT  equ     30              ; its INT number
NA_MAC  equ     32              ; Ethernet address of tdfsd
NA_HELO equ     34              ; hellook: 1 = tdfsd has answered
