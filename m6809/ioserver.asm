* FM-11 resident 6809 I/O service.
*
* The service is linked at logical $D000 with $D000-$EFFF reserved as an
* 8 KiB resident window.  The IPL currently loads the image at physical
* $10000 and maps logical $D000-$DFFF to physical $10000-$10FFF; logical
* $E000-$EFFF maps to physical $11000-$11FFF. The image including
* workspace may occupy D000-E7FF; E800-EBFF is private DMA workspace; EC00-EFFF is the stack.
*
* A on entry identifies the boot floppy family: 0=2D Mini FDC, 1=2HD
* Standard FDC.  A:-D: always map to 2D and E:-H: to 2HD.

        include "fm11.inc"


TRAMPOLINE_BASE equ    $FE00
CPM_SYSTEM_DEST equ    $DC00
CPM_SYSTEM_SECTORS equ 26
CPM_WBOOT_SECTORS equ  22
CPM_WORK_BASE   equ    $F970
CPM_WORK_LEN    equ    $0278
BOOTTYPE        equ    $FBF5
BOOT_2D         equ    $00
BOOT_2HD        equ    $01
BOOT_HDD        equ    $02
SYSTEM_TRACK    equ    1

* Two 8 KiB side-track cache windows in physical pages $12-$15.
* One window holds 32 x 256 or 8 x 1024-byte sectors.  Lazy fill/write-back.
CACHE_PAGE_BASE equ    $12
CACHE_MAX_SECTORS equ  32
* Private E800-EFFF maps to physical 11800-11FFF; never use CP/M TPA.
PhysBuf             equ $E800   * 1024-byte DMA scratch, not loaded from disk
IOSERVER_STACK_TOP equ $F000

        org     $D000

IoServerStart
        orcc    #$50
        lds     #IOSERVER_STACK_TOP
        sta     BOOTDRV
        clr     HddReady
        clr     HddRaw
        lsra
        lsra
        sta     BOOTTYPE
        clr     MBOX_CMD
        clr     MBOX_STATUS
        clr     LocalKeyValid
        clr     LocalKeyChar
        clr     LocalKeySeqCount
        clr     LocalKeySeq1
        clr     LocalKeySeq2
        clr     AnsiState
        clr     AnsiParam
        clr     AnsiPrivate
        clr     AnsiP1
        clr     AnsiP2
        lda     #$07
        sta     NativeAttr
        lda     #1
        sta     CurRow
        sta     CurCol
        sta     SaveRow
        sta     SaveCol
        lbsr    CacheInvalidate
        lbsr    FdcInvalidatePositions

        ldx     #TrampolineTemplate
        ldy     #TRAMPOLINE_BASE
        ldb     #TrampolineTemplateEnd-TrampolineTemplate
InstallTrampoline
        lda     ,x+
        sta     ,y+
        decb
        bne     InstallTrampoline

        lbsr    ColdBootLoadSystem
        bcs     ColdBootFail

        ldx     #CPM_WORK_BASE
        ldu     #CPM_WORK_LEN
        clra
ColdClearWorkspace
        sta     ,x+
        leau    -1,u
        cmpu    #0
        bne     ColdClearWorkspace

        lbsr    SerialInit
        lbsr    LocalIRQInit
        lda     #$C3
        sta     >$0000
        ldd     #$00F2
        std     >$0001
        clra
        sta     >$0003
        sta     >$0004
        clr     MBOX_CMD
        clr     MBOX_STATUS
        jmp     TRAMPOLINE_BASE

ColdBootFail
        bra     ColdBootFail

ServiceLoop
        ldb     MBOX_CMD
        lbeq    ServiceDone
        cmpb    #MBCMD_READ
        lbeq     ServiceRead
        cmpb    #MBCMD_WRITE
        lbeq     ServiceWrite
        cmpb    #MBCMD_WBOOT
        lbeq    ServiceWBoot
        cmpb    #MBCMD_CACHE_SYNC
        lbeq    ServiceCacheSync
        cmpb    #MBCMD_CACHE_RESET
        lbeq    ServiceCacheReset
        cmpb    #MBCMD_HDD_GEOM
        lbeq    ServiceHddGeometry
        cmpb    #MBCMD_RAW_GEOM
        blo     ServiceNotRaw
        cmpb    #MBCMD_CPU_TYPE
        lbls    ServiceRaw
ServiceNotRaw
        cmpb    #MBCMD_LOCAL_CONST
        lbeq    ServiceLocalConst
        cmpb    #MBCMD_LOCAL_CONIN
        lbeq    ServiceLocalIn
        cmpb    #MBCMD_LOCAL_CONOUT
        lbeq    ServiceLocalOut
        cmpb    #MBCMD_SERIAL_CONST
        lbeq    ServiceSerialConst
        cmpb    #MBCMD_SERIAL_CONIN
        lbeq    ServiceSerialIn
        cmpb    #MBCMD_SERIAL_CONOUT
        lbeq    ServiceSerialOut
        cmpb    #MBCMD_SERIAL_LISTST
        lbeq    ServiceSerialListSt
        cmpb    #MBCMD_SERIAL_MIRROR
        lbeq    ServiceSerialMirror

ServiceBad
        lda     #MBSTAT_ERROR
        sta     MBOX_STATUS
        lbra    ServiceDone

ServiceRead
        lbsr    ValidateRecordRequest
        lbcs    ServiceBad
        lbsr    ReadPhysical
        lbcs    ServiceBad
        lbsr    CopyReadHalfToDma
        lbcs    ServiceBad
        lbra    ServiceCacheOK

ServiceWrite
        lbsr    ValidateRecordRequest
        lbcs    ServiceBad
        lbsr    FdcCheckWrite
        bcc     SwWritable
        cmpa    #2
        lbne    ServiceBad
        ldx     #WriteProtectMsg
SwWpPrint
        lda     ,x+
        beq     SwWpDone
        lbsr    LocalPutC
        bra     SwWpPrint
SwWpDone
        lbra    ServiceBad
SwWritable
        lda     MBOX_FLAGS
        cmpa    #1
        bne     SwLoad
        lbsr    CacheFlushAll
        lbcs    ServiceBad
SwLoad
        lbsr    ReadPhysical
        lbcs    ServiceBad
        lbsr    CopyDmaToWriteHalf
        lbcs    ServiceBad
        lbsr    CacheStoreSector
        lbsr    CacheMarkDirty
        lda     MBOX_FLAGS
        cmpa    #1
        bne     SwOK
        lbsr    CacheFlushAll
        lbcs    ServiceBad
SwOK
        bra     ServiceCacheOK

ServiceRaw
        lbsr    RawService
        lbcs    ServiceBad
        bra     ServiceCacheOK

ServiceHddGeometry
        lbsr    HddGeometry
        lbcs    ServiceBad
        bra     ServiceCacheOK

ServiceCacheSync
        lbsr    CacheFlushAll
        lbcs    ServiceBad
        bra     ServiceCacheOK

ServiceCacheReset
        lbsr    CacheReset
        lbcs    ServiceBad
ServiceCacheOK
        clr     MBOX_STATUS
        bra     ServiceDone

ServiceWBoot
        lbsr    CacheReset
        lbcs    ServiceBad
        lbsr    WarmBootReload
        lbcs    ServiceBad
        lbsr    CacheInvalidate
        clr     AnsiState
        clr     AnsiParam
        clr     AnsiPrivate
        bra     ServiceCacheOK

* Local console output is parsed as ANSI/VT100 and translated to the native
* FM-11 Display Sub System controls by ansi_console.inc.
ServiceLocalOut
        lda     MBOX_DATA
        lbsr    AnsiPutC
        lbcc     ServiceLocalOutOk
        clr     AnsiState
        lbra    ServiceBad
ServiceLocalOutOk
        lda     #MBSTAT_OK
        sta     MBOX_STATUS
        lbra     ServiceDone

ServiceLocalConst
        lbsr    LocalKeyPoll
        lbcs    ServiceBad
        lda     LocalKeyValid
        beq     SlcNone
        lda     #$FF
        bra     SlcStore
SlcNone
        clra
SlcStore
        sta     MBOX_DATA
        lda     #MBSTAT_OK
        sta     MBOX_STATUS
        lbra     ServiceDone

ServiceLocalIn
SliWait
        lbsr    LocalKeyPoll
        lbcs    ServiceBad
        tst     LocalKeyValid
        bne     SliReady
        tst     LocalIRQEnabled
        beq     SliWait
* FIRQ is masked throughout native dispatch and Z80 ownership. The
* empty check and CWAI are atomic with respect to interrupt delivery.
        cwai    #$BF
        orcc    #$50
        bra     SliWait
SliReady
        lda     LocalKeyChar
        sta     MBOX_DATA
        clr     LocalKeyValid
        clr     MBOX_STATUS

ServiceDone
        clr     MBOX_CMD
        jmp     TRAMPOLINE_BASE

* USART0 initialization: identical 8251 mode/command sequence to the former
* Z80 BIOS. Retain the firmware baud clock and do not reinitialize on WBOOT.
SerialInit
        clra
        sta     >FM11_SER_STAT
        sta     >FM11_SER_STAT
        sta     >FM11_SER_STAT
        lda     #$40
        sta     >FM11_SER_STAT
        lda     #$4E
        sta     >FM11_SER_STAT
        lda     #$27
        sta     >FM11_SER_STAT
        rts

* Nonblocking status: data=00/FF, never consume a received byte here.
ServiceSerialConst
        lda     >FM11_SER_STAT
        anda    #I8251_RXRDY
        bra     SerialStatus
ServiceSerialListSt
        lda     >FM11_SER_STAT
        anda    #I8251_TXRDY
SerialStatus
        beq     SerialStoreData
        lda     #$FF
SerialStoreData
        sta     MBOX_DATA
SerialOk
        clr     MBOX_STATUS
        bra     ServiceDone

* TTY/BAT/READER block in the native server rather than switching CPUs
* repeatedly. The BIOS retains the 7-bit input mask.
ServiceSerialIn
        lda     >FM11_SER_STAT
        bita    #I8251_RXRDY
        beq     ServiceSerialIn
        lda     >FM11_SER_DATA
        bra     SerialStoreData

* TTY/BAT/LIST/PUNCH preserve the original blocking TXRDY behavior.
ServiceSerialOut
        lda     >FM11_SER_STAT
        bita    #I8251_TXRDY
        beq     ServiceSerialOut
SerialSend
        lda     MBOX_DATA
        sta     >FM11_SER_DATA
        bra     SerialOk

* UC1 mirroring must not hang the local console if USART TXRDY stays low.
* Use the shared 0.5-second PTM deadline only if TXRDY is low.
ServiceSerialMirror
        lda     >FM11_SER_STAT
        bita    #I8251_TXRDY
        bne     SerialSend
        lbsr    SubTimerStart
SerialMirrorWait
        lda     >FM11_SER_STAT
        bita    #I8251_TXRDY
        bne     SerialSend
        lbsr    DiskTimerPending
        beq     SerialMirrorWait
        lbra    ServiceBad

* Send A through Display Sub System CHARACTER OUT ($12).  FD05 bit 7 controls
* the subsystem while bit 0 remains clear so the 6809 retains the machine.
* A=second byte of ESC pair.
LocalPutEscape
        pshs    b,x
        pshs    a
        lda     #$1B
        pshs    a
        tfr     s,x
        ldb     #2
        lbsr    LocalPutString
        leas    2,s
        puls    b,x,pc

* B=count (1..124), X=source, or zero for repeated spaces.
* A/B=first/last column, X=first/last row, 1-based.
LocalPutRect
        pshs    d,x,y
        leas    -11,s
        lda     NativeAttr
        sta     ,s
        lda     #$20
        sta     1,s
        clr     2,s
        lda     11,s
        deca
        sta     3,s
        clr     4,s
        lda     13,s
        deca
        sta     5,s
        clr     6,s
        lda     12,s
        deca
        sta     7,s
        clr     8,s
        lda     14,s
        deca
        sta     9,s
        lda     #$0E
        sta     10,s
        tfr     s,x
        lbsr    LocalPutRectCommand
        leas    11,s
        puls    d,x,y,pc
LocalPutRectCommand
        pshs    a,b,x,y
        lda     #$20
        ldb     #11
        lbra    LpcStart
* A=command, B=parameter. Save registers below the caller's return PC.
LocalSubCall
        pshs    a,b,x,y
        bra     LpcStart
LocalPutString
        pshs    a,b,x,y
        lda     #$03
        bra     LpcStart
LocalPutC
        pshs    a,b,x,y
        tfr     a,b
        lda     #SUB_CHAR_OUT
LpcStart
        pshs    a,b,x
        clrb
        lbsr    LpcWait
        lbcs    LpcFail
LpcHalt
        lda     #SUB_HALT
        sta     >CPUCTL
        ldb     #SUB_HALT
        lbsr    LpcWait
        bcc     LpcInstall
        clr     >CPUCTL
        lbra    LpcFail
LpcInstall
        clr     >FM11_SUB_SHARED
        clr     >FM11_SUB_SHARED+1
        ldd     ,s
        sta     >FM11_SUB_SHARED+2
        stb     >FM11_SUB_SHARED+3
        cmpa    #SUB_INKEY2
        bne     LpcNotInkey
        clr     >FM11_SUB_SHARED+4
LpcNotInkey
        cmpa    #$20
        beq     LpcRectPayload
        cmpa    #$03
        bne     LpcRelease
        ldx     2,s
        ldy     #FM11_SUB_SHARED+4
        cmpx    #0
        beq     LpcSpaces
LpcCopy
        lda     ,x+
        sta     ,y+
        decb
        bne     LpcCopy
        bra     LpcRelease
LpcSpaces
        lda     #$20
LpcFill
        sta     ,y+
        decb
        bne     LpcFill
        bra     LpcRelease
LpcRectPayload
        ldx     2,s
        ldy     #FM11_SUB_SHARED+3
        bra     LpcCopy
LpcRelease
        clr     >CPUCTL
        clrb
        lbsr    LpcWait
        bcc     LpcDone
LpcFail
        leas    4,s
        orcc    #$01
        puls    a,b,x,y,pc
LpcDone
        leas    4,s
        andcc   #$FE
        puls    a,b,x,y,pc

* B=expected bit 7 (0=ready/done, $80=halted). CF=timeout.
* Disk and console requests are serialized; T3 is shared with disk waits.
LpcWait
        pshs    b
        lda     >CPUCTL
        eora    ,s
        bpl     LpcWaitOk
        lbsr    SubTimerStart
LpcWaitPoll
        lda     >CPUCTL
        eora    ,s
        bpl     LpcWaitOk
        lbsr    DiskTimerPending
        beq     LpcWaitPoll
        orcc    #$01
        puls    b,pc
LpcWaitOk
        andcc   #$FE
        puls    b,pc

        include "ansi_console.inc"

* Poll INKEY 2 ($2D).  ASCII/control keys are cached for CONST/CONIN.
* FM-11 extended DEL ($0114) is normalized to ASCII DEL.  The confirmed
* cursor keys ($0116-$0119) are exposed as ANSI/VT100 ESC [ A/B/C/D input
* sequences so local-console applications see the same keys as a terminal.
LocalKeyPoll
        tst     LocalKeyValid
        bne     LkpReady
        tst     LocalKeySeqCount
        beq     LkpFetch
        lda     LocalKeySeq1
        sta     LocalKeyChar
        lda     LocalKeySeq2
        sta     LocalKeySeq1
        clr     LocalKeySeq2
        dec     LocalKeySeqCount
        lda     #1
        sta     LocalKeyValid
        bra     LkpReady
LkpFetch
        lbsr    LocalKeyFetch
        bcs     LkpFail
        tsta
        beq     LkpNone
        sta     LocalKeyChar
        lda     #1
        sta     LocalKeyValid
LkpReady
        andcc   #$FE
        rts
LkpNone
        andcc   #$FE
        rts
LkpFail
        orcc    #$01
        rts

LocalKeyFetch
        pshs    b,x
        tst     LocalIRQEnabled
        beq     LkfLegacy
* Service a latched event even with FIRQ masked (CONST never blocks).
* The same routine is called by the FIRQ handler during CONIN sleep.
        lbsr    LocalIRQCollect
        ldb     LocalIRQTail
        cmpb    LocalIRQHead
        beq     LkfNoKey
        ldx     #LocalIRQFIFO
        lda     b,x
        incb
        andb    #$1F
        stb     LocalIRQTail
        cmpa    #$1E
        beq     LkfUp
        cmpa    #$1F
        beq     LkfDown
        cmpa    #$1D
        beq     LkfLeft
        cmpa    #$1C
        beq     LkfRight
        bra     LkfOK
LkfLegacy
        lda     #SUB_INKEY2
        clrb
        lbsr    LocalSubCall
        bcs     LkfFail
LkfResult
        lda     >FM11_SUB_SHARED+3
        beq     LkfAscii
        cmpa    #$01
        bne     LkfNoKey
        lda     >FM11_SUB_SHARED+4
        cmpa    #$14
        beq     LkfDelete
        cmpa    #$16
        beq     LkfUp
        cmpa    #$17
        beq     LkfDown
        cmpa    #$18
        beq     LkfLeft
        cmpa    #$19
        beq     LkfRight
        bra     LkfNoKey
LkfDelete
        lda     #$7F
        bra     LkfOK
LkfUp
        ldb     #'A
        bra     LkfCursor
LkfDown
        ldb     #'B
        bra     LkfCursor
LkfRight
        ldb     #'C
        bra     LkfCursor
LkfLeft
        ldb     #'D
LkfCursor
        lda     #'[
        sta     LocalKeySeq1
        stb     LocalKeySeq2
        lda     #2
        sta     LocalKeySeqCount
        lda     #$1B
        bra     LkfOK
LkfAscii
        lda     >FM11_SUB_SHARED+4
        bra     LkfOK
LkfNoKey
        clra
LkfOK
        andcc   #$FE
        puls    b,x,pc
LkfFail
        clra
        orcc    #$01
        puls    b,x,pc

* Flag 12 event delivery, using the same cooked-key mode as CP/M-86.
* Cold boot only: native vectors and FIFO survive WBOOT.
LocalIRQInit
        clr     LocalIRQEnabled
        clr     LocalIRQHead
        clr     LocalIRQTail
        ldd     #LocalIRQHandler
        std     >$FFF6
        lda     >$FD04
        bita    #1
        beq     LiMode
        sta     >$FD04
LiMode
        lda     #$0E
        ldb     #8
        lbsr    LocalSubCall
        bcs     LiFail
        lda     #$0F
        ldb     #12
        lbsr    LocalSubCall
        bcs     LiFail
        tst     >FM11_SUB_SHARED
        bne     LiFail
        inc     LocalIRQEnabled
        rts
LiFail
        lda     #$0E
        ldb     #12
        lbsr    LocalSubCall
        rts

* CWAI has already saved a full frame. Keep F masked in the return
* frame so only the blocking CONIN path accepts native FIRQ.
LocalIRQHandler
        lbsr    LocalIRQCollect
        lda     ,s
        ora     #$40
        sta     ,s
        rti

* Read-to-clear FD04, then stable event bytes, then write ACK.
* FIRQ is masked in both caller contexts. Drop newest if FIFO full.
LocalIRQCollect
        lda     >$FD04
        bita    #1
        beq     LicDone
        lda     >$FD20
        ldb     >$FD22
        bita    #8
        beq     LicAck
        lda     >$FD21
        bita    #1
        bne     LicAck
        pshs    b
        ldb     LocalIRQHead
        tfr     b,a
        inca
        anda    #$1F
        cmpa    LocalIRQTail
        beq     LicFull
        sta     LocalIRQHead
        ldx     #LocalIRQFIFO
        lda     ,s
        sta     b,x
LicFull
        leas    1,s
LicAck
        sta     >$FD04
LicDone
        rts

        include "track_cache.inc"

* ResolveLogicalDrive already validates the drive number.
ValidateRecordRequest
        lbsr    ResolveLogicalDrive
        bcs     VrrDone
        lbsr    DecodeLogicalSector
        bcs     VrrDone
        lbra    ValidateDmaRange
VrrDone
        rts

ResolveLogicalDrive
        lda     MBOX_DRIVE
        cmpa    #8
        bhi     RldBad
        beq     RldHdd
        anda    #$03
        sta     PhysDrive
        lda     MBOX_DRIVE
        anda    #$04
        lsra
        lsra
        sta     PhysIs2HD
        andcc   #$FE
        rts
RldHdd
        lbsr    HddEnsure
        bcs     RldBad
        clr     PhysDrive
        lda     #2
        sta     PhysIs2HD
        andcc   #$FE
        rts
RldBad
        orcc    #$01
        rts

ValidateDmaRange
        ldd     MBOX_DMA_H
        cmpd    #$FB80
        bhi     VdmBad
        andcc   #$FE
        rts
VdmBad
        orcc    #$01
        rts

DecodeLogicalSector
        lda     PhysIs2HD
        cmpa    #2
        lbeq    HddDecode
        lda     MBOX_TRACK_H
        bne     DlsBad
        lda     MBOX_TRACK_L
        sta     PhysTrack
        lda     MBOX_SECTOR_H
        bne     DlsBad
        ldb     MBOX_SECTOR_L
        lda     PhysIs2HD
        bne     Dls2HD

        lda     PhysTrack
        cmpa    #40
        bhs     DlsBad
        cmpb    #64
        bhs     DlsBad
        clr     PhysSide
        cmpb    #32
        blo     DlsHaveSide
        inc     PhysSide
        subb    #32
        bra     DlsHaveSide

Dls2HD
        lda     PhysTrack
        cmpa    #77
        bhs     DlsBad
        cmpb    #128
        bhs     DlsBad
        clr     PhysSide
        cmpb    #64
        blo     DlsHDRecord
        inc     PhysSide
        subb    #64
DlsHDRecord
        tfr     b,a
        anda    #7
        sta     PhysHalf
        lsrb
        lsrb
        lsrb
        bra     DlsPhysical

DlsHaveSide
        tfr     b,a
        anda    #$01
        sta     PhysHalf
        lsrb
DlsPhysical
        incb
        stb     PhysSector
        andcc   #$FE
        rts
DlsBad
        orcc    #$01
        rts

* Physical positions are independent of CP/M's logical track and cache.
* Each controller has four drives. $FF means RESTORE is required.
FdcInvalidatePositions
        ldx     #MiniCylinder
        ldb     #8
        lda     #$FF
FipLoop
        sta     ,x+
        decb
        bne     FipLoop
        rts

* D0 while idle selects Type-I status without moving the head.
* A=0/1/2 (OK/error/write protected), carry set on error.
FdcCheckWrite
        lda     PhysIs2HD
        cmpa    #2
        beq     FcwOK
        ldx     #MINIFDC_STATUS
        lda     PhysDrive
        ora     #MINIFDC_MOTOR
        tst     PhysIs2HD
        beq     FcwSelect
        ldx     #STDFDC_STATUS
        lda     PhysDrive
FcwSelect
        sta     5,x
        lbsr    DiskTimerStart
FcwIdle
        lda     ,x
        bita    #FDC_ST_BUSY
        beq     FcwProbe
        lbsr    DiskTimerPending
        beq     FcwIdle
        lda     #1
        orcc    #1
        rts
FcwProbe
        lda     #$D0
        sta     ,x
        ldb     #32
FcwDelay
        decb
        bne     FcwDelay
        lda     ,x
        bita    #FDC_ST_WRPROT
        beq     FcwOK
        lda     #2
        orcc    #1
        rts
FcwOK
        clra
        rts

WriteProtectMsg
        fcb     13,10
        fcc     "Write protected"
        fcb     13,10,0

* Only drive selection/motor and density-line control differ.
* FdcPorts: X=6844 address/count base, Y=MB8877A register base.
FdcPorts
        ldx     #DMA0_ADDR_H
        ldy     #MINIFDC
        tst     PhysIs2HD
        beq     FpDone
        ldx     #DMA1_ADDR_H
        ldy     #STDFDC
FpDone
        rts

* X=position byte for the selected physical floppy; A=unit number.
FdcPositionPtr
        ldx     #MiniCylinder
        tst     PhysIs2HD
        beq     FppUnit
        leax    4,x
FppUnit
        lda     PhysDrive
        anda    #3
        leax    a,x
        rts

FdcInvalidateDrive
        bsr     FdcPositionPtr
        lda     #$FF
        sta     ,x
        rts

* Select and position. Keep B/U; return X=DMA address, Y=FDC base on
* success, Y=FDC base on failure. DMA is disabled for all Type I commands.
FdcSelect
        pshs    b
        ldb     PhysIs2HD
        ldx     #DMA0_MODE
        clr     b,x
        bsr     FdcPorts
        bsr     FdcPositionPtr
        tst     PhysIs2HD
        bne     FsDrive
        ora     #MINIFDC_MOTOR
FsDrive
        sta     5,y
        lda     PhysSide
        anda    #1
        tst     PhysIs2HD
        beq     FsSide
        ora     #$40
FsSide
        sta     4,y
        lda     7,y
        lda     ,x
        cmpa    #$FF
        bne     FsKnown
        lda     #FDC_CMD_RESTORE
        sta     ,y
        bsr     FdcWaitType1
        bcs     FsFail
        lda     1,y
        bne     FsFail
        clr     ,x
FsKnown
        lda     ,x
        sta     1,y
        cmpa    PhysTrack
        beq     FsReady
        lda     PhysTrack
        sta     3,y
        lda     #FDC_CMD_SEEK
        sta     ,y
        bsr     FdcWaitType1
        bcs     FsFail
        lda     1,y
        cmpa    PhysTrack
        bne     FsFail
        sta     ,x
FsReady
        lda     PhysSector
        sta     2,y
        lbsr    FdcPorts
        andcc   #$FE
        puls    b,pc
FsFail
        lda     #$FF
        sta     ,x
        orcc    #1
        puls    b,pc

* Type I status: INDEX is not DRQ. Preserve X/Y/U.
FdcWaitType1
        pshs    x,u
        lbsr    DiskTimerStart
FwtWait
        lda     ,y
        bita    #FDC_ST_BUSY
        beq     FwtDone
        lbsr    DiskTimerPending
        beq     FwtWait
        bra     FwtFail
FwtDone
        bita    #FDC_SEEKERR
        bne     FwtFail
        lda     7,y
        andcc   #$FE
        puls    x,u,pc
FwtFail
        lda     7,y
        orcc    #1
        puls    x,u,pc

* A=bank, B=channel; set bank and return X=mode register.
* Works for all three disk DMA channels.
DmaBankMode
        ldx     #DMA0_BANK
        sta     b,x
        ldx     #DMA0_MODE
        abx
        rts

FdcSectorSize
        ldd     #256
        tst     PhysIs2HD
        beq     FssDone
        ldd     #1024
FssDone
        rts
FdcReadSector
        pshs    b,y
        lbsr    FdcSelect
        bcs     FrsFailAck
* Successful Type II reads do not move the head. Keep the cylinder
* established by FdcSelect, just as for WRITE and raw sector I/O.
* DiskRetry invalidates the selected drive on any failed transfer.
        lda     7,y
        ldd     #PhysBuf+IOSERVER_PHYS_DELTA
        std     ,x
        lbsr    FdcSectorSize
        std     2,x
        ldb     PhysIs2HD
        lda     #$01
        bsr     DmaBankMode
        lda     #DMA_READ_MODE
        sta     ,x
        lda     #FDC_CMD_READSEC
        sta     ,y
        lbsr    FcrReadWait
        bcs     FrsFail
        clr     ,x
        lda     7,y
        andcc   #$FE
        puls    b,y,pc
FrsFail
        clr     ,x
        lda     #$D0
        sta     ,y
FrsFailAck
        lda     7,y
        orcc    #1
        puls    b,y,pc

* Retry ordinary cached sector I/O only; raw FORMAT stays single-attempt.

DiskReadRetry
        ldx     #FdcReadSector
        lda     PhysIs2HD
        cmpa    #2
        bne     DiskRetry
        ldx     #HddReadSector
        bra     DiskRetry
DiskWriteRetry
        ldx     #FdcWriteCacheRun
        lda     PhysIs2HD
        cmpa    #2
        bne     DiskRetry
        ldx     #HddWriteCacheRun
DiskRetry
        pshs    x
        lda     #3
        pshs    a
DiskRetryLoop
        clr     FdcLastError
        ldb     CacheRunCount   * HDD write callback needs count on every try
        jsr     [1,s]
        bcc     DiskRetryDone
        lda     PhysIs2HD
        cmpa    #2
        beq     DiskRetryHdd
* FDC: recover also from failed RESTORE/SEEK, even on the last attempt.
        lbsr    FdcPorts
        ldx     #DMA0_MODE
        ldb     PhysIs2HD
        clr     b,x
        lda     #$D0
        sta     ,y
        lda     ,y
        lbsr    FdcInvalidateDrive
        lda     FdcLastError
        bita    #FDC_ST_WRPROT
        bne     DiskRetryFail
        bra     DiskRetryNext
DiskRetryHdd
* The MDC result is drained by HddWaitResult. No new command unless
* command-ready; do not send FDC recovery commands to the MDC.
        lda     MDC_CMD
        bita    #$80
        beq     DiskRetryFail
DiskRetryNext
        dec     ,s
        bne     DiskRetryLoop
DiskRetryFail
        orcc    #1
DiskRetryDone
        leas    3,s
        rts

* Cache-window physical sector offset within its DMA bank.
CacheDmaAddress
        lda     CacheSlot
        lsla
        lsla
        lsla
        lsla
        lsla
        adda    #((CACHE_PAGE_BASE&$0F)*16)
        adda    CacheIndex
        clrb
        rts

FdcWriteCacheRun
        lbsr    FdcSelect
        lbcs    FcrSelectFail
FcrSetup
        lda     7,y             * acknowledge stale IRQ
        bsr     CacheDmaAddress
        std     ,x
        lbsr    FdcSectorSize
        std     2,x
        ldb     PhysIs2HD       * 0/1
        lda     #(CACHE_PAGE_BASE/16)
        lbsr    DmaBankMode
        lda     #DMA_WRITE_MODE
        sta     ,x
        lda     #FDC_CMD_WRITESEC
        sta     ,y
        lbsr    FcrSectorWait
        bcs     FcrAbort
        clr     ,x
        lda     7,y
        andcc   #$FE
        rts
FcrAbort
        clr     ,x
        lda     #$D0
        sta     ,y
        lda     7,y
        lbsr    FdcInvalidateDrive
FcrSelectFail
        orcc    #1
        rts
* Wait for DEND, zero remaining byte count and FDC idle.
* B/R is not an error bit. DEND is read-to-clear.
* X = DMA mode register, Y = FDC status/command register.
* A=Type II command (READ/WRITE, single or multi). Bit 5 selects WRITE.
FcrSectorWait
        bita    #$20
        bne     FcrWait
FcrReadWait
        lda     #FDC_READERR
        bra     FcrWaitMask
FcrWait
        lda     #FDC_WRITEERR
FcrWaitMask
        pshs    a,u
        lbsr    DiskTimerStart
FcrPoll
        lda     ,y
        bita    ,s
        bne     FcrStatusError
        lda     ,x
        bita    #DMA_COMPLETE
        bne     FcrFinish
        lbsr    DiskTimerPending
        beq     FcrPoll
        bra     FcrError
FcrStatusError
        anda    ,s
        sta     FdcLastError
FcrError
        orcc    #1
        puls    a,u,pc
* DE is read-to-clear: do not return to the DMA polling loop.
FcrFinish
        bsr     DmaRemaining
        bne     FcrError
FcrIdle
        lda     ,y
        bita    ,s
        bne     FcrStatusError
        bita    #FDC_ST_BUSY
        beq     FcrSuccess
        lbsr    DiskTimerPending
        beq     FcrIdle
        bra     FcrError
FcrSuccess
        andcc   #$FE
        puls    a,u,pc

* X=6844 mode register for CH0/1/2. Z set iff byte count is zero.
* Does NOT read the read-to-clear DEND latch. Clobbers D/U, not X/Y.
DmaRemaining
        tfr     x,d
        subb    #$50
        lslb
        lslb
        ldu     #DMA0_COUNT_H
        leau    b,u
        lda     ,u
        ora     1,u
        rts

SrwCopy
        ldd     WBootDest
        std     MBOX_DMA_H
        clr     PhysHalf
        lbsr    CopyReadHalfToDma
        bcs     SrwFail
        ldd     WBootDest
        addd    #128
        std     MBOX_DMA_H
        lda     #1
        sta     PhysHalf
        lbsr    CopyReadHalfToDma
SrwFail
        rts

InitBootSystemRead
        lda     BOOTDRV
        sta     MBOX_DRIVE
        lbsr    ResolveLogicalDrive
        bcs     InitBootFail
        lda     PhysIs2HD
        cmpa    #2
        beq     InitBootHdd
        lda     #SYSTEM_TRACK
        sta     PhysTrack
        clr     PhysSide
        lda     #1
        sta     PhysSector
        ldx     #CPM_SYSTEM_DEST
        stx     WBootDest
        andcc   #$FE
        rts
InitBootHdd
        clr     PhysTrack
        clr     PhysSide
        lda     #27             * LBA26, one-based physical sector
        sta     PhysSector
        ldx     #CPM_SYSTEM_DEST
        stx     WBootDest
        andcc   #$FE
InitBootFail
        rts

ColdBootLoadSystem
        ldu     #CPM_SYSTEM_SECTORS
        bra     ReloadSystem
WarmBootReload
        ldu     #CPM_WBOOT_SECTORS
ReloadSystem
        lbsr    InitBootSystemRead
        lbcs    ReloadFail
        lda     PhysIs2HD
        cmpa    #2
        lbeq    ReloadHdd
        tsta
        lbne    ReloadHD
* Use the same single-sector direct DMA path as RAW READ. U is the
* remaining system sector count; RawFdcOnce uses U for the DMA mode.
        lda     #MBCMD_RAW_READ
        sta     RawOp
        ldd     #256
        std     RawLength
ReloadFloppy
        pshs    u
        lbsr    RawFdcOnce
        puls    u
        lbcs    ReloadFail
        leau    -1,u
        cmpu    #0
        lbeq    ReloadDone
        ldx     WBootDest
        leax    256,x
        stx     WBootDest
        inc     PhysSector
        tst     PhysIs2HD
        bne     ReloadFloppy
        lda     PhysSector
        cmpa    #17
        blo     ReloadFloppy
        lda     #1
        sta     PhysSector
        sta     PhysSide
        bra     ReloadFloppy
ReloadHD
        lbsr    FdcReadSector
        lbcs    ReloadFail
        clr     PhysHalf
ReloadHDRecord
        ldd     WBootDest
        std     MBOX_DMA_H
        pshs    u
        lbsr    CopyReadHalfToDma
        puls    u
        lbcs    ReloadFail
        ldd     WBootDest
        addd    #128
        std     WBootDest
        inc     PhysHalf
        lda     PhysHalf
        bita    #1
        bne     ReloadHDRecord
        leau    -1,u
        cmpu    #0
        lbeq    ReloadDone
        cmpa    #8
        blo     ReloadHDRecord
        inc     PhysSector
        bra     ReloadHD
ReloadHdd
        lbsr    HddReadWBoot
        lbcs    ReloadFail
        ldx     WBootDest
        leax    256,x
        stx     WBootDest
        leau    -1,u
        cmpu    #0
        lbeq    ReloadDone
        inc     PhysSector
        lbsr    HddAdvanceBoot
        bra     ReloadHdd
ReloadDone
        andcc   #$FE
        rts
ReloadFail
        orcc    #1
        rts


MapZ80DmaWindow
        lda     MMR_PAGE_C
        sta     SavedMmrC
        ldy     MBOX_DMA_H
        tfr     y,d
        lsra
        lsra
        lsra
        lsra
        sta     MMR_PAGE_C
        tfr     y,d
        anda    #$0F
        ora     #$C0
        tfr     d,y
        rts

RestoreZ80Window
        lda     SavedMmrC
        sta     MMR_PAGE_C
        rts

CopyReadHalfToDma
        lbsr    ValidateDmaRange
        bcs     CrhBad
        lbsr    MapZ80DmaWindow
        ldx     #PhysBuf
        lda     PhysHalf
        ldb     #128
        mul
        leax    d,x
CrhSourceReady
        ldb     #128
CrhLoop
        lda     ,x+
        sta     ,y+
        decb
        beq     CrhDone
        cmpy    #Z80_WINDOW_END
        bne     CrhLoop
        inc     MMR_PAGE_C
        ldy     #Z80_WINDOW_BASE
        bra     CrhLoop
CrhDone
        lbsr    RestoreZ80Window
        andcc   #$FE
        rts
CrhBad
        orcc    #$01
        rts

CopyDmaToWriteHalf
        lbsr    ValidateDmaRange
        bcs     CwhBad
        lbsr    MapZ80DmaWindow
        ldx     #PhysBuf
        lda     PhysHalf
        ldb     #128
        mul
        leax    d,x
CwhDestReady
        ldb     #128
CwhLoop
        lda     ,y+
        sta     ,x+
        decb
        beq     CwhDone
        cmpy    #Z80_WINDOW_END
        bne     CwhLoop
        inc     MMR_PAGE_C
        ldy     #Z80_WINDOW_BASE
        bra     CwhLoop
CwhDone
        lbsr    RestoreZ80Window
        andcc   #$FE
        rts
CwhBad
        orcc    #$01
        rts

* PTM timer 3: 19200 Hz / 8, continuous, no IRQ.
* Latch 35999 = 15 s. Explicitly acknowledge stale timeout; status bit 2 is sticky.
DiskTimerStart
        pshs    cc,d
        ldd     #35999
        bra     TimerLoad
SubTimerStart
        pshs    cc,d
        ldd     #1199           * 1200 ticks / 2400 Hz = 0.5 s
TimerLoad
        orcc    #$50
        std     >$FD3E
        lda     >$FD39          * acknowledge any stale T3 timeout
        lda     >$FD3E          * status then counter MSB clears flag
        puls    cc,d,pc
DiskTimerPending
        pshs    a
        lda     >$FD39
        bita    #4
        puls    a,pc

        include "hdd.inc"
        include "raw_disk.inc"

TrampolineTemplate
        lda     #$01
        sta     >CPUCTL
        nop
        jmp     ServiceLoop
TrampolineTemplateEnd

FdcLastError    rmb     1
MiniCylinder    rmb     4
StdCylinder     rmb     4
PhysTrack       rmb     1       * HDD side-track low byte
PhysSide        rmb     1       * HDD side-track high byte
PhysSector      rmb     1
PhysHalf        rmb     1
PhysDrive       rmb     1
PhysIs2HD       rmb     1       * 0=2D, 1=2HD, 2=HDD
WBootDest       rmb     2
SavedMmrC       rmb     1
LocalIRQEnabled rmb     1
LocalIRQHead    rmb     1
LocalIRQTail    rmb     1
LocalIRQFIFO    rmb     32
LocalKeyValid   rmb     1
LocalKeyChar    rmb     1
LocalKeySeqCount rmb    1
LocalKeySeq1    rmb     1
LocalKeySeq2    rmb     1
AnsiState       rmb     1
AnsiParam       rmb     1
AnsiPrivate     rmb     1
AnsiP1          rmb     1
AnsiP2          rmb     1
                rmb     6       * eight contiguous CSI parameters
CurRow          rmb     1
CurCol          rmb     1
SaveRow         rmb     1
SaveCol         rmb     1
TmpRow          rmb     1
TmpCol          rmb     1
WorkRow         rmb     1
WorkCol         rmb     1
NativeAttr      rmb     1
* Window tags: logical drive (0..8), FDD cylinder/side or HDD track low/high.
CacheUsed       rmb     2
CacheDrive      rmb     2
CacheTrack      rmb     2
CacheSide       rmb     2
CacheNext       rmb     1
CacheSlot       rmb     1
CacheIndex      rmb     1
CacheValidMap   rmb     8       * two 32-bit maps
CacheDirtyMap   rmb     8
CacheFlushSlot  rmb     1
RawOp           rmb     1
RawN            rmb     1
RawHeads        rmb     1
RawSpt          rmb     1
RawTracks       rmb     2
RawLength       rmb     2
HddRaw          rmb     1
HddRunCount     rmb     1
CacheRunCount   rmb     1
HddReady        rmb     1
HddHeads        rmb     1
HddTotalTracks  rmb     2
HddDsm          rmb     2
HddLba          rmb     3
HddResult       rmb     10
* Emit a final byte so the binary-size check includes trailing workspace.
IoServerEndMarker fcb   0

