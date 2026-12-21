* FM-11 resident 6809 I/O service.
*
* The service is linked at logical $D000 with $D000-$EFFF reserved as an
* 8 KiB resident window.  The IPL currently loads the image at physical
* $10000 and maps logical $D000-$DFFF to physical $10000-$10FFF; logical
* $E000-$EFFF maps to physical $11000-$11FFF. The image including
* workspace may occupy D000-E7FF; E800-E8FF is private DMA workspace; E900-EFFF is the stack.
*
* A on entry identifies the boot floppy family: 0=2D Mini FDC, 1=2HD
* Standard FDC.  A:-D: always map to 2D and E:-H: to 2HD.

        include "fm11.inc"
        ifndef  MULTI_SECTOR
MULTI_SECTOR equ 0
        endc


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
* One window holds up to 32 physical 256-byte sectors.  Lazy fill/write-back.
CACHE_PAGE_BASE equ    $12
CACHE_MAX_SECTORS equ  32
* Private E800-EFFF maps to physical 11800-11FFF; never use CP/M TPA.
PhysBuf             equ $E800   * 256-byte DMA scratch, not loaded from disk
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
* The loop count is retained, but the wall-clock timeout is CPU-dependent.
ServiceSerialMirror
        ldx     #SER_MIRROR_WAIT
SerialMirrorWait
        lda     >FM11_SER_STAT
        bita    #I8251_TXRDY
        bne     SerialSend
        leax    -1,x
        bne     SerialMirrorWait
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
        ldx     #SUB_WAIT_MAX
LpcWaitReady
        lda     >CPUCTL
        bpl     LpcHalt
        leax    -1,x
        bne     LpcWaitReady
        lbra    LpcFail
LpcHalt
        lda     #SUB_HALT
        sta     >CPUCTL
        ldx     #SUB_WAIT_MAX
LpcWaitHalt
        lda     >CPUCTL
        bmi     LpcInstall
        leax    -1,x
        bne     LpcWaitHalt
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
        ldx     #SUB_WAIT_MAX
LpcWaitDone
        lda     >CPUCTL
        bpl     LpcDone
        leax    -1,x
        bne     LpcWaitDone
LpcFail
        leas    4,s
        orcc    #$01
        puls    a,b,x,y,pc
LpcDone
        leas    4,s
        andcc   #$FE
        puls    a,b,x,y,pc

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

ValidateDiskRequest
        lda     MBOX_DRIVE
        cmpa    #8
        bhi     VdrBad
        andcc   #$FE
        rts
VdrBad
        orcc    #$01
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
        ldx     #MINIFDC
        stx     PhysFdcBase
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
        cmpb    #104
        bhs     DlsBad
        ldx     #STDFDC
        stx     PhysFdcBase
        clr     PhysSide
        cmpb    #52
        blo     DlsHaveSide
        inc     PhysSide
        subb    #52

DlsHaveSide
        tfr     b,a
        anda    #$01
        sta     PhysHalf
        lsrb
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
        ldy     #$FFFF
FcwIdle
        lda     ,x
        bita    #FDC_ST_BUSY
        beq     FcwProbe
        leay    -1,y
        bne     FcwIdle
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

MiniFdcSelect
        clr     DMA0_MODE
        lda     PhysDrive
        anda    #$03
        ldx     #MiniCylinder
        leax    a,x
        ora     #MINIFDC_MOTOR
        sta     MINIFDC_DRIVE
        lda     PhysSide
        anda    #$01
        sta     MINIFDC_SIDE
        lda     MINIFDC_IRQ
        lda     ,x
        cmpa    #$FF
        bne     MpsKnown
        lda     #FDC_CMD_RESTORE
        sta     MINIFDC_STATUS
        lbsr    MiniFdcWaitType1
        bcs     MpsFail
        lda     MINIFDC_TRACK
        bne     MpsFail
        clr     ,x
MpsKnown
        lda     ,x
        sta     MINIFDC_TRACK
        cmpa    PhysTrack
        beq     MpsReady
        lda     PhysTrack
        sta     MINIFDC_DATA
        lda     #FDC_CMD_SEEK
        sta     MINIFDC_STATUS
        lbsr    MiniFdcWaitType1
        bcs     MpsFail
        lda     MINIFDC_TRACK
        cmpa    PhysTrack
        bne     MpsFail
        sta     ,x
MpsReady
        lda     PhysSector
        sta     MINIFDC_SECTOR
        andcc   #$FE
        rts
MpsFail
        lda     #$FF
        sta     ,x
        orcc    #$01
        rts

MiniFdcInvalidateDrive
        ldx     #MiniCylinder
        lda     PhysDrive
        anda    #$03
        leax    a,x
        lda     #$FF
        sta     ,x
        rts

MiniFdcWaitType1
        pshs    x,y
        ldy     #64
MftRetry
        ldx     #$FFFF
MftWait
        lda     MINIFDC_STATUS
        bita    #FDC_ST_BUSY
        beq     MftDone
        leax    -1,x
        bne     MftWait
        leay    -1,y
        bne     MftRetry
        bra     MftFail
MftDone
        bita    #FDC_SEEKERR
        bne     MftFail
        lda     MINIFDC_IRQ
        andcc   #$FE
        puls    x,y,pc
MftFail
        lda     MINIFDC_IRQ
        orcc    #$01
        puls    x,y,pc

MiniDmaSetupPrivate
        clr     DMA0_MODE
        tfr     x,d
        addd    #IOSERVER_PHYS_DELTA
        sta     DMA0_ADDR_H
        stb     DMA0_ADDR_L
        lda     #$01
        sta     DMA0_BANK
        sta     DMA0_COUNT_H
        clr     DMA0_COUNT_L
        rts

MiniFdcReadArmed
        lda     #DMA_READ_MODE
        sta     DMA0_MODE
        lda     #FDC_CMD_READSEC
        sta     MINIFDC_STATUS
        pshs    b,y
        ldx     #DMA0_MODE
        ldy     #MINIFDC_STATUS
        lbsr    FcrReadWait
        puls    b,y
        bcs     MfrFail
        clr     DMA0_MODE
        lbsr    MiniFdcInvalidateDrive
        lda     MINIFDC_IRQ
        andcc   #$FE
        rts
MfrFail
        clr     DMA0_MODE
        lda     #$D0
        sta     MINIFDC_STATUS
MfrFailAck
        lda     MINIFDC_IRQ
        orcc    #$01
        rts

MiniFdcReadSector
        lbsr    MiniFdcSelect
        lbcs    MfrFailAck
        lda     MINIFDC_IRQ
        ldx     #PhysBuf
        lbsr    MiniDmaSetupPrivate
        bra     MiniFdcReadArmed

StdFdcSelect
        clr     DMA1_MODE
        lda     PhysDrive
        anda    #$03
        ldx     #StdCylinder
        leax    a,x
        sta     STDFDC_DRIVE
        lda     PhysSide
        anda    #$01
        bne     SpsMfm
        tst     PhysTrack
        beq     SpsSide
SpsMfm
        ora     #$40
SpsSide
        sta     STDFDC_SIDE
        lda     STDFDC_IRQ
        lda     ,x
        cmpa    #$FF
        bne     SpsKnown
        lda     #FDC_CMD_RESTORE
        sta     STDFDC_STATUS
        lbsr    StdFdcWaitType1
        bcs     SpsFail
        lda     STDFDC_TRACK
        bne     SpsFail
        clr     ,x
SpsKnown
        lda     ,x
        sta     STDFDC_TRACK
        cmpa    PhysTrack
        beq     SpsReady
        lda     PhysTrack
        sta     STDFDC_DATA
        lda     #FDC_CMD_SEEK
        sta     STDFDC_STATUS
        lbsr    StdFdcWaitType1
        bcs     SpsFail
        lda     STDFDC_TRACK
        cmpa    PhysTrack
        bne     SpsFail
        sta     ,x
SpsReady
        lda     PhysSector
        sta     STDFDC_SECTOR
        andcc   #$FE
        rts
SpsFail
        lda     #$FF
        sta     ,x
        orcc    #$01
        rts

StdFdcInvalidateDrive
        ldx     #StdCylinder
        lda     PhysDrive
        anda    #$03
        leax    a,x
        lda     #$FF
        sta     ,x
        rts

StdFdcWaitType1
        pshs    x,y
        ldy     #64
SftRetry
        ldx     #$FFFF
SftWait
        lda     STDFDC_STATUS
        bita    #FDC_ST_BUSY
        beq     SftDone
        leax    -1,x
        bne     SftWait
        leay    -1,y
        bne     SftRetry
        bra     SftFail
SftDone
        bita    #FDC_SEEKERR
        bne     SftFail
        lda     STDFDC_IRQ
        andcc   #$FE
        puls    x,y,pc
SftFail
        lda     STDFDC_IRQ
        orcc    #$01
        puls    x,y,pc

StdDmaSetupPrivate
        clr     DMA1_MODE
        ldx     #PhysBuf
        tfr     x,d
        addd    #IOSERVER_PHYS_DELTA
        sta     DMA1_ADDR_H
        stb     DMA1_ADDR_L
        lda     #$01
        sta     DMA1_BANK
        sta     DMA1_COUNT_H
        clr     DMA1_COUNT_L
        rts

StdFdcReadSector
        lbsr    StdFdcSelect
        lbcs    SfrFailAck
        lbsr    StdFdcInvalidateDrive
        lda     STDFDC_IRQ
        lbsr    StdDmaSetupPrivate
        lda     #DMA_READ_MODE
        sta     DMA1_MODE
        lda     #FDC_CMD_READSEC
        sta     STDFDC_STATUS
        pshs    b,y
        ldx     #DMA1_MODE
        ldy     #STDFDC_STATUS
        lbsr    FcrReadWait
        puls    b,y
        bcs     SfrFail
        clr     DMA1_MODE
        lda     STDFDC_IRQ
        andcc   #$FE
        rts
SfrFail
        clr     DMA1_MODE
        lda     #$D0
        sta     STDFDC_STATUS
SfrFailAck
        lda     STDFDC_IRQ
        orcc    #$01
        rts

* All FDD cache write-back, including mixed-size boot side's bounce path.
* CacheRunCount is set by CacheFlushWindow. The boot side uses PhysBuf.
* Retry ordinary cached sector I/O only. The raw FORMAT API stays
* single-attempt. Never discard dirty data or advance the request on error.
FdcReadRetry
        ldx     #MiniFdcReadSector
        tst     PhysIs2HD
        beq     FdcRetry
        ldx     #StdFdcReadSector
        bra     FdcRetry
FdcWriteRetry
        ldx     #FdcWriteCacheRun
FdcRetry
        pshs    x
        lda     #3
        pshs    a
FdcRetryLoop
        clr     FdcLastError
        jsr     [1,s]
        bcc     FdcRetryDone
* Also recover from failed RESTORE/SEEK, before another command.
        tst     PhysIs2HD
        bne     FdcRetryHD
        clr     DMA0_MODE
        lda     #$D0
        sta     MINIFDC_STATUS
        lda     MINIFDC_STATUS
        lbsr    MiniFdcInvalidateDrive
        bra     FdcRetryCheck
FdcRetryHD
        clr     DMA1_MODE
        lda     #$D0
        sta     STDFDC_STATUS
        lda     STDFDC_STATUS
        lbsr    StdFdcInvalidateDrive
FdcRetryCheck
        lda     FdcLastError
        bita    #FDC_ST_WRPROT
        bne     FdcRetryFail
        dec     ,s
        bne     FdcRetryLoop
FdcRetryFail
        orcc    #1
FdcRetryDone
        leas    3,s
        rts

FdcWriteCacheRun
        lda     PhysIs2HD
        bne     FcrStd
        lbsr    MiniFdcSelect
        lbcs    FcrSelectFail
        ldx     #DMA0_ADDR_H
        ldy     #MINIFDC_STATUS
        bra     FcrSetup
FcrStd
        lbsr    StdFdcSelect
        lbcs    FcrSelectFail
        ldx     #DMA1_ADDR_H
        ldy     #STDFDC_STATUS
FcrSetup
        lda     7,y             * acknowledge stale IRQ
        lda     CacheSlot
        lsla
        lsla
        lsla
        lsla
        lsla
        adda    #((CACHE_PAGE_BASE&$0F)*16)
        adda    CacheIndex
        clrb
        pshs    d
        lda     PhysIs2HD
        cmpa    #1
        bne     FcrAddr
        lda     PhysTrack
        ora     PhysSide
        bne     FcrAddr
        ldd     #PhysBuf+IOSERVER_PHYS_DELTA
        std     ,s
FcrAddr
        puls    d
        std     ,x
        ifne    MULTI_SECTOR
        lda     CacheRunCount
        clrb
        else
        ldd     #256
        endc
        std     2,x
        ldb     PhysIs2HD       * 0/1
        ldx     #DMA0_BANK
        lda     #(CACHE_PAGE_BASE/16)
        sta     b,x
        ldx     #DMA0_MODE
        abx
        lda     #DMA_WRITE_MODE
        sta     ,x
        lda     #FDC_CMD_WRITESEC
        ifne    MULTI_SECTOR
        ldb     CacheRunCount
        cmpb    #1
        beq     FcrIssue
        ora     #$10
FcrIssue
        endc
        sta     ,y
        lbsr    FcrWait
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
        lda     PhysIs2HD
        bne     FcrInvalidateStd
        lbsr    MiniFdcInvalidateDrive
        bra     FcrSelectFail
FcrInvalidateStd
        lbsr    StdFdcInvalidateDrive
FcrSelectFail
        orcc    #1
        rts
* Wait for DEND, zero remaining byte count and FDC idle.
* B/R is not an error bit. DEND is read-to-clear.
* X = DMA mode register, Y = FDC status/command register.
FcrReadWait
        lda     #FDC_READERR
        bra     FcrWaitMask
FcrWait
        lda     #FDC_WRITEERR
FcrWaitMask
        pshs    a,u
        ldb     #8
FcrOuter
        ldu     #$FFFF
FcrPoll
        lda     ,y
        bita    ,s
        bne     FcrStatusError
        lda     ,x
        bita    #DMA_COMPLETE
        bne     FcrFinish
        leau    -1,u
        cmpu    #0
        bne     FcrPoll
        decb
        bne     FcrOuter
        bra     FcrError
FcrStatusError
        anda    ,s
        sta     FdcLastError
FcrError
        orcc    #1
        puls    a,u,pc
* DE is read-to-clear: do not return to the DMA polling loop.
FcrFinish
        ldu     #DMA0_COUNT_H
        cmpx    #DMA0_MODE
        beq     FcrCount
        ldu     #DMA1_COUNT_H
FcrCount
        lda     ,u
        ora     1,u
        bne     FcrError
        ldu     #$FFFF
FcrIdle
        lda     ,y
        bita    ,s
        bne     FcrStatusError
        bita    #FDC_ST_BUSY
        beq     FcrSuccess
        leau    -1,u
        cmpu    #0
        bne     FcrIdle
        bra     FcrError
FcrSuccess
        andcc   #$FE
        puls    a,u,pc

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
        bcs     ReloadFail
        lda     PhysIs2HD
        cmpa    #2
        beq     ReloadHdd
        ifne    MULTI_SECTOR
        tsta
        bne     ReloadFloppy
* 2D first side is always 16 sectors; remaining 6/10 on head 1.
        lda     #16
        sta     CacheRunCount
        lbsr    FdcBootRun
        bcs     ReloadFail
        leau    -16,u
        lda     #1
        sta     PhysSide
        ldd     #CPM_SYSTEM_DEST+$1000
        std     WBootDest
ReloadFloppy
        tfr     u,d
        stb     CacheRunCount
        lbra    FdcBootRun
        else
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
        bcs     ReloadFail
        leau    -1,u
        cmpu    #0
        beq     ReloadDone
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
        endc
ReloadHdd
        lbsr    HddReadWBoot
        bcs     ReloadFail
        ldx     WBootDest
        leax    256,x
        stx     WBootDest
        leau    -1,u
        cmpu    #0
        beq     ReloadDone
        inc     PhysSector
        lbsr    HddAdvanceBoot
        bra     ReloadHdd
ReloadDone
        andcc   #$FE
        rts
ReloadFail
        orcc    #1
        rts

        ifne    MULTI_SECTOR
* Direct DMA to bank zero, no mapping or bounce copy.
FdcBootRun
        lda     PhysIs2HD
        bne     FbrStd
        lbsr    MiniFdcSelect
        bcs     ReloadFail
        ldx     #DMA0_ADDR_H
        ldy     #MINIFDC_STATUS
        bra     FbrSetup
FbrStd
        lbsr    StdFdcSelect
        bcs     ReloadFail
        ldx     #DMA1_ADDR_H
        ldy     #STDFDC_STATUS
FbrSetup
        lda     7,y
        ldd     WBootDest
        std     ,x
        lda     CacheRunCount
        clrb
        std     2,x
        ldb     PhysIs2HD
        ldx     #DMA0_BANK
        clr     b,x
        ldx     #DMA0_MODE
        abx
        lda     #DMA_READ_MODE
        sta     ,x
        lda     #$90
        lbra    FcrIssue
        endc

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
        beq     CrhSourceReady
        leax    128,x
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
        beq     CwhDestReady
        leax    128,x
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
PhysFdcBase     rmb     2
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
