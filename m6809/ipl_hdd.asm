* FM-11 standard 6809 ROM loads HDD records 0-1 at $0400.
* Load LBA2-25 into physical $10000, map resident, enter with A=8 (I:).
        include "fm11.inc"
        org     $0400
start   orcc    #$50
        lds     #$2000
        lda     #1
        sta     >$FD39
        lda     #$80
        sta     >$FD38
        clr     >$FD39
        lda     #1
        sta     >$FD38
        lda     #$20
        sta     MDC_SELECT
        lda     #$11
        sta     MDC_CMD
        lda     #$70
        sta     MDC_DATA
        clr     MDC_DATA
        lbsr    WaitResult
        lbcs    fail
        ldx     #0
        lda     #2
        sta     sector
nextsec clr     DMA2_MODE
        lda     #1
        sta     DMA2_BANK
        stx     DMA2_ADDR_H
        ldd     #$0100
        std     DMA2_COUNT_H
        lda     #DMA_READ_MODE
        sta     DMA2_MODE
        lda     #$22
        sta     MDC_CMD
        clr     MDC_DATA
        clr     MDC_DATA
        clr     MDC_DATA
        clr     MDC_DATA
        clr     MDC_DATA
        lda     sector
        sta     MDC_DATA
        lda     #1
        sta     MDC_DATA
        clr     MDC_DATA
        lbsr    WaitResult
        bcs     fail
        lda     DMA2_MODE
        bita    #DMA_COMPLETE
        beq     fail
        lda     DMA2_COUNT_H
        ora     DMA2_COUNT_L
        bne     fail
        clr     DMA2_MODE
        leax    256,x
        inc     sector
        lda     sector
        cmpa    #26
        blo     nextsec
        clr     DMA2_BANK
        lda     MMR_CTRL
        anda    #$7F
        sta     MMR_CTRL
        clr     MMR_TASK
        ldx     #MMR_BASE
        clra
initmmr sta     ,x+
        inca
        cmpa    #16
        blo     initmmr
        lda     #IOSERVER_PAGE_D
        sta     MMR_PAGE_D
        lda     #IOSERVER_PAGE_E
        sta     MMR_PAGE_E
        lda     MMR_CTRL
        ora     #MMR_ENABLE
        sta     MMR_CTRL
        lda     #8
        jmp     $D000
fail    clr     DMA2_MODE
stop    bra     stop
WaitResult
        pshs    x
        lbsr    DiskTimerStart
wait    lda     MDC_CMD
        bita    #$40
        bne     ready
        lbsr    DiskTimerPending
        beq     wait
        orcc    #1
        puls    x,pc
ready   lda     MDC_DATA
        pshs    a
        ldb     #9
drain   lda     MDC_DATA
        decb
        bne     drain
        puls    a
        bita    #$80
        bne     bad
        andcc   #$FE
        puls    x,pc
bad     orcc    #1
        puls    x,pc
sector  fcb     2
* PTM timer 3: 19200 Hz / 8, continuous, no IRQ.
* Latch 35999 = 15 s. Explicitly acknowledge stale timeout; status bit 2 is sticky.
DiskTimerStart
        pshs    cc,d
        orcc    #$50
        ldd     #35999
        std     >$FD3E
        lda     >$FD39          * acknowledge any stale T3 timeout
        lda     >$FD3E          * status then counter MSB clears flag
        puls    cc,d,pc
DiskTimerPending
        pshs    a
        lda     >$FD39
        bita    #4
        puls    a,pc
        end     start
