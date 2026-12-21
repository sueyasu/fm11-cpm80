* Public RAW_DISK_API. Direct physical DMA to Z80 bank zero.
RawService
        cmpb    #MBCMD_CPU_TYPE
        bne     RawDisk
        clr     MBOX_DATA
        andcc   #$FE
        rts
RawDisk
        stb     RawOp
        lbsr    RawDecode
        lbcs    RawDone
        lda     RawOp
        cmpa    #MBCMD_RAW_GEOM
        bne     RawTransfer
        ldd     RawTracks
        std     MBOX_TRACK_H
        lda     RawSpt
        ldb     RawN
        std     MBOX_SECTOR_H
        lda     RawHeads
        sta     MBOX_DATA
        andcc   #$FE
        rts
RawTransfer
        ldd     MBOX_DMA_H
        cmpd    #$0100
        lblo    RawBad
        addd    RawLength
        lbcs    RawBad
        cmpd    #$DC00
        lbhi    RawBad
        lbsr    CacheResetRaw
        lbcs    RawDone
        lbsr    RawDecode
        lbcs    RawDone
        lda     PhysIs2HD
        cmpa    #2
        lbeq     RawHdd
        ifeq    MULTI_SECTOR
* Validate the complete request above; split only FDD READ/WRITE.
* Keep the public mailbox unchanged and preserve WRITE TRACK length.
        ldd     MBOX_DMA_H
        std     WBootDest
        lda     RawOp
        cmpa    #MBCMD_RAW_FORMAT
        beq     RawFdcOnce
        lda     MBOX_SECTOR_H
        inca
        sta     CacheRunCount
        ldd     #256
        tst     RawN
        bne     RawSingleSize
        ldd     #128
RawSingleSize
        std     RawLength
RawSingleLoop
        lbsr    RawFdcOnce
        bcs     RawSingleDone
        dec     CacheRunCount
        beq     RawSingleDone
        ldd     WBootDest
        addd    RawLength
        std     WBootDest
        inc     PhysSector
        bra     RawSingleLoop
RawSingleDone
        rts
RawFdcOnce
        lda     PhysIs2HD
        endc
        tsta
        bne     RawStd
        lbsr    MiniFdcSelect
        lbcs    RawDone
        ldx     #DMA0_ADDR_H
        ldy     #MINIFDC
        ldu     #DMA0_MODE
        clr     DMA0_BANK
        bra     RawFdc
RawStd
        lbsr    StdFdcSelect
        lbcs    RawDone
        ldx     #DMA1_ADDR_H
        ldy     #STDFDC
        ldu     #DMA1_MODE
        clr     DMA1_BANK
RawFdc
        clr     ,u
        ifne    MULTI_SECTOR
        ldd     MBOX_DMA_H
        else
        ldd     WBootDest
        endc
        std     ,x
        ldd     RawLength
        std     2,x
        ldb     #FDC_CMD_READSEC
        lda     RawOp
        cmpa    #MBCMD_RAW_READ
        beq     RawStartRead
        lda     #DMA_WRITE_MODE
        ldb     #FDC_CMD_WRITESEC
        pshs    a
        lda     RawOp
        cmpa    #MBCMD_RAW_FORMAT
        bne     RawStartWrite
        ldb     #$F0
RawStartWrite
        puls    a
        bra     RawStart
RawStartRead
        lda     #DMA_READ_MODE
RawStart
        sta     ,u
        ifne    MULTI_SECTOR
        lda     MBOX_SECTOR_H
        beq     RawIssue
        cmpb    #$F0
        beq     RawIssue
        orb     #$10
RawIssue
        endc
        stb     ,y
        tfr     u,x
        cmpb    #$F0
        bne     RawWaitDma
        bsr     RawWaitTrack
        bra     RawWaitDone
RawWaitDma
        lbsr    FcrWait
RawWaitDone
        bcs     RawFdcBad
        bra     RawFdcComplete
* WRITE TRACK ends at INDEX. Require the final data CRC token, not
* consumption of gap padding. DMA counts are byte counts on the 6844.
RawWaitTrack
        pshs    u
        ldu     #8
        ldb     #16
RawTrackDelay
        decb
        bne     RawTrackDelay
RawTrackOuter
        ldx     #$FFFF
RawTrackPoll
        lda     ,y
        bita    #$E4
        bne     RawTrackFail
        bita    #3
        beq     RawTrackCount
        leax    -1,x
        bne     RawTrackPoll
        leau    -1,u
        cmpu    #0
        bne     RawTrackOuter
RawTrackFail
        orcc    #1
        puls    u,pc
RawTrackCount
        puls    u
        lda     ,u
        clr     ,u
        cmpy    #STDFDC
        beq     RawTrackHD
        ldd     DMA0_COUNT_H
        cmpd    #6400-(128+16*338-22)
        bra     RawTrackCheck
RawTrackHD
        ldd     DMA1_COUNT_H
        tst     RawN
        beq     RawTrackFM
        cmpd    #10900-(128+26*338-22)
        bra     RawTrackCheck
RawTrackFM
        cmpd    #10900-4418
RawTrackCheck
        bhi     RawTrackBad
        andcc   #$FE
        rts
RawTrackBad
        orcc    #1
        rts
RawFdcComplete
        andcc   #$FE
        bra     RawFdcExit
RawFdcBad
        clr     ,u
        lda     #$D0
        sta     ,y
        orcc    #1
        * A failed command leaves the physical position uncertain.
        * Preserve success/failure carry while invalidating positions.
        pshs    cc
        lbsr    FdcInvalidatePositions
        puls    cc
RawFdcExit
        pshs    cc
        clr     ,u
        lda     7,y
        puls    cc,pc
RawHdd
        inc     HddRaw
        lda     RawOp
        cmpa    #MBCMD_RAW_READ
        bne     RawHddWrite
        lbsr    HddReadSector
        bra     RawHddExit
RawHddWrite
        lbsr    HddWriteSector
RawHddExit
        pshs    cc
        clr     HddRaw
        puls    cc
RawDone
        rts
RawBad
        orcc    #1
        rts

RawDecode
        lbsr    ResolveLogicalDrive
        lbcs     RawBad
        lda     #1
        sta     RawN
        lda     #2
        sta     RawHeads
        ldd     #256
        std     RawLength
        lda     PhysIs2HD
        beq     RawMiniGeom
        cmpa    #1
        beq     RawStdGeom
        ldd     HddTotalTracks
        std     RawTracks
        lda     HddHeads
        sta     RawHeads
        lda     #32
        bra     RawSetSpt
RawMiniGeom
        ldd     #80
        std     RawTracks
        lda     #16
        bra     RawSetSpt
RawStdGeom
        ldd     #154
        std     RawTracks
        ldd     MBOX_TRACK_H
        bne     RawStdNormal
        clr     RawN
        ldd     #128
        std     RawLength
RawStdNormal
        lda     #26
RawSetSpt
        sta     RawSpt
        ldd     MBOX_TRACK_H
        cmpd    RawTracks
        lbhs     RawBad
        lda     PhysIs2HD
        cmpa    #2
        beq     RawHddTrack
        ldb     MBOX_TRACK_L
        tfr     b,a
        anda    #1
        sta     PhysSide
        lsrb
        stb     PhysTrack
        bra     RawCheckOp
RawHddTrack
        ldd     MBOX_TRACK_H
        sta     PhysSide
        stb     PhysTrack
RawCheckOp
        lda     RawOp
        cmpa    #MBCMD_RAW_GEOM
        lbeq     RawDecodeOk
        cmpa    #MBCMD_RAW_FORMAT
        bne     RawSector
        lda     PhysIs2HD
        cmpa    #2
        lbeq     RawBad
        tsta
        beq     RawFormatMini
        ldd     #10900
        bra     RawFormatLen
RawFormatMini
        ldd     #6400
RawFormatLen
        std     RawLength
        lda     #1
        sta     PhysSector
        lbra     RawDecodeOk
RawSector
        ldd     MBOX_SECTOR_H
        tstb
        lbeq     RawBad
        cmpb    RawSpt
        lbhi     RawBad
        stb     PhysSector
* High byte is additional sector count (zero retains old ABI).
        tsta
        beq     RawDecodeOk
        ldb     PhysIs2HD
        cmpb    #2
        lbeq    RawBad
        lda     MBOX_SECTOR_H
        adda    PhysSector
        lbcs    RawBad
        cmpa    RawSpt
        lbhi    RawBad
        lda     MBOX_SECTOR_H
        inca
        ldb     RawN
        bne     RawRun256
        ldb     #128
        mul
        bra     RawRunStore
RawRun256
        clrb
RawRunStore
        std     RawLength
RawDecodeOk
        andcc   #$FE
        rts
